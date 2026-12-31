#import <Foundation/Foundation.h>
#import <sys/types.h>

NS_ASSUME_NONNULL_BEGIN

// Byte offsets that are invariant across every supported iOS 27 profile.
enum {
    RCProcPIDOffset = 0x60, RCProcPIDHashLinkOffset = 0xa0, RCProcROOffset = 0x18, RCProcROTaskOffset = 0x8,
    RCTaskThreadsOffset = 0x50, RCTaskItkSpaceOffset = 0x310,
    RCThreadOptionsOffset = 0xc8, RCThreadMachineFlagsOffset = 0x100, RCThreadKernelStackOffset = 0x150,
    RCThreadROOwnerOffset = 0, RCThreadROProcOffset = 0x18, RCThreadROTaskOffset = 0x28, RCThreadROActionsOffset = 0x30,
    RCArmKernelSavedStateSPOffset = 0x60,
    RCIPCSpaceTableOffset = 0x48, RCIPCEntryObjectOffset = 0, RCIPCEntrySize = 0x18, RCIPCPortKobjectOffset = 0x50,
};

// One live RemoteCall layout. The selected machine/build row supplies byte
// offsets. Before use, the resolver follows the current proc, task, thread,
// thread_ro, and IPC objects and proves their ownership relationships. Live
// addresses remain valid only for this process and boot.
typedef struct {
    uint32_t kernel_va_bits;
    uint64_t pid_hash_descriptor;
    uint64_t tro_lock_return;
    int32_t tro_spill_from_fp;
    uint64_t self_task;
    uint32_t proc_name;
    uint32_t task_exc_guard;
    uint32_t task_shared_region_slide;
    uint32_t thread_task_threads;
    uint32_t thread_t_tro;
    uint32_t thread_mutex_lck_mtx_data;
    uint32_t thread_ctid;
    uint32_t thread_mach_exc_os_reason;
    uint32_t thread_mach_exc_code;
    uint32_t thread_mach_exc_subcode;
    uint32_t thread_ast;
    uint32_t exception_action_size;
} RCDemoLayout;

/// Resolves and validates the current boot's RemoteCall layout. KRW must be
/// active. The stable socket carrier is used when available.
FOUNDATION_EXPORT BOOL RCDemoResolveTarget(NSString* _Nullable* _Nullable error);
FOUNDATION_EXPORT const RCDemoLayout* _Nullable RCDemoCurrentLayout(void);

/// Converts one raw kernel pointer using the active 39-bit or 42-bit layout.
/// The result keeps the allocation tag used by 42-bit kernel memory.
FOUNDATION_EXPORT uint64_t RCDemoPointerForAccess(uint64_t raw);
FOUNDATION_EXPORT BOOL RCDemoKernelPointer(uint64_t value);
FOUNDATION_EXPORT BOOL RCDemoReadPointer(uint64_t address, uint64_t* value);

/// Resolves a live proc object through the exact kernel's PID hash. The PID
/// comes from user space. The returned address is a canonical kernel byte
/// address for this boot.
FOUNDATION_EXPORT BOOL RCDemoResolveProcByPID(pid_t pid, uint64_t* proc);

/// Resolves the task owned by a proc through the live proc and proc_ro
/// relationship. Both addresses are canonical kernel byte addresses.
FOUNDATION_EXPORT BOOL RCDemoResolveTaskForProc(uint64_t proc, uint64_t* task, uint64_t* thread, uint64_t* threadRO, uint32_t* ctid);

/// Resolves one Mach port name in the given task to its kernel object. The
/// task owns the IPC table and each entry for the lifetime of its port.
FOUNDATION_EXPORT BOOL RCDemoResolvePortKobject(uint64_t task, mach_port_t port, uint64_t* object);

/// Finds a live process ID through libproc without a kernel list walk.
FOUNDATION_EXPORT pid_t RCDemoPIDForName(const char* name);

NS_ASSUME_NONNULL_END
