#include "offsets.h"

#include <assert.h>
#include <stdio.h>

static void Check(const char* machine, const char* build, uint64_t base, uint32_t generation, uint32_t redirect, uint32_t mutex) {
    KRWKernelLayout layout = {0};
    char reason[128] = {0};
    assert(krw_offsets_find(machine, build, &layout, reason, sizeof(reason)) == 0);
    assert(layout.staticKernelBase == base);
    assert(layout.aneGeneration == generation);
    assert(layout.redirectGeometry == redirect);
    assert(layout.remoteCallThreadMutexOffset == mutex);
    uint32_t sharedSlide = base == UINT64_C(0xfffffe000700c000) ? (build[2] == 'A' ? 0x644 : 0x640) : 0;
    assert(layout.remoteCallTaskSharedRegionSlideOffset == sharedSlide);
    assert(krw_offsets_validate(&layout, reason, sizeof(reason)) == 0);
}

int main(void) {
    static const char* profiles[][2] = {
        {"iPad14,5", "24A446"},     {"iPad16,1", "24B156"},     {"iPad17,1", "24B156"},     {"iPhone12,1", "24B119"}, {"iPhone12,1", "24B156"}, {"iPhone12,3", "24B156"}, {"iPhone12,5", "24B156"},
        {"iPhone12,8", "24A446"},   {"iPhone12,8", "24B156"},   {"iPhone13,1", "24A437"},   {"iPhone13,1", "24A446"}, {"iPhone13,3", "24A446"}, {"iPhone13,4", "24A446"}, {"iPhone14,2", "24A446"},
        {"iPhone14,3", "24A437"},   {"iPhone14,3", "24A446"},   {"iPhone14,4", "24B119"},   {"iPhone14,5", "24B156"}, {"iPhone14,7", "24A446"}, {"iPhone15,2", "24A446"}, {"iPhone15,2", "24B119"},
        {"iPhone15,2", "24B156"},   {"iPhone15,3", "24B156"},   {"iPhone15,4", "24A446"},   {"iPhone16,1", "24A446"}, {"iPhone16,1", "24B156"}, {"iPhone16,2", "24A437"}, {"iPhone16,2", "24A446"},
        {"iPhone17,1", "24A437"},   {"iPhone17,1", "24A446"},   {"iPhone17,3", "24A446"},   {"iPhone17,5", "24A446"}, {"iPhone18,1", "24A446"}, {"iPhone18,1", "24B156"}, {"iPhone18,2", "24A446"},
        {"iPhone18,2", "24B156"},   {"iPhone18,3", "24B119"},   {"iPhone18,3", "24B156"},   {"iPhone18,4", "24A446"}, {"iPhone18,4", "24B156"}, {"iPhone19,2", "24A446"}, {"iPhone19,3", "24A446"},
        {"iPhone19,4", "24A94232"}, {"iPhone19,4", "24A94425"}, {"iPhone19,4", "24B91034"},
    };
    for (size_t i = 0; i < sizeof(profiles) / sizeof(profiles[0]); ++i) {
        KRWKernelLayout layout = {0};
        assert(krw_offsets_find(profiles[i][0], profiles[i][1], &layout, NULL, 0) == 0);
    }
    Check("iPhone12,5", "24B156", UINT64_C(0xfffffff00700c000), KRWANEGenerationH11, 0, 0x430);
    Check("iPhone15,4", "24A446", UINT64_C(0xfffffff00700c000), KRWANEGenerationH11, 1, 0x438);
    Check("iPad17,1", "24B156", UINT64_C(0xfffffe000700c000), KRWANEGenerationH16, 0, 0x448);
    Check("iPhone19,2", "24A446", UINT64_C(0xfffffe000700c000), KRWANEGenerationH16, 1, 0x450);
    KRWKernelLayout unknown = {0};
    assert(krw_offsets_find("iPhone0,0", "0A0", &unknown, NULL, 0) != 0);
    puts("OFFSETS PASS");
    return 0;
}
