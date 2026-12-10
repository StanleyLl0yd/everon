#import <Foundation/Foundation.h>

FOUNDATION_EXPORT const uint64_t EveronUpdateDayMs;
FOUNDATION_EXPORT uint64_t EveronUpdateInitialDelay(uint64_t last, uint64_t now);

@interface EveronUpdateSchedule : NSObject
@property(nonatomic, readonly) BOOL running;
@property(nonatomic, readonly) BOOL manual;
- (void)restoreLast:(uint64_t)last now:(uint64_t)now tick:(uint64_t)tick;
- (uint64_t)remainingAt:(uint64_t)tick;
- (BOOL)startAutomatic:(BOOL)automatic manual:(BOOL)manual tick:(uint64_t)tick;
- (BOOL)completeAt:(uint64_t)tick;
- (uint64_t)reconciledAttemptAt:(uint64_t)now tick:(uint64_t)tick;
@end
