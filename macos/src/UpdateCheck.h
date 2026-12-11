#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Completion runs on the main queue. A nil version is an unavailable or invalid response.
// This discovery result is never an authorization to install an update.
FOUNDATION_EXPORT void EveronFetchLatestRelease(void (^completion)(NSString * _Nullable version));

// YES + nil: no newer release. NO: discovery/authentication failure.
// Only a newer manifest authenticated by the embedded publisher key is returned.
FOUNDATION_EXPORT void EveronFetchVerifiedUpdate(NSString *currentVersion, void (^completion)(NSDictionary<NSString *, id> * _Nullable manifest, BOOL checked));
FOUNDATION_EXPORT BOOL EveronAllowedAssetRedirect(NSURL *url);

// Caller may cancel the native task. No unverified payload is returned.
// This only verifies downloaded archive bytes, not bundle extraction or installation.
FOUNDATION_EXPORT NSURLSessionDataTask * _Nullable EveronDownloadVerifiedUpdate(NSDictionary<NSString *, id> *offer, NSString *currentVersion, void (^completion)(NSData * _Nullable data));
FOUNDATION_EXPORT BOOL EveronMatchesUpdateAsset(NSData *data, NSUInteger expectedSize, NSString *expectedDigest);

NS_ASSUME_NONNULL_END
