#include "offsets.h"

#include <stdbool.h>
#include <stdio.h>
#include <string.h>

typedef enum {
    KRWGeometryLegacy,
    KRWGeometryRedirect,
} KRWGeometry;

typedef enum {
    KRWRemoteA13,
    KRWRemoteA14,
    KRWRemote438,
    KRWRemote440,
    KRWRemote448,
    KRWRemote450,
} KRWRemoteFamily;

typedef struct {
    const char* machine;
    const char* build;
    uint32_t imageSize;
    uint64_t traceRingBase;
    uint64_t scratchBase;
    uint64_t hostControl;
    uint64_t hostData;
    uint64_t socketPIDHash;
    uint64_t socketApertureCount;
    uint64_t socketDebug;
    uint64_t remoteLockReturn;
    uint8_t vaBits;
    uint8_t aneGeneration;
    uint8_t geometry;
    uint8_t remoteFamily;
} KRWOffsetRow;

/*
 * Each address is an unslid kernel virtual byte address from the exact
 * machine/build kernelcache. The running device supplies the two strings.
 * Rows live for the process lifetime. Unknown pairs fail before ANE starts.
 */
static const KRWOffsetRow kOffsets[] = {
    {"iPad14,5", "24A446", 0x4868000, 0xfffffe000b82ef48ULL, 0xfffffe000b843f48ULL, 0xfffffe000b6340f0ULL, 0xfffffe000b6c1650ULL, 0xfffffe000b6fb1f8ULL, 0xfffffe0007e9b4e0ULL, 0xfffffe000b6bc378ULL,
     0xfffffe000ab03544ULL, 42, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPad16,1", "24B156", 0x45a8000, 0xfffffff00b56e790ULL, 0xfffffff00b583790ULL, 0xfffffff00b39c0f0ULL, 0xfffffff00b42a650ULL, 0xfffffff00b4642e8ULL, 0xfffffff007d9b8c8ULL, 0xfffffff00b424478ULL,
     0xfffffff00a89283cULL, 39, 16, KRWGeometryLegacy, KRWRemote438},
    {"iPad17,1", "24B156", 0x4bdc000, 0xfffffe000bba2188ULL, 0xfffffe000bbb7188ULL, 0xfffffe000b8e4128ULL, 0xfffffe000b9e5030ULL, 0xfffffe000ba238f8ULL, 0xfffffe0007f1d5c0ULL, 0xfffffe000b96ce38ULL,
     0xfffffe000ad90e38ULL, 42, 16, KRWGeometryLegacy, KRWRemote448},
    {"iPhone12,1", "24B119", 0x3fe8000, 0xfffffff00afb3190ULL, 0xfffffff00ad9d000ULL, 0xfffffff00acd00f0ULL, 0xfffffff00ad5d650ULL, 0xfffffff00ad97058ULL, 0xfffffff007c7f1b8ULL, 0xfffffff00ad58038ULL,
     0xfffffff00a1f938cULL, 39, 11, KRWGeometryLegacy, KRWRemoteA13},
    {"iPhone12,1", "24B156", 0x3fe8000, 0xfffffff00afb3190ULL, 0xfffffff00ad9d000ULL, 0xfffffff00acd00f0ULL, 0xfffffff00ad5d650ULL, 0xfffffff00ad97058ULL, 0xfffffff007c7f1b8ULL, 0xfffffff00ad58038ULL,
     0xfffffff00a1f938cULL, 39, 11, KRWGeometryLegacy, KRWRemoteA13},
    {"iPhone12,3", "24B156", 0x3ff8000, 0xfffffff00afc3510ULL, 0xfffffff00adad000ULL, 0xfffffff00ace00f0ULL, 0xfffffff00ad6d650ULL, 0xfffffff00ada7058ULL, 0xfffffff007c831b8ULL, 0xfffffff00ad68038ULL,
     0xfffffff00a20938cULL, 39, 11, KRWGeometryLegacy, KRWRemoteA13},
    {"iPhone12,5", "24B156", 0x3ff8000, 0xfffffff00afc3510ULL, 0xfffffff00adad000ULL, 0xfffffff00ace00f0ULL, 0xfffffff00ad6d650ULL, 0xfffffff00ada7058ULL, 0xfffffff007c831b8ULL, 0xfffffff00ad68038ULL,
     0xfffffff00a20938cULL, 39, 11, KRWGeometryLegacy, KRWRemoteA13},
    {"iPhone12,8", "24A446", 0x3f0c000, 0xfffffff00aed8b80ULL, 0xfffffff00acc5000ULL, 0xfffffff00abf80f0ULL, 0xfffffff00ac85650ULL, 0xfffffff00acbef88ULL, 0xfffffff007c57070ULL, 0xfffffff00ac7ff78ULL,
     0xfffffff00a1290e0ULL, 39, 11, KRWGeometryRedirect, KRWRemoteA13},
    {"iPhone12,8", "24B156", 0x3f50000, 0xfffffff00af19690ULL, 0xfffffff00ad05000ULL, 0xfffffff00ac380f0ULL, 0xfffffff00acc5650ULL, 0xfffffff00acff058ULL, 0xfffffff007c631b8ULL, 0xfffffff00acc0038ULL,
     0xfffffff00a16538cULL, 39, 11, KRWGeometryLegacy, KRWRemoteA13},
    {"iPhone13,1", "24A437", 0x3eb4000, 0xfffffff00ae806f0ULL, 0xfffffff00ad79000ULL, 0xfffffff00acac0f0ULL, 0xfffffff00ad39650ULL, 0xfffffff00ad73288ULL, 0xfffffff007c53540ULL, 0xfffffff00ad343b8ULL,
     0xfffffff00a1ae358ULL, 39, 11, KRWGeometryRedirect, KRWRemoteA14},
    {"iPhone13,1", "24A446", 0x3eb4000, 0xfffffff00ae806f0ULL, 0xfffffff00ad79000ULL, 0xfffffff00acac0f0ULL, 0xfffffff00ad39650ULL, 0xfffffff00ad73288ULL, 0xfffffff007c53540ULL, 0xfffffff00ad343b8ULL,
     0xfffffff00a1ae358ULL, 39, 11, KRWGeometryRedirect, KRWRemoteA14},
    {"iPhone13,3", "24A446", 0x3eb4000, 0xfffffff00ae806f0ULL, 0xfffffff00ad79000ULL, 0xfffffff00acac0f0ULL, 0xfffffff00ad39650ULL, 0xfffffff00ad73288ULL, 0xfffffff007c53540ULL, 0xfffffff00ad343b8ULL,
     0xfffffff00a1ae358ULL, 39, 11, KRWGeometryRedirect, KRWRemoteA14},
    {"iPhone13,4", "24A446", 0x3eb4000, 0xfffffff00ae806f0ULL, 0xfffffff00ad79000ULL, 0xfffffff00acac0f0ULL, 0xfffffff00ad39650ULL, 0xfffffff00ad73288ULL, 0xfffffff007c53540ULL, 0xfffffff00ad343b8ULL,
     0xfffffff00a1ae358ULL, 39, 11, KRWGeometryRedirect, KRWRemoteA14},
    {"iPhone14,2", "24A446", 0x3f40000, 0xfffffff00af0c280ULL, 0xfffffff00af21280ULL, 0xfffffff00acec0f0ULL, 0xfffffff00ad7a650ULL, 0xfffffff00adb41f8ULL, 0xfffffff007c63530ULL, 0xfffffff00ad743b8ULL,
     0xfffffff00a1fe5b4ULL, 39, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPhone14,3", "24A437", 0x3f40000, 0xfffffff00af0c280ULL, 0xfffffff00af21280ULL, 0xfffffff00acec0f0ULL, 0xfffffff00ad7a650ULL, 0xfffffff00adb41f8ULL, 0xfffffff007c63530ULL, 0xfffffff00ad743b8ULL,
     0xfffffff00a1fe5b4ULL, 39, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPhone14,3", "24A446", 0x3f40000, 0xfffffff00af0c280ULL, 0xfffffff00af21280ULL, 0xfffffff00acec0f0ULL, 0xfffffff00ad7a650ULL, 0xfffffff00adb41f8ULL, 0xfffffff007c63530ULL, 0xfffffff00ad743b8ULL,
     0xfffffff00a1fe5b4ULL, 39, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPhone14,4", "24B119", 0x3f80000, 0xfffffff00af4cdd0ULL, 0xfffffff00af61dd0ULL, 0xfffffff00ad2c0f0ULL, 0xfffffff00adba650ULL, 0xfffffff00adf42d8ULL, 0xfffffff007c6f678ULL, 0xfffffff00adb4478ULL,
     0xfffffff00a23e85cULL, 39, 11, KRWGeometryLegacy, KRWRemote438},
    {"iPhone14,5", "24B156", 0x3f80000, 0xfffffff00af4cdd0ULL, 0xfffffff00af61dd0ULL, 0xfffffff00ad2c0f0ULL, 0xfffffff00adba650ULL, 0xfffffff00adf42d8ULL, 0xfffffff007c6f678ULL, 0xfffffff00adb4478ULL,
     0xfffffff00a23e85cULL, 39, 11, KRWGeometryLegacy, KRWRemote438},
    {"iPhone14,7", "24A446", 0x3f20000, 0xfffffff00aeebe00ULL, 0xfffffff00af00e00ULL, 0xfffffff00accc0f0ULL, 0xfffffff00ad5a650ULL, 0xfffffff00ad941f8ULL, 0xfffffff007c5f530ULL, 0xfffffff00ad543b8ULL,
     0xfffffff00a1e25b4ULL, 39, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPhone15,2", "24A446", 0x3e9c000, 0xfffffff00ae66050ULL, 0xfffffff00ad6d000ULL, 0xfffffff00aca00f0ULL, 0xfffffff00ad2d650ULL, 0xfffffff00ad67108ULL, 0xfffffff007c5f660ULL, 0xfffffff00ad27fb8ULL,
     0xfffffff00a1b6594ULL, 39, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPhone15,2", "24B119", 0x3ee4000, 0xfffffff00aeaebe0ULL, 0xfffffff00adb5000ULL, 0xfffffff00ace80f0ULL, 0xfffffff00ad75650ULL, 0xfffffff00adaf1e8ULL, 0xfffffff007c6f7a8ULL, 0xfffffff00ad70078ULL,
     0xfffffff00a1fa83cULL, 39, 11, KRWGeometryLegacy, KRWRemote438},
    {"iPhone15,2", "24B156", 0x3ee4000, 0xfffffff00aeaebe0ULL, 0xfffffff00adb5000ULL, 0xfffffff00ace80f0ULL, 0xfffffff00ad75650ULL, 0xfffffff00adaf1e8ULL, 0xfffffff007c6f7a8ULL, 0xfffffff00ad70078ULL,
     0xfffffff00a1fa83cULL, 39, 11, KRWGeometryLegacy, KRWRemote438},
    {"iPhone15,3", "24B156", 0x3ee4000, 0xfffffff00aeaebe0ULL, 0xfffffff00adb5000ULL, 0xfffffff00ace80f0ULL, 0xfffffff00ad75650ULL, 0xfffffff00adaf1e8ULL, 0xfffffff007c6f7a8ULL, 0xfffffff00ad70078ULL,
     0xfffffff00a1fa83cULL, 39, 11, KRWGeometryLegacy, KRWRemote438},
    {"iPhone15,4", "24A446", 0x40cc000, 0xfffffff00b098c70ULL, 0xfffffff00af9d000ULL, 0xfffffff00aed00f0ULL, 0xfffffff00af5d650ULL, 0xfffffff00af97108ULL, 0xfffffff007ccb660ULL, 0xfffffff00af57fb8ULL,
     0xfffffff00a3da594ULL, 39, 11, KRWGeometryRedirect, KRWRemote438},
    {"iPhone16,1", "24A446", 0x44dc000, 0xfffffff00b4a6520ULL, 0xfffffff00b4bb520ULL, 0xfffffff00b2dc0f0ULL, 0xfffffff00b36a650ULL, 0xfffffff00b3a4208ULL, 0xfffffff007d93780ULL, 0xfffffff00b3643b8ULL,
     0xfffffff00a7de594ULL, 39, 16, KRWGeometryRedirect, KRWRemote438},
    {"iPhone16,1", "24B156", 0x452c000, 0xfffffff00b4f3130ULL, 0xfffffff00b508130ULL, 0xfffffff00b3280f0ULL, 0xfffffff00b3b6650ULL, 0xfffffff00b3f02e8ULL, 0xfffffff007da38c8ULL, 0xfffffff00b3b0478ULL,
     0xfffffff00a82683cULL, 39, 16, KRWGeometryLegacy, KRWRemote438},
    {"iPhone16,2", "24A437", 0x44dc000, 0xfffffff00b4a6520ULL, 0xfffffff00b4bb520ULL, 0xfffffff00b2dc0f0ULL, 0xfffffff00b36a650ULL, 0xfffffff00b3a4208ULL, 0xfffffff007d93780ULL, 0xfffffff00b3643b8ULL,
     0xfffffff00a7de594ULL, 39, 16, KRWGeometryRedirect, KRWRemote438},
    {"iPhone16,2", "24A446", 0x44dc000, 0xfffffff00b4a6520ULL, 0xfffffff00b4bb520ULL, 0xfffffff00b2dc0f0ULL, 0xfffffff00b36a650ULL, 0xfffffff00b3a4208ULL, 0xfffffff007d93780ULL, 0xfffffff00b3643b8ULL,
     0xfffffff00a7de594ULL, 39, 16, KRWGeometryRedirect, KRWRemote438},
    {"iPhone17,1", "24A437", 0x4994000, 0xfffffff00b95ca80ULL, 0xfffffff00b971a80ULL, 0xfffffff00b708128ULL, 0xfffffff00b7f6030ULL, 0xfffffff00b834308ULL, 0xfffffff007e8bbf8ULL, 0xfffffff00b7900b8ULL,
     0xfffffff00abcd564ULL, 39, 16, KRWGeometryRedirect, KRWRemote440},
    {"iPhone17,1", "24A446", 0x4994000, 0xfffffff00b95ca80ULL, 0xfffffff00b971a80ULL, 0xfffffff00b708128ULL, 0xfffffff00b7f6030ULL, 0xfffffff00b834308ULL, 0xfffffff007e8bbf8ULL, 0xfffffff00b7900b8ULL,
     0xfffffff00abcd564ULL, 39, 16, KRWGeometryRedirect, KRWRemote440},
    {"iPhone17,3", "24A446", 0x4994000, 0xfffffff00b95ca80ULL, 0xfffffff00b971a80ULL, 0xfffffff00b708128ULL, 0xfffffff00b7f6030ULL, 0xfffffff00b834308ULL, 0xfffffff007e8bbf8ULL, 0xfffffff00b7900b8ULL,
     0xfffffff00abcd564ULL, 39, 16, KRWGeometryRedirect, KRWRemote440},
    {"iPhone17,5", "24A446", 0x49a0000, 0xfffffff00b968e80ULL, 0xfffffff00b97de80ULL, 0xfffffff00b714128ULL, 0xfffffff00b802030ULL, 0xfffffff00b840308ULL, 0xfffffff007e83bf8ULL, 0xfffffff00b79c0b8ULL,
     0xfffffff00abe5564ULL, 39, 16, KRWGeometryRedirect, KRWRemote440},
    {"iPhone18,1", "24A446", 0x49b8000, 0xfffffe000b980ee0ULL, 0xfffffe000b995ee0ULL, 0xfffffe000b714128ULL, 0xfffffe000b815030ULL, 0xfffffe000b853618ULL, 0xfffffe0007ef92d8ULL, 0xfffffe000b79c678ULL,
     0xfffffe000abcbae4ULL, 42, 16, KRWGeometryRedirect, KRWRemote448},
    {"iPhone18,1", "24B156", 0x4a14000, 0xfffffe000b9d9af0ULL, 0xfffffe000ba1d000ULL, 0xfffffe000b76c128ULL, 0xfffffe000b86d030ULL, 0xfffffe000b8ab7f8ULL, 0xfffffe0007f093d0ULL, 0xfffffe000b7f4778ULL,
     0xfffffe000ac1ceb0ULL, 42, 16, KRWGeometryLegacy, KRWRemote448},
    {"iPhone18,2", "24A446", 0x49b8000, 0xfffffe000b980ee0ULL, 0xfffffe000b995ee0ULL, 0xfffffe000b714128ULL, 0xfffffe000b815030ULL, 0xfffffe000b853618ULL, 0xfffffe0007ef92d8ULL, 0xfffffe000b79c678ULL,
     0xfffffe000abcbae4ULL, 42, 16, KRWGeometryRedirect, KRWRemote448},
    {"iPhone18,2", "24B156", 0x4a14000, 0xfffffe000b9d9af0ULL, 0xfffffe000ba1d000ULL, 0xfffffe000b76c128ULL, 0xfffffe000b86d030ULL, 0xfffffe000b8ab7f8ULL, 0xfffffe0007f093d0ULL, 0xfffffe000b7f4778ULL,
     0xfffffe000ac1ceb0ULL, 42, 16, KRWGeometryLegacy, KRWRemote448},
    {"iPhone18,3", "24B119", 0x4a88000, 0xfffffe000ba4ddf0ULL, 0xfffffe000ba91000ULL, 0xfffffe000b7e0128ULL, 0xfffffe000b8e1030ULL, 0xfffffe000b91f7f8ULL, 0xfffffe0007f153d0ULL, 0xfffffe000b868778ULL,
     0xfffffe000ac90eb0ULL, 42, 16, KRWGeometryLegacy, KRWRemote448},
    {"iPhone18,3", "24B156", 0x4a88000, 0xfffffe000ba4ddf0ULL, 0xfffffe000ba91000ULL, 0xfffffe000b7e0128ULL, 0xfffffe000b8e1030ULL, 0xfffffe000b91f7f8ULL, 0xfffffe0007f153d0ULL, 0xfffffe000b868778ULL,
     0xfffffe000ac90eb0ULL, 42, 16, KRWGeometryLegacy, KRWRemote448},
    {"iPhone18,4", "24A446", 0x4a18000, 0xfffffe000b9dd6f0ULL, 0xfffffe000ba21000ULL, 0xfffffe000b770128ULL, 0xfffffe000b871030ULL, 0xfffffe000b8af618ULL, 0xfffffe0007efd2d8ULL, 0xfffffe000b7f8678ULL,
     0xfffffe000ac2bae4ULL, 42, 16, KRWGeometryRedirect, KRWRemote448},
    {"iPhone18,4", "24B156", 0x4a74000, 0xfffffe000ba3a300ULL, 0xfffffe000ba4f300ULL, 0xfffffe000b7cc128ULL, 0xfffffe000b8cd030ULL, 0xfffffe000b90b7f8ULL, 0xfffffe0007f113d0ULL, 0xfffffe000b854778ULL,
     0xfffffe000ac80eb0ULL, 42, 16, KRWGeometryLegacy, KRWRemote448},
    {"iPhone19,2", "24A446", 0x49e0000, 0xfffffe000b9a5c68ULL, 0xfffffe000b9e9000ULL, 0xfffffe000b740128ULL, 0xfffffe000b841030ULL, 0xfffffe000b87f948ULL, 0xfffffe0007f3ca60ULL, 0xfffffe000b7c8678ULL,
     0xfffffe000ac02f78ULL, 42, 16, KRWGeometryRedirect, KRWRemote450},
    {"iPhone19,3", "24A446", 0x4998000, 0xfffffe000b95d458ULL, 0xfffffe000b9a1000ULL, 0xfffffe000b6f8128ULL, 0xfffffe000b7f9030ULL, 0xfffffe000b837948ULL, 0xfffffe0007f38a60ULL, 0xfffffe000b780678ULL,
     0xfffffe000abb2f78ULL, 42, 16, KRWGeometryRedirect, KRWRemote450},
    {"iPhone19,4", "24A94232", 0x49e4000, 0xfffffe000b9a9c68ULL, 0xfffffe000b9ed000ULL, 0xfffffe000b744128ULL, 0xfffffe000b845030ULL, 0xfffffe000b883948ULL, 0xfffffe0007f3ca60ULL,
     0xfffffe000b7cc678ULL, 0xfffffe000ac06f78ULL, 42, 16, KRWGeometryRedirect, KRWRemote450},
    {"iPhone19,4", "24A94425", 0x49e4000, 0xfffffe000b9a9c68ULL, 0xfffffe000b9ed000ULL, 0xfffffe000b744128ULL, 0xfffffe000b845030ULL, 0xfffffe000b883948ULL, 0xfffffe0007f3ca60ULL,
     0xfffffe000b7cc678ULL, 0xfffffe000ac06f78ULL, 42, 16, KRWGeometryRedirect, KRWRemote450},
    {"iPhone19,4", "24B91034", 0x4a38000, 0xfffffe000b9feb38ULL, 0xfffffe000ba13b38ULL, 0xfffffe000b798128ULL, 0xfffffe000b899030ULL, 0xfffffe000b8d7a28ULL, 0xfffffe0007f48b58ULL,
     0xfffffe000b820778ULL, 0xfffffe000ac54348ULL, 42, 16, KRWGeometryLegacy, KRWRemote450},
};

