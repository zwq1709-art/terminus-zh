#import <Foundation/Foundation.h>
#import "../kaslr/offsets.h"

NS_ASSUME_NONNULL_BEGIN

enum { KRWMaximumZeroMapPairs = 2, KRWExactWriteMapCount = 6 };

// Every value is a byte offset from the start of one verified HWX file.
typedef struct {
    NSUInteger pairCount;
    NSUInteger lowMapFileOffsets[KRWMaximumZeroMapPairs];
    NSUInteger highMapFileOffsets[KRWMaximumZeroMapPairs];
    NSUInteger redirectLowMapFileOffsets[KRWMaximumZeroMapPairs];
    NSUInteger redirectHighMapFileOffsets[KRWMaximumZeroMapPairs];
} KRWZeroMapLayout;

typedef struct {
    NSUInteger targetMapFileOffsets[2];
    NSUInteger valueLowFileOffset;
    NSUInteger loadControlFileOffset;
} KRWMaximumWriteLayout;

typedef struct {
    NSUInteger mapFileOffsets[KRWExactWriteMapCount];
    NSUInteger loadControlFileOffset;
} KRWExactWriteLayout;

FOUNDATION_EXPORT const KRWMaximumWriteLayout krw_maximum_write_layout;
FOUNDATION_EXPORT const KRWExactWriteLayout krw_exact_write_layout;
FOUNDATION_EXPORT const KRWZeroMapLayout krw_zero_generic_layout;
FOUNDATION_EXPORT const KRWZeroMapLayout krw_zero_h12_layout;
FOUNDATION_EXPORT const KRWZeroMapLayout krw_zero_redirect_layout;
FOUNDATION_EXPORT const KRWZeroMapLayout krw_zero_s6_layout;
FOUNDATION_EXPORT const KRWZeroMapLayout krw_zero_s9_layout;

// One bundled model file. The byte count and SHA-256 digest identify the exact
// compiler output before Terminus patches any fields.
typedef struct {
    const char* name;
    size_t size;
    const char* sha256;
} KRWModelTemplate;

// The live ANE subtype and kernel geometry select one sealed carrier plan.
typedef struct {
    // A composed exact write clears one 8-byte target before the max store.
    // The caller must keep that target quiescent between both model loads.
    BOOL transientZeroWrite;
    uint32_t aneSubtype;
    uint32_t writeLowPlane;
    uint32_t writeHighPlane;
    KRWZeroMapLayout zeroMapLayout;
    // Low output plane that overwrites the exact caller's saved procedure.
    uint32_t exactCallerProcedureLowPlane;
    // Non-null selects the compiler-clone transport for this ANE architecture.
    const char* _Nullable cloneArchitecture;
    KRWModelTemplate maximumWrite;
    KRWModelTemplate exactWrite;
    KRWModelTemplate zeroWrite;
} KRWTarget;

// Read the ANE CPU subtype that the running driver publishes for this phone.
// The value selects a bundled model compiled for the live ANE architecture.
FOUNDATION_EXPORT BOOL krw_read_ane_subtype(uint32_t* subtype, NSString* _Nullable* _Nullable errorMessage);

// Convert a structurally verified kernel layout and live ANE CPU subtype into
// one carrier plan. The function rejects combinations that have no submitted
// hardware evidence. It does not consult a machine or build table.
FOUNDATION_EXPORT BOOL krw_target_configure(const KRWKernelLayout* layout, uint32_t aneSubtype, KRWTarget* target, NSString* _Nullable* _Nullable errorMessage);

NS_ASSUME_NONNULL_END
