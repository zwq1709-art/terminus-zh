#import "krw_internal.h"
#import "krw_private.h"

static KRWContext* g_ctx;
static krw_log_block_t g_logger;
static NSString* g_last_error = @"";
static const NSTimeInterval kTransportQuiesceTimeout = 180.0;
static int set_error(KRWStatus status, NSString* message);

// Initialization can fail after a temporary read session redirects a cache,
// after ANE work starts, or after the socket carrier owns kernel state. Restore
// cache pointers, drain ANE work, then release the selected carrier in that
// order. A failed step retains the context for krw_deinit or the next krw_init.
static BOOL cleanup_context(NSString** details) {
    if (!g_ctx) return YES;
    if (![g_ctx endBulkReadSession]) {
        if (details) *details = [NSString stringWithFormat:@"bulk: %@", g_ctx.errorMessage];
        return NO;
    }
    if (![g_ctx quiesceTransportWithTimeout:kTransportQuiesceTimeout]) {
        if (details) *details = [NSString stringWithFormat:@"transport: %@", g_ctx.errorMessage];
        return NO;
    }
    if (![g_ctx closeStableSocketCarrier]) {
        if (details) *details = [NSString stringWithFormat:@"carrier: %@", g_ctx.errorMessage];
        return NO;
    }
    g_ctx.ready = NO;
    g_ctx = nil;
    return YES;
}

static int fail_initialization(KRWStatus status, NSString* message) {
    NSString* cleanupDetails = nil;
    if (!cleanup_context(&cleanupDetails)) {
        message = [message stringByAppendingFormat:@"; cleanup incomplete: %@", cleanupDetails ?: @"unknown failure"];
    }
    return set_error(status, message);
}

static int set_error(KRWStatus status, NSString* message) {
    g_last_error = [message copy] ?: @"unknown KRW error";
    if (g_logger) g_logger([NSString stringWithFormat:@"KRW error %ld: %@", (long)status, g_last_error]);
    return (int)status;
}

static int validate_buffer(uint64_t address, const void* buffer, size_t size, NSString* operation) {
    if (!g_ctx.primitiveActive) {
        return set_error(KRWStatusNotReady, @"KRW is not initialized");
    }
    if (size == 0) return KRWStatusOK;
    if (!buffer) {
        return set_error(KRWStatusInvalidArgument, [NSString stringWithFormat:@"%@ buffer is null", operation]);
    }
    if (!krw_is_kernel_range(address, size)) {
        return set_error(KRWStatusOutOfRange, [NSString stringWithFormat:@"%@ range %@+0x%zx is not canonical kernel memory", operation, krw_hex(address), size]);
    }
    return KRWStatusOK;
}

int krw_init(krw_log_block_t logger) {
    @synchronized(KRWContext.class) {
        if (logger) g_logger = [logger copy];
        if (g_ctx.primitiveActive) {
            g_last_error = @"";
            return KRWStatusOK;
        }
        if (g_ctx) {
            NSString* cleanupDetails = nil;
            if (!cleanup_context(&cleanupDetails)) {
                return set_error(KRWStatusNotReady, [NSString stringWithFormat:@"previous KRW setup cleanup is incomplete: %@", cleanupDetails ?: @"unknown failure"]);
            }
        }
        g_ctx = [[KRWContext alloc] initWithLogger:g_logger];
        if (![g_ctx initialize]) {
            return fail_initialization(KRWStatusPrimitiveFailed, g_ctx.errorMessage);
        }
        if (!g_ctx.ready) {
            return fail_initialization(KRWStatusNotReady, @"KRW initialization returned not-ready");
        }
        if (![g_ctx activatePrimitive]) {
            return fail_initialization(KRWStatusPrimitiveFailed, g_ctx.errorMessage);
        }
        g_last_error = @"";
        if (g_logger) g_logger([NSString stringWithFormat:@"KRW ready: slide=%@ base=%@", krw_hex(g_ctx.slide), krw_hex(g_ctx.runtimeKernelBase)]);
        return KRWStatusOK;
    }
}

