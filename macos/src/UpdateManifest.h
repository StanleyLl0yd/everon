#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Untrusted input is accepted only after the native signature and stable-version checks.
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable EveronParseUpdateManifest(NSData *data);
FOUNDATION_EXPORT BOOL EveronVerifyUpdateSignature(NSData *data, NSData *signature, NSData *modulus);
FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable EveronAuthenticateUpdateManifest(NSData *data, NSData *signature, NSData *modulus, NSString *currentVersion);

FOUNDATION_EXPORT NSDictionary<NSString *, id> * _Nullable EveronAuthenticatePinnedManifest(NSData *data, NSData *signature, NSString *currentVersion);
FOUNDATION_EXPORT NSString * _Nullable EveronParseLatestRelease(NSData *data);

FOUNDATION_EXPORT BOOL EveronVersionNewer(NSString *candidate, NSString *current);

NS_ASSUME_NONNULL_END