static int Fail(char* reason, size_t size, const char* message) {
    if (reason && size) snprintf(reason, size, "%s", message);
    return -1;
}

static bool Range(const KRWKernelLayout* layout, uint64_t address, uint64_t length) {
    uint64_t top = 0;
    uint64_t end = 0;
    return !__builtin_add_overflow(layout->staticKernelBase, layout->imageSize, &top) && !__builtin_add_overflow(address, length, &end) && address >= layout->staticKernelBase && end <= top;
}

int krw_offsets_validate(const KRWKernelLayout* layout, char* reason, size_t reasonSize) {
    if (!layout || layout->scratchSize != 0x3000 || layout->hostVMInfo64Size != 0x1a0 || layout->traceRingCounter != layout->traceRingBase + 0x18000 ||
        layout->bulkReadControlBase != layout->hostVMInfo64ControlBase + 0xf0 || layout->bulkReadAckControlBase != layout->hostVMInfo64ControlBase + 0x28 ||
        layout->socketApertureTablePointer != layout->socketApertureCountPointer + 8) {
        return Fail(reason, reasonSize, "offset relationships are invalid");
    }
    const bool va42 = (layout->staticKernelBase >> 40) == 0xfffffe;
    if ((va42 && layout->remoteCallTaskSharedRegionSlideOffset != 0x640 && layout->remoteCallTaskSharedRegionSlideOffset != 0x644) || (!va42 && layout->remoteCallTaskSharedRegionSlideOffset != 0)) {
        return Fail(reason, reasonSize, "RemoteCall task offset is invalid");
    }
    const bool legacy = !layout->redirectGeometry && layout->writeLowPlane == 91 && layout->writeHighPlane == 92;
    const bool redirect = layout->redirectGeometry == 1 && layout->writeLowPlane == 93 && layout->writeHighPlane == 94;
    if (!legacy && !redirect) {
        return Fail(reason, reasonSize, "ANE geometry is invalid");
    }
    const struct {
        uint64_t address;
        uint64_t length;
    } ranges[] = {
        {layout->traceRingBase, 0x18000},      {layout->traceRingCounter, 4},        {layout->scratchBase, layout->scratchSize}, {layout->hostVMInfo64ControlBase, 0x118},
        {layout->hostVMInfo64DataBase, 0x2cc}, {layout->socketPIDHashDescriptor, 8}, {layout->socketApertureCountPointer, 16},   {layout->socketDebug, 4},
        {layout->remoteCallTROLockReturn, 4},
    };
    for (size_t i = 0; i < sizeof(ranges) / sizeof(ranges[0]); ++i) {
        if (!Range(layout, ranges[i].address, ranges[i].length)) {
            return Fail(reason, reasonSize, "offset exceeds the BootKC");
        }
    }
    return 0;
}

