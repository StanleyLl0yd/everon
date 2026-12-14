#import "RuntimePolicy.h"
#import "PowerManager.h"
#include <stdio.h>
#include <stdlib.h>

static void check(BOOL condition, const char *name) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", name); exit(1); }
    printf("PASS: %s\n", name);
}
int main(void) {
    @autoreleasepool {
        for (int mask=0;mask<64;mask++) {
            BOOL enabled=(mask&1)!=0, display=(mask&2)!=0, respect=(mask&4)!=0;
            BOOL allow=(mask&8)!=0, batteryOrUnknown=(mask&16)!=0, saver=(mask&32)!=0;
            EveronPowerDecision d=EveronDecidePower(enabled,display,respect,allow,batteryOrUnknown,saver);
            if (d.paused!=(enabled&&respect&&saver) || d.active!=(enabled&&!d.paused) ||
                d.display!=(d.active&&display&&(!batteryOrUnknown||allow))) check(NO,"power policy");
        }
        check(YES,"64 power combinations");
        NSCalendar *calendar=[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        calendar.timeZone=[NSTimeZone timeZoneWithName:@"Europe/Berlin"];
        NSDateComponents *c=[NSDateComponents new]; c.year=2026;c.month=12;c.day=31;c.hour=23;c.minute=59;
        NSDate *now=[calendar dateFromComponents:c];
        NSDate *end=EveronNextTime(calendar,now,0,0);
        check([end timeIntervalSinceDate:now]==60,"year rollover");
        check([EveronNextTime(calendar,now,23,59) timeIntervalSinceDate:now]==86400,"equal minute goes to tomorrow");
        check(EveronNextTime(calendar,now,24,0)==nil,"invalid until");
        c.year=2026;c.month=3;c.day=29;c.hour=1;c.minute=30;
        now=[calendar dateFromComponents:c];end=EveronNextTime(calendar,now,2,30);
        check(end && [end compare:now]==NSOrderedDescending && [end timeIntervalSinceDate:now]<=7200,"DST gap");
        check(EveronRemaining([now dateByAddingTimeInterval:120],160,now,100)==60,"monotonic duration");
        check(EveronRemaining([now dateByAddingTimeInterval:-500],160,now,100)==60,"wall clock adjustment");
        check(EveronRemaining(end,160,now,161)==0,"expired duration");
        check(EveronRemaining(nil,0,now,0)==-1,"indefinite");
        NSInteger n=0;
        check(EveronParseInteger(@"5",5,1440,&n)&&n==5,"minimum duration");
        check(!EveronParseInteger(@"5x",5,1440,&n)&&!EveronParseInteger(@"1441",5,1440,&n),"invalid duration");
        PowerManager *power=[PowerManager new];
        check([power setEnabled:YES keepDisplayAwake:NO error:NULL],"native system assertion");
        check([power setEnabled:YES keepDisplayAwake:YES error:NULL],"native display assertion");
        check([power setEnabled:YES keepDisplayAwake:YES error:NULL],"idempotent assertion");
        check([power setEnabled:NO keepDisplayAwake:NO error:NULL],"release assertions");
    }
    return 0;
}
