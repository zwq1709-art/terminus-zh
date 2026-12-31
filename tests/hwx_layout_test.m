#import <Foundation/Foundation.h>

#import "../sources/krw/target.h"

#define CHECK(value)                                                     \
    do {                                                                 \
        if (!(value)) {                                                  \
            fprintf(stderr, "HWX FAIL line %d: %s\n", __LINE__, #value); \
            return 1;                                                    \
        }                                                                \
    } while (0)

int main(void) {
    @autoreleasepool {
        const KRWZeroMapLayout* layouts[] = {
            &krw_zero_generic_layout, &krw_zero_h12_layout, &krw_zero_redirect_layout, &krw_zero_s6_layout, &krw_zero_s9_layout,
        };
        for (NSUInteger i = 0; i < 5; ++i) {
            NSUInteger pairs = i == 2 ? 2 : 1;
            CHECK(layouts[i]->pairCount == pairs);
        }
        CHECK(krw_maximum_write_layout.loadControlFileOffset == 0x5158);
        CHECK(krw_exact_write_layout.mapFileOffsets[5] == 0x7070);
    }
    puts("HWX OFFSETS PASS");
    return 0;
}