static void SetRemoteOffsets(KRWKernelLayout* layout, uint8_t family) {
    static const uint16_t fields[][4] = {
        [KRWRemoteA13] = {0x430, 0x4d8, 0x424, 0x5ec}, [KRWRemoteA14] = {0x430, 0x4e0, 0x424, 0x5f4}, [KRWRemote438] = {0x438, 0x4e8, 0x42c, 0x614},
        [KRWRemote440] = {0x440, 0x4f0, 0x434, 0x614}, [KRWRemote448] = {0x448, 0x4f8, 0x43c, 0x614}, [KRWRemote450] = {0x450, 0x500, 0x444, 0x614},
    };
    layout->remoteCallTROSpillFromFP = (uint32_t)-72;
    layout->remoteCallThreadMutexOffset = fields[family][0];
    layout->remoteCallThreadCtidOffset = fields[family][1];
    layout->remoteCallThreadASTOffset = fields[family][2];
    layout->remoteCallTaskExcGuardOffset = fields[family][3];
    layout->remoteCallExceptionActionSize = 0x20;
}

int krw_offsets_find(const char* machine, const char* build, KRWKernelLayout* layout, char* reason, size_t reasonSize) {
    if (!machine || !build || !layout) {
        return Fail(reason, reasonSize, "missing offset lookup input");
    }
    const KRWOffsetRow* row = NULL;
    for (size_t i = 0; i < sizeof(kOffsets) / sizeof(kOffsets[0]); ++i) {
        if (strcmp(machine, kOffsets[i].machine) == 0 && strcmp(build, kOffsets[i].build) == 0) {
            row = &kOffsets[i];
            break;
        }
    }
    if (!row) return Fail(reason, reasonSize, "unsupported machine/build");
    memset(layout, 0, sizeof(*layout));
    layout->staticKernelBase = row->vaBits == 42 ? UINT64_C(0xfffffe000700c000) : UINT64_C(0xfffffff00700c000);
    layout->imageSize = row->imageSize;
    layout->traceRingBase = row->traceRingBase;
    layout->traceRingCounter = row->traceRingBase + 0x18000;
    layout->scratchBase = row->scratchBase;
    layout->scratchSize = 0x3000;
    layout->hostVMInfo64ControlBase = row->hostControl;
    layout->hostVMInfo64DataBase = row->hostData;
    layout->hostVMInfo64Size = 0x1a0;
    layout->bulkReadControlBase = row->hostControl + 0xf0;
    layout->bulkReadDataBase = row->hostData + 0x29c;
    layout->bulkReadAckControlBase = row->hostControl + 0x28;
    layout->bulkReadAckDataBase = row->hostData + 0x1a0;
    layout->socketPIDHashDescriptor = row->socketPIDHash;
    layout->socketApertureCountPointer = row->socketApertureCount;
    layout->socketApertureTablePointer = row->socketApertureCount + 8;
    layout->socketDebug = row->socketDebug;
    layout->remoteCallTROLockReturn = row->remoteLockReturn;
    if (row->vaBits == 42) {
        layout->remoteCallTaskSharedRegionSlideOffset = strncmp(row->build, "24A", 3) == 0 ? 0x644 : 0x640;
    }
    layout->aneGeneration = row->aneGeneration;
    if (row->geometry == KRWGeometryRedirect) {
        layout->redirectGeometry = 1;
        layout->writeLowPlane = 93;
        layout->writeHighPlane = 94;
    } else {
        layout->writeLowPlane = 91;
        layout->writeHighPlane = 92;
    }
    SetRemoteOffsets(layout, row->remoteFamily);
    return krw_offsets_validate(layout, reason, reasonSize);
}