int krw_deinit(void) {
    @synchronized(KRWContext.class) {
        NSString* cleanupDetails = nil;
        if (!cleanup_context(&cleanupDetails)) {
            return set_error(KRWStatusPrimitiveFailed, [NSString stringWithFormat:@"KRW cleanup incomplete: %@", cleanupDetails ?: @"unknown failure"]);
        }
        if (g_logger) g_logger(@"KRW stopped");
        g_logger = nil;
        g_last_error = @"";
        return KRWStatusOK;
    }
}

int krw_kreadbuf(uint64_t address, void* output, size_t size) {
    @synchronized(KRWContext.class) {
        int status = validate_buffer(address, output, size, @"kreadbuf");
        if (status != KRWStatusOK || size == 0) return status;
        if (![g_ctx readAtAddress:address output:output size:size]) {
            return set_error(KRWStatusPrimitiveFailed, [NSString stringWithFormat:@"kreadbuf %@ failed: %@", krw_hex(address), g_ctx.errorMessage]);
        }
        g_last_error = @"";
        return KRWStatusOK;
    }
}

int krw_kwrite64(uint64_t address, uint64_t value) {
    @synchronized(KRWContext.class) {
        int status = validate_buffer(address, &value, sizeof(value), @"kwrite64");
        if (status != KRWStatusOK || (address & 7)) return status != KRWStatusOK ? status : set_error(KRWStatusInvalidArgument, @"kwrite64 address is not aligned");
        if (![g_ctx socketCarrierWriteAtAddress:address input:&value size:sizeof(value)]) {
            return set_error(KRWStatusPrimitiveFailed, [NSString stringWithFormat:@"kwrite64 %@ failed: %@", krw_hex(address), g_ctx.errorMessage]);
        }
        g_last_error = @"";
        return KRWStatusOK;
    }
}

KRWInfo krw_info(void) {
    @synchronized(KRWContext.class) {
        KRWInfo info = {0};
        if (!g_ctx.primitiveActive) return info;
        info.kernelSlide = g_ctx.slide;
        info.kernelBase = g_ctx.runtimeKernelBase;
        return info;
    }
}

NSString* krw_last_error(void) {
    @synchronized(KRWContext.class) {
        return [g_last_error copy] ?: @"";
    }
}

#pragma mark - Demo operations

int krw_resolved_layout(KRWKernelLayout* layout) {
    @synchronized(KRWContext.class) {
        if (!layout) return set_error(KRWStatusInvalidArgument, @"missing resolved-layout output");
        if (!g_ctx.primitiveActive) return set_error(KRWStatusNotReady, @"resolved layout is unavailable");
        *layout = g_ctx->_layout;
        g_last_error = @"";
        return KRWStatusOK;
    }
}

int krw_kwrite64_exact_noreadback(uint64_t address, uint64_t value) {
    @synchronized(KRWContext.class) {
        int status = validate_buffer(address, &value, sizeof(value), @"no-readback write");
        if (status != KRWStatusOK) return status;
        if (![g_ctx isStableSocketCarrierActive]) return set_error(KRWStatusNotReady, @"no-readback write requires the socket carrier");
        if (address & 7) return set_error(KRWStatusInvalidArgument, @"no-readback write address is not aligned");
        if (![g_ctx socketCarrierStoreChunkAtAddress:address input:&value size:sizeof(value)]) {
            return set_error(KRWStatusPrimitiveFailed, g_ctx.errorMessage);
        }
        g_last_error = @"";
        return KRWStatusOK;
    }
}

int krw_transport_quiesce(uint32_t timeout_ms) {
    @synchronized(KRWContext.class) {
        if (!g_ctx) return set_error(KRWStatusNotReady, @"transport quiesce has no context");
        if (![g_ctx quiesceTransportWithTimeout:(NSTimeInterval)timeout_ms / 1000.0]) {
            return set_error(KRWStatusPrimitiveFailed, g_ctx.errorMessage);
        }
        g_last_error = @"";
        return KRWStatusOK;
    }
}
