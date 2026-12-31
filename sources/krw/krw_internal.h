#import "krw.h"
#import "krw_util.h"
#import "target.h"
#import "transport.h"

NS_ASSUME_NONNULL_BEGIN

@class KRWContext;

// Offsets are bytes from the derived 0x3000-byte kernel scratch range.
// Read and exact-write code share these cells, so one definition keeps their
// bounds checks and object layouts synchronized.
static const uint64_t KRWScratchChildAOffset = 0x800ULL;
static const uint64_t KRWScratchChildBOffset = 0xa00ULL;
static const uint64_t KRWScratchAuxOffset = 0xc00ULL;
static const uint64_t KRWReversibleScratchOffset = 0x2810ULL;
static const uint64_t KRWReversibleScratchSpan = 0x40ULL;
static const uint64_t KRWExactBindSentinelVectorOffset = 0x2880ULL;
static const uint32_t KRWExactBindVectorOffset = 0x160U;
enum { KRWSocketQueueWordCount = 6 };

// One temporary ANE read session. Socket setup uses it to inspect kernel-owned
// objects without rebuilding and restoring the complete read carrier for each
// word. Each address is a kernel virtual byte address. The original addresses
// are the values teardown must restore. The context owns every field from
// begin through teardown, then clears the complete structure.
typedef struct {
    BOOL active;
    uint64_t control;
    uint64_t originalData;
    uint64_t currentData;
    BOOL pointerUncertain;
    uint64_t ackControl;
    uint64_t ackOriginalData;
    BOOL ackReady;
} KRWBulkSessionState;

// One persistent socket carrier. fds contains two app-owned file descriptors.
// page is one app-owned, locked 16 KiB user page. kernelSocket is the kernel
// virtual byte address of the receiving socket. savedQueue holds the six
// original 64-bit receive-queue words that teardown must restore. The context
// owns every field from activation until it restores the queue, closes both
// descriptors, and unmaps the page.
typedef struct {
    int fds[2];
    void* _Nullable page;
    uint64_t kernelSocket;
    uint64_t savedQueue[KRWSocketQueueWordCount];
    BOOL active;
    BOOL queueRestored;
    BOOL aneStopped;
    BOOL faulted;
} KRWSocketCarrierState;

@interface KRWContext : NSObject {
   @package
    krw_log_block_t _logger;
    NSString* _errorMessage;
    KRWTransport* _transport;
    NSData* _writeTemplate;
    NSMutableData* _writeModelScratch;
    NSData* _exactWriteTemplate;
    NSData* _zeroTemplate;
    KRWKernelLayout _layout;
    KRWTarget _target;
    BOOL _exactScratchReady;
    BOOL _zeroRedirectScratchReady;
    KRWBulkSessionState _bulk;
    KRWSocketCarrierState _socket;
}

@property(nonatomic, readonly) uint64_t slide;
@property(nonatomic, readonly) uint64_t runtimeKernelBase;
@property(nonatomic, readonly) uint64_t scratchAddress;
@property(nonatomic, readonly, getter=isReady) BOOL ready;
@property(nonatomic, readonly) NSString* errorMessage;

- (instancetype)initWithLogger:(nullable krw_log_block_t)logger;
- (BOOL)initialize;
- (void)emit:(NSString*)line;

@end

// Methods used by the serialized C API. They stay out of krw.h so callers
// cannot accidentally bypass the serialized public API.
@interface KRWContext (InternalAPI)

@property(nonatomic, readwrite, getter=isReady) BOOL ready;
@property(nonatomic, readonly, getter=isPrimitiveActive) BOOL primitiveActive;
@property(nonatomic, readonly) uint64_t reversibleScratchBase;

- (BOOL)fail:(NSString*)message;
- (BOOL)activatePrimitive;
- (BOOL)readAtAddress:(uint64_t)address output:(void*)output size:(size_t)size;
- (BOOL)beginBulkReadSession;
- (BOOL)bulkReadAtAddress:(uint64_t)address output:(void*)output size:(size_t)size;
- (BOOL)write64MaxAtAddress:(uint64_t)address value:(uint64_t)value loadResult:(KRWModelLoadResult* _Nullable* _Nullable)loadResult;
- (BOOL)zero64AtAddress:(uint64_t)address loadResult:(KRWModelLoadResult* _Nullable* _Nullable)loadResult;
- (BOOL)write64ExactAtAddress:(uint64_t)address value:(uint64_t)value;
- (BOOL)composedWrite64AtAddress:(uint64_t)address
                           value:(uint64_t)value
                  zeroLoadResult:(KRWModelLoadResult* _Nullable* _Nullable)zeroLoadResult
                   maxLoadResult:(KRWModelLoadResult* _Nullable* _Nullable)maxLoadResult;
- (BOOL)prepareExactWriteScratch;
- (BOOL)isStableSocketCarrierActive;
- (BOOL)openStableSocketCarrier;
- (BOOL)socketCarrierReadAtAddress:(uint64_t)address output:(void*)output size:(size_t)size;
- (BOOL)socketCarrierWriteAtAddress:(uint64_t)address input:(const void*)input size:(size_t)size;
- (BOOL)socketCarrierStoreChunkAtAddress:(uint64_t)address input:(const void*)input size:(size_t)size;
- (BOOL)closeStableSocketCarrier;
- (void)resetSocketCarrierState;
- (BOOL)endBulkReadSession;
- (BOOL)quiesceTransportWithTimeout:(NSTimeInterval)timeout;

@end

NS_ASSUME_NONNULL_END
