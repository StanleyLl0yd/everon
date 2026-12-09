#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Extract only the fixed Everon bundle layout into a new private, empty directory.
// Called after publisher authentication; exposed to native regression tests too.
// On failure the caller owns cleanup of the private directory.
FOUNDATION_EXPORT BOOL EveronExtractUpdateBundle(NSData *archive, NSString *version, NSURL *privateRoot);

// Authenticate the original envelope again and create a private sibling stage of
// the running application. Returns the root containing Everon.app; caller owns it.
// No modification of the running bundle or execution occurs here.
FOUNDATION_EXPORT NSURL * _Nullable EveronStageUpdate(NSDictionary<NSString *, id> *offer, NSData *archive, NSString *currentVersion);

NS_ASSUME_NONNULL_END
