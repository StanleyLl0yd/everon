#import "PowerManager.h"
#import <IOKit/pwr_mgt/IOPMLib.h>

@implementation PowerManager {
    IOPMAssertionID _systemAssertion;
    IOPMAssertionID _displayAssertion;
}

- (IOReturn)releaseAssertion:(IOPMAssertionID *)assertion {
    if (*assertion == kIOPMNullAssertionID) return kIOReturnSuccess;
    IOReturn result = IOPMAssertionRelease(*assertion);
    if (result == kIOReturnSuccess) *assertion = kIOPMNullAssertionID;
    return result;
}

- (BOOL)setEnabled:(BOOL)enabled keepDisplayAwake:(BOOL)keepDisplayAwake error:(NSError **)error {
    IOReturn result = kIOReturnSuccess;
    if (!enabled || !keepDisplayAwake) result = [self releaseAssertion:&_displayAssertion];
    if (!enabled) {
        IOReturn systemResult = [self releaseAssertion:&_systemAssertion];
        if (result == kIOReturnSuccess) result = systemResult;
    } else if (result == kIOReturnSuccess) {
        if (_systemAssertion == kIOPMNullAssertionID) {
            IOPMAssertionID idValue = kIOPMNullAssertionID;
            result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,
                kIOPMAssertionLevelOn, CFSTR("Everon is keeping the Mac awake"), &idValue);
            if (result == kIOReturnSuccess) _systemAssertion = idValue;
        }
        if (result == kIOReturnSuccess && keepDisplayAwake && _displayAssertion == kIOPMNullAssertionID) {
            IOPMAssertionID idValue = kIOPMNullAssertionID;
            result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep,
                kIOPMAssertionLevelOn, CFSTR("Everon is keeping the display awake"), &idValue);
            if (result == kIOReturnSuccess) _displayAssertion = idValue;
        }
    }
    if (result == kIOReturnSuccess) return YES;
    if (enabled) {
        [self releaseAssertion:&_displayAssertion];
        [self releaseAssertion:&_systemAssertion];
    }
    if (error) *error = [NSError errorWithDomain:@"io.github.stanleyll0yd.everon.power" code:result userInfo:nil];
    return NO;
}

- (void)dealloc {
    [self releaseAssertion:&_displayAssertion];
    [self releaseAssertion:&_systemAssertion];
}
@end
