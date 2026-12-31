#ifndef TERMINUS_KASLR_SLIDE_H
#define TERMINUS_KASLR_SLIDE_H

#include <stdint.h>

#include "offsets.h"

#ifdef __cplusplus
extern "C" {
#endif
typedef enum {
    KSLideStatusPass = 0,
    KSLideStatusNotFound = 1,
    KSLideStatusKernelcacheUnavailable = 2,
    KSLideStatusTriggerUnavailable = 3,
    KSLideStatusError = -1,
} KSLideStatus;
typedef struct {
    uint64_t slide;
    uint64_t staticKernelBase;
    uint64_t runtimeKernelBase;
    KRWKernelLayout kernelLayout;
} KSLideResult;
// Recover the current boot's slide using the freed-page disclosure. The
// kernelcache must be the exact release image for the running machine/build;
// its embedded version string is checked against kern.version before grooming.
KSLideStatus kslide_resolve(const char* kernelcachePath, const char* writableDirectory, unsigned timeoutSeconds, KSLideResult* result);
const char* kslide_last_reason(void);
#ifdef __cplusplus
}
#endif

#endif
