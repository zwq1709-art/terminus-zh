#ifndef TERMINUS_OFFSETS_H
#define TERMINUS_OFFSETS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
typedef enum {
    KRWANEGenerationUnknown = 0,
    KRWANEGenerationH11 = 11,
    KRWANEGenerationH16 = 16,
} KRWANEGeneration;
/*
 * One exact kernel layout. Addresses are unslid kernel virtual byte
 * addresses. Sizes and offsets are bytes. The caller owns one copied object
 * for an initialization; the static table owns the source values forever.
 */
typedef struct {
    uint64_t staticKernelBase;
    uint64_t imageSize;
    uint64_t traceRingBase;
    uint64_t traceRingCounter;
    uint64_t scratchBase;
    uint64_t scratchSize;
    uint64_t hostVMInfo64ControlBase;
    uint64_t hostVMInfo64DataBase;
    uint64_t hostVMInfo64Size;
    uint64_t socketPIDHashDescriptor;
    uint64_t socketApertureCountPointer;
    uint64_t socketApertureTablePointer;
    uint64_t socketDebug;
    uint64_t remoteCallTROLockReturn;
    uint32_t remoteCallTROSpillFromFP;
    uint32_t remoteCallThreadMutexOffset;
    uint32_t remoteCallThreadCtidOffset;
    uint32_t remoteCallThreadASTOffset;
    uint32_t remoteCallTaskExcGuardOffset;
    uint32_t remoteCallTaskSharedRegionSlideOffset;
    uint32_t remoteCallExceptionActionSize;
    uint64_t bulkReadControlBase;
    uint64_t bulkReadDataBase;
    uint64_t bulkReadAckControlBase;
    uint64_t bulkReadAckDataBase;
    uint32_t aneGeneration;
    uint32_t redirectGeometry;
    uint32_t writeLowPlane;
    uint32_t writeHighPlane;
} KRWKernelLayout;
/* Selects an exact record. Unknown pairs fail before ANE starts. */
int krw_offsets_find(const char* machine, const char* build, KRWKernelLayout* layout, char* reason, size_t reasonSize);
int krw_offsets_validate(const KRWKernelLayout* layout, char* reason, size_t reasonSize);
#ifdef __cplusplus
}
#endif

#endif
