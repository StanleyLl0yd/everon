#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Worker-only. Called after explicit installation approval. YES means the
// bound helper is ready and authorized; the app must then terminate normally.
FOUNDATION_EXPORT BOOL EveronStartUpdateHelper(NSURL *stage);

// Private same-executable entry. Requires inherited stage and control handles
// from the live original process; direct invocation is rejected.
FOUNDATION_EXPORT int EveronRunUpdateHelper(void);

// Called only after normal app initialization completes.
FOUNDATION_EXPORT void EveronAcknowledgeUpdateReady(void);

NS_ASSUME_NONNULL_END
