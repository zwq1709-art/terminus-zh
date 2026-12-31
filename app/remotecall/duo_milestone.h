#import <Foundation/Foundation.h>

#import "krw.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT BOOL krw_duo_worker_io_quarantined(void);
FOUNDATION_EXPORT BOOL krw_duo_remote_call(krw_log_block_t _Nullable logger, NSError** error);

NS_ASSUME_NONNULL_END
