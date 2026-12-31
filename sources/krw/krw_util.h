#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL krw_is_kernel_address(uint64_t address);
// Returns true when all `size` bytes, starting at `address`, are in the
// canonical kernel address range. A zero-byte range touches no memory.
BOOL krw_is_kernel_range(uint64_t address, size_t size);
uint64_t krw_canonical_pointer(uint64_t raw, uint32_t bits);
uint64_t krw_access_pointer(uint64_t raw, uint32_t bits);
uint32_t krw_pid_hash(uint32_t pid);
NSString* krw_hex(uint64_t value);

uint32_t krw_read_u32(NSData* data, NSUInteger offset);
BOOL krw_write_u32(NSMutableData* data, NSUInteger offset, uint32_t value);
BOOL krw_write_u64(NSMutableData* data, NSUInteger offset, uint64_t value);

NS_ASSUME_NONNULL_END
