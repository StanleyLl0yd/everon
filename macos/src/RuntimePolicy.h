#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, EveronTimerMode) {
    EveronIndefinite, EveronDuration, EveronUntil
};
typedef struct { BOOL active; BOOL display; BOOL paused; } EveronPowerDecision;
EveronPowerDecision EveronDecidePower(BOOL enabled, BOOL display, BOOL respectSaver, BOOL allowBattery, BOOL batteryOrUnknown, BOOL lowPower);
NSTimeInterval EveronContinuousNow(void);
NSDate *EveronNextTime(NSCalendar *calendar, NSDate *now, NSInteger hour, NSInteger minute);
NSTimeInterval EveronRemaining(NSDate *end, NSTimeInterval durationDeadline, NSDate *now, NSTimeInterval continuousNow);
BOOL EveronParseInteger(NSString *text, NSInteger minimum, NSInteger maximum, NSInteger *value);
