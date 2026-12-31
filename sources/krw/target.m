#import "target.h"

#import <dlfcn.h>
#import <objc/message.h>

const KRWMaximumWriteLayout krw_maximum_write_layout = {{0x659c, 0x66d0}, 0x6aa8, 0x5158};
const KRWExactWriteLayout krw_exact_write_layout = {{0x659c, 0x66d0, 0x6cd4, 0x6e08, 0x6f3c, 0x7070}, 0x5158};
const KRWZeroMapLayout krw_zero_generic_layout = {1, {0x5608}, {0x573c}};
const KRWZeroMapLayout krw_zero_h12_layout = {1, {0x45f0}, {0x4724}};
const KRWZeroMapLayout krw_zero_redirect_layout = {2, {0x4338, 0x545c}, {0x446c, 0x5590}, {0x4204, 0x5328}, {0x40d0, 0x51f4}};
const KRWZeroMapLayout krw_zero_s6_layout = {1, {0x42c8}, {0x43fc}};
const KRWZeroMapLayout krw_zero_s9_layout = {1, {0x42c8}, {0x43fc}};

typedef struct {
    uint8_t subtype;
    uint8_t redirect;
    BOOL transientZero;
    const KRWModelTemplate* zeroTemplate;
    const KRWZeroMapLayout* zeroLayout;
    const char* cloneArchitecture;
} KRWCarrierPlan;

static const KRWModelTemplate kMaximumWrite = {"write_max_template", 81920, "e42142a4703dc6f575eda8ce3b3044a77a4b35b51b22a731455c3585d188e280"};
static const KRWModelTemplate kExactWrite = {"write_exact6_template", 81920, "8c176a4379c7c7ad30558ba5452c3f1f573f7b3bb430ddff48ae14a08cc8b636"};
static const KRWModelTemplate kZeroGeneric = {"zero_template", 65536, "2b75edc7f48c90260ede274c2934d835d4e3f9b918fd11e82a9aca9c5af44d63"};
static const KRWModelTemplate kZeroH12 = {"zero_h12_template", 65536, "f2bd0dbb4838a10763c8ba381cbedc551528b7c7dc40f285e0e1fd6e2fad16dc"};
static const KRWModelTemplate kZeroRedirect = {"zero_h18_template", 81920, "c12e9328a4a7a0c16a402ad9a9706ba77c3a480853ebaab8f4db116c8747b83d"};
static const KRWModelTemplate kZeroS6 = {"zero_s6_template", 65536, "033b23a9b4f4d9cca3fd2621b0ffca87e0aa706f16e91f66a9d2d991206ff931"};
static const KRWModelTemplate kZeroS9 = {"zero_s9_template", 65536, "9c04e4cff00cd8635cbf1cb25544193eb613a52d53461d7d3206fe166ff65cfe"};

