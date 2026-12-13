#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Extract only the fixed Everon bundle layout into a new private, empty directory.
// Called after publisher authentication; exposed to native regression tests too.
// On failure the caller owns cleanup of the private directory.
FOUNDATION_EXPORT BOOL EveronExtractUpdateBundle(NSData *archive, NSString *version, NSURL *privateRoot);

// Store/read the bounded raw envelope in an owned private directory. These
// operations do not authenticate anything; callers must verify the pinned
// signature and archive digest before using the returned bytes.
FOUNDATION_EXPORT BOOL EveronWriteUpdateEnvelope(NSURL *privateRoot, NSData *manifest, NSData *signature, NSData *archive);
FOUNDATION_EXPORT NSDictionary<NSString *, NSData *> * _Nullable EveronReadUpdateEnvelope(NSURL *privateRoot);

// Authenticate the original envelope again and create a private sibling stage of
// the running application. Returns the root containing Everon.app; caller owns it.
// No modification of the running bundle or execution occurs here.
FOUNDATION_EXPORT NSURL * _Nullable EveronStageUpdate(NSDictionary<NSString *, id> *offer, NSData *archive, NSString *currentVersion);

// Native transaction primitive. Only a trusted helper may call this after
// authenticating the candidate, binding both open bundle descriptors to its
// installation and waiting for the old process to exit. No path is accepted
// from release metadata. Reverse the bundle descriptors for rollback.
typedef NS_ENUM(NSInteger, EveronBundleSwapResult) {
    EveronBundleNotSwapped,
    EveronBundleSwapped,
    EveronBundleRecoveryRequired
};
FOUNDATION_EXPORT EveronBundleSwapResult EveronSwapUpdateBundles(int parentFD, const char *originalName,
                                                                int stageFD, int originalFD, int candidateFD);

// Preserve the original bundle quarantine without weakening Gatekeeper.
FOUNDATION_EXPORT BOOL EveronPreserveUpdateQuarantine(NSURL *original, NSURL *candidate);

NS_ASSUME_NONNULL_END
