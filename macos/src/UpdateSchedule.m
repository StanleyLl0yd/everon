#import "UpdateSchedule.h"

const uint64_t EveronUpdateDayMs = 86400000;
static uint64_t elapsed(uint64_t now, uint64_t last) { return now >= last ? now-last : 0; }
static uint64_t nextDay(uint64_t tick) { return UINT64_MAX - tick < EveronUpdateDayMs ? UINT64_MAX : tick + EveronUpdateDayMs; }
uint64_t EveronUpdateInitialDelay(uint64_t last, uint64_t now) {
    if (last == 0) return 0;
    uint64_t age = elapsed(now, last);
    return age >= EveronUpdateDayMs ? 0 : EveronUpdateDayMs - age;
}
@interface EveronUpdateSchedule ()
@property(nonatomic, readwrite) BOOL running;
@property(nonatomic, readwrite) BOOL manual;
@property(nonatomic) uint64_t due;
@end
@implementation EveronUpdateSchedule
- (void)restoreLast:(uint64_t)last now:(uint64_t)now tick:(uint64_t)tick {
    uint64_t delay = EveronUpdateInitialDelay(last, now);
    self.due = UINT64_MAX - tick < delay ? UINT64_MAX : tick + delay;
    self.running = NO;
    self.manual = NO;
}
- (uint64_t)remainingAt:(uint64_t)tick { return elapsed(self.due, tick); }
- (BOOL)startAutomatic:(BOOL)automatic manual:(BOOL)manual tick:(uint64_t)tick {
    if (self.running) { self.manual = self.manual || manual; return NO; }
    if (!manual && (!automatic || [self remainingAt:tick] != 0)) return NO;
    self.running = YES;
    self.manual = manual;
    self.due = nextDay(tick);
    return YES;
}
- (BOOL)completeAt:(uint64_t)tick {
    if (!self.running) return NO;
    BOOL manual = self.manual;
    self.running = NO;
    self.manual = NO;
    self.due = nextDay(tick);
    return manual;
}
- (uint64_t)reconciledAttemptAt:(uint64_t)now tick:(uint64_t)tick {
    uint64_t remaining = [self remainingAt:tick];
    return elapsed(now, EveronUpdateDayMs - (remaining < EveronUpdateDayMs ? remaining : EveronUpdateDayMs));
}
@end
