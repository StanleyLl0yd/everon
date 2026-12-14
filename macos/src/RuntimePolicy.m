#import "RuntimePolicy.h"
#import <mach/mach_time.h>
#include <math.h>

EveronPowerDecision EveronDecidePower(BOOL enabled, BOOL display, BOOL respectSaver, BOOL allowBattery, BOOL batteryOrUnknown, BOOL lowPower) {
    BOOL paused = enabled && respectSaver && lowPower;
    BOOL active = enabled && !paused;
    return (EveronPowerDecision){active, active && display && (!batteryOrUnknown || allowBattery), paused};
}
NSTimeInterval EveronContinuousNow(void) {
    mach_timebase_info_data_t info;
    mach_timebase_info(&info);
    return (double)mach_continuous_time() * (double)info.numer / (double)info.denom / 1e9;
}
NSDate *EveronNextTime(NSCalendar *calendar, NSDate *now, NSInteger hour, NSInteger minute) {
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return nil;
    NSDateComponents *c = [NSDateComponents new];
    c.hour = hour; c.minute = minute; c.second = 0;
    return [calendar nextDateAfterDate:now matchingComponents:c options:NSCalendarMatchNextTime | NSCalendarMatchFirst];
}
NSTimeInterval EveronRemaining(NSDate *end, NSTimeInterval durationDeadline, NSDate *now, NSTimeInterval continuousNow) {
    if (!end) return -1;
    return fmax(0.0, durationDeadline > 0 ? durationDeadline - continuousNow : [end timeIntervalSinceDate:now]);
}
BOOL EveronParseInteger(NSString *text, NSInteger minimum, NSInteger maximum, NSInteger *value) {
    NSScanner *scanner = [NSScanner scannerWithString:text];
    NSInteger parsed = 0;
    if (![scanner scanInteger:&parsed] || !scanner.isAtEnd || parsed < minimum || parsed > maximum) return NO;
    *value = parsed;
    return YES;
}
