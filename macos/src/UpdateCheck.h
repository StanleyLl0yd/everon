#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Completion runs on the main queue. A nil version is an unavailable or invalid response.
// This discovery result is never an authorization to install an update.
FOUNDATION_EXPORT void EveronFetchLatestRelease(void (^completion)(NSString * _Nullable version));

NS_ASSUME_NONNULL_END
