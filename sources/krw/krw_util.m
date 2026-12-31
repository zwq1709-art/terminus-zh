#import "krw_util.h"

#import <string.h>

BOOL krw_is_kernel_address(uint64_t address) {
    // Kernel logical tags occupy bits 59:56. Normalize only those four bits
    // for validation. The carrier still receives the original tagged address.
    uint64_t normalized = address | 0x0f00000000000000ULL;
    return (normalized & 0xffff800000000000ULL) == 0xffff800000000000ULL;
}

BOOL krw_is_kernel_range(uint64_t address, size_t size) {
    if (size == 0) return YES;
    uint64_t last = 0;
    return krw_is_kernel_address(address) && !__builtin_add_overflow(address, (uint64_t)size - 1, &last) && krw_is_kernel_address(last);
}

uint64_t krw_canonical_pointer(uint64_t raw, uint32_t bits) {
    if (bits != 39 && bits != 42) return 0;
    uint64_t mask = (UINT64_C(1) << bits) - 1;
    uint64_t value = raw & mask;
    return value & (UINT64_C(1) << (bits - 1)) ? value | ~mask : value;
}

uint64_t krw_access_pointer(uint64_t raw, uint32_t bits) {
    uint64_t canonical = krw_canonical_pointer(raw, bits);
    uint64_t tagMask = UINT64_C(0x0f00000000000000);
    return bits == 42 ? (canonical & ~tagMask) | (raw & tagMask) : canonical;
}

uint32_t krw_pid_hash(uint32_t pid) {
    pid ^= pid >> 16;
    pid *= UINT32_C(0x7feb352d);
    pid ^= pid >> 15;
    pid *= UINT32_C(0x846ca68b);
    return pid ^ (pid >> 16);
}

NSString* krw_hex(uint64_t value) {
    return [NSString stringWithFormat:@"0x%016llx", value];
}

uint32_t krw_read_u32(NSData* data, NSUInteger offset) {
    uint32_t value = 0;
    if (offset <= data.length && sizeof(value) <= data.length - offset) memcpy(&value, (const uint8_t*)data.bytes + offset, sizeof(value));
    return value;
}

BOOL krw_write_u32(NSMutableData* data, NSUInteger offset, uint32_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t*)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}

BOOL krw_write_u64(NSMutableData* data, NSUInteger offset, uint64_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t*)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}