// The live ANE subtype and the exact kernel's map geometry select one sealed
// carrier set. A missing pair is unsupported and stops before ANE starts.
static const KRWCarrierPlan kPlans[] = {
    {.subtype = 3, .redirect = 0, .transientZero = YES, .zeroTemplate = &kZeroH12, .zeroLayout = &krw_zero_h12_layout, .cloneArchitecture = "h12"},
    {.subtype = 4, .redirect = 0, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
    {.subtype = 4, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = "h13"},
    {.subtype = 5, .redirect = 0, .transientZero = NO, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
    {.subtype = 5, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
    {.subtype = 6, .redirect = 0, .transientZero = YES, .zeroTemplate = &kZeroGeneric, .zeroLayout = &krw_zero_generic_layout, .cloneArchitecture = NULL},
    {.subtype = 6, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroS6, .zeroLayout = &krw_zero_s6_layout, .cloneArchitecture = NULL},
    {.subtype = 7, .redirect = 0, .transientZero = NO, .zeroTemplate = &kZeroGeneric, .zeroLayout = &krw_zero_generic_layout, .cloneArchitecture = NULL},
    {.subtype = 7, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
    {.subtype = 9, .redirect = 0, .transientZero = NO, .zeroTemplate = &kZeroS9, .zeroLayout = &krw_zero_s9_layout, .cloneArchitecture = NULL},
    {.subtype = 9, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
    {.subtype = 10, .redirect = 0, .transientZero = NO, .zeroTemplate = &kZeroGeneric, .zeroLayout = &krw_zero_generic_layout, .cloneArchitecture = NULL},
    {.subtype = 10, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
    {.subtype = 11, .redirect = 0, .transientZero = NO, .zeroTemplate = &kZeroGeneric, .zeroLayout = &krw_zero_generic_layout, .cloneArchitecture = NULL},
    {.subtype = 11, .redirect = 1, .transientZero = YES, .zeroTemplate = &kZeroRedirect, .zeroLayout = &krw_zero_redirect_layout, .cloneArchitecture = NULL},
};

static BOOL target_fail(NSString* _Nullable* _Nullable errorMessage, NSString* message) {
    if (errorMessage) *errorMessage = message;
    return NO;
}

static BOOL subtype_matches_interface(uint32_t subtype, uint32_t generation) {
    if (generation == KRWANEGenerationH11) return subtype >= 3 && subtype <= 6;
    return generation == KRWANEGenerationH16 && (subtype == 7 || subtype == 9 || subtype == 10 || subtype == 11);
}

BOOL krw_read_ane_subtype(uint32_t* subtype, NSString* _Nullable* _Nullable errorMessage) {
    if (subtype) *subtype = 0;
    if (!subtype) {
        return target_fail(errorMessage, @"missing ANE subtype output");
    }
    void* framework = dlopen("/System/Library/PrivateFrameworks/AppleNeuralEngine.framework/AppleNeuralEngine", RTLD_NOW | RTLD_LOCAL);
    Class deviceInfo = NSClassFromString(@"_ANEDeviceInfo");
    SEL selector = NSSelectorFromString(@"aneSubType");
    if (!framework || !deviceInfo || ![(id)deviceInfo respondsToSelector:selector]) {
        return target_fail(errorMessage, @"the ANE device information service is unavailable");
    }
    id value = ((id (*)(id, SEL))objc_msgSend)((id)deviceInfo, selector);
    if ([value isKindOfClass:NSNumber.class] && [value unsignedLongLongValue] <= UINT32_MAX) {
        *subtype = [value unsignedIntValue];
        return YES;
    }
    NSString* architecture = [[value description] lowercaseString];
    NSNumber* mapped = @{@"h12" : @3, @"h13" : @4, @"h14" : @5, @"h15" : @6, @"h16" : @7, @"h17" : @9, @"h18" : @10, @"h18g" : @11, @"h19" : @11}[architecture];
    if (mapped) {
        *subtype = mapped.unsignedIntValue;
        return YES;
    }
    return target_fail(errorMessage, [NSString stringWithFormat:@"the ANE device architecture is unsupported: %@", architecture ?: @"missing"]);
}

BOOL krw_target_configure(const KRWKernelLayout* layout, uint32_t aneSubtype, KRWTarget* target, NSString* _Nullable* _Nullable errorMessage) {
    if (target) memset(target, 0, sizeof(*target));
    if (!layout || !target) {
        return target_fail(errorMessage, @"missing kernel layout or target output");
    }
    char validation[160] = {0};
    if (krw_offsets_validate(layout, validation, sizeof(validation)) != 0) {
        return target_fail(errorMessage, [NSString stringWithFormat:@"invalid derived kernel layout: %s", validation]);
    }
    if (!subtype_matches_interface(aneSubtype, layout->aneGeneration)) {
        return target_fail(errorMessage, [NSString stringWithFormat:@"ANE subtype %u does not match interface generation %u", aneSubtype, layout->aneGeneration]);
    }
    const BOOL legacyGeometry = !layout->redirectGeometry && layout->writeLowPlane == 91;
    const BOOL redirectGeometry = layout->redirectGeometry == 1 && layout->writeLowPlane == 93;
    if (!legacyGeometry && !redirectGeometry) {
        return target_fail(errorMessage, @"the derived ANE carrier geometry has no supported model plan");
    }
    const KRWCarrierPlan* plan = NULL;
    for (NSUInteger i = 0; i < sizeof(kPlans) / sizeof(kPlans[0]); ++i) {
        if (kPlans[i].subtype == aneSubtype && kPlans[i].redirect == redirectGeometry) {
            plan = &kPlans[i];
            break;
        }
    }
    if (!plan) {
        return target_fail(errorMessage, [NSString stringWithFormat:@"ANE subtype %u has no confirmed plan for %@ geometry", aneSubtype, redirectGeometry ? @"redirect" : @"legacy"]);
    }
    KRWTarget configured = {
        .transientZeroWrite = plan->transientZero,
        .zeroMapLayout = *plan->zeroLayout,
        .cloneArchitecture = plan->cloneArchitecture,
        .aneSubtype = aneSubtype,
        .writeLowPlane = layout->writeLowPlane,
        .writeHighPlane = layout->writeHighPlane,
    };
    // Legacy subtype 5 keeps the two-map zero carrier but saves the exact
    // caller procedure at plane 165. Other two-map callers use plane 163.
    configured.exactCallerProcedureLowPlane = configured.zeroMapLayout.pairCount == 2 && !(aneSubtype == 5 && legacyGeometry) ? 163 : 165;
    configured.maximumWrite = kMaximumWrite;
    configured.exactWrite = kExactWrite;
    configured.zeroWrite = *plan->zeroTemplate;
    *target = configured;
    return YES;
}
