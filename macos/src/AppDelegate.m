#import "AppDelegate.h"

#import "HotkeyManager.h"
#import "Localization.h"
#import "PowerManager.h"
#import "RuntimePolicy.h"
#import "UpdateCheck.h"
#import "UpdateManifest.h"
#import "UpdateSchedule.h"
#import "UpdateInstall.h"
#import "UpdateStage.h"
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/pwr_mgt/IOPMLib.h>

#import <Carbon/Carbon.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UserNotifications/UserNotifications.h>

#include <math.h>

static NSString *const EveronWebsiteURL = @"https://stanleyll0yd.github.io/apps/everon/";
static NSString *const EveronPrivacyURL = @"https://stanleyll0yd.github.io/apps/everon/privacy/";

@interface AppDelegate ()
@property(nonatomic, strong) NSStatusItem *statusItem;
@property(nonatomic, strong) NSMenuItem *statusMenuItem;
@property(nonatomic, strong) PowerManager *powerManager;
@property(nonatomic, strong) HotkeyManager *hotkeyManager;
@property(nonatomic, strong) NSTimer *tickTimer;
@property(nonatomic, strong) NSTimer *updateTimer;
@property(nonatomic, strong) EveronUpdateSchedule *updateSchedule;
@property(nonatomic, copy) NSString *pendingUpdateMessage;
@property(nonatomic, copy) NSString *availableUpdateVersion;
@property(nonatomic, strong) NSMenuItem *updateMenuItem;
@property(nonatomic) BOOL pendingUpdateManual;
@property(nonatomic) BOOL reviewingUpdate;
@property(nonatomic, copy) NSDictionary<NSString *, id> *pendingUpdateOffer;
@property(nonatomic) BOOL installingUpdate;
@property(nonatomic, strong) NSTimer *keyPressTimer;
@property(nonatomic, strong) NSDate *timerEnd;
@property(nonatomic) BOOL enabled;
@property(nonatomic) BOOL paused;
@property(nonatomic) BOOL sleeping;
@property(nonatomic) BOOL powerFailed;
@property(nonatomic) BOOL dialogOpen;
@property(nonatomic) NSTimeInterval durationDeadline;
@property(nonatomic) CFRunLoopSourceRef powerSource;
@property(nonatomic, strong) NSImage *activeImage;
@property(nonatomic, strong) NSImage *inactiveImage;
- (void)powerChanged:(NSNotification *)notification;
- (NSString *)updateMenuTitle;
@end

static void PowerSourceChanged(void *context) {
    [(__bridge AppDelegate *)context powerChanged:nil];
}

static uint64_t updateWallMs(void) { return (uint64_t)fmax(0.0, NSDate.date.timeIntervalSince1970 * 1000.0); }
static uint64_t updateTickMs(void) { return (uint64_t)fmax(0.0, EveronContinuousNow() * 1000.0); }

@implementation AppDelegate

- (void)armUpdateCheck {
    [self.updateTimer invalidate];
    self.updateTimer = nil;
    if (!self.updateSchedule || self.updateSchedule.running || self.sleeping || self.installingUpdate || self.reviewingUpdate ||
        ![NSUserDefaults.standardUserDefaults boolForKey:@"AutoUpdateCheck"]) return;
    NSTimeInterval delay = fmax(0.01, [self.updateSchedule remainingAt:updateTickMs()] / 1000.0);
    self.updateTimer = [NSTimer timerWithTimeInterval:delay target:self selector:@selector(dailyUpdateCheck:) userInfo:nil repeats:NO];
    [NSRunLoop.mainRunLoop addTimer:self.updateTimer forMode:NSRunLoopCommonModes];
}
- (void)restoreUpdates {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    uint64_t now = updateWallMs();
    uint64_t last = [[defaults objectForKey:@"LastUpdateAttemptMs"] isKindOfClass:NSNumber.class] ?
        [[defaults objectForKey:@"LastUpdateAttemptMs"] unsignedLongLongValue] : 0;
    self.updateSchedule = [EveronUpdateSchedule new];
    [self.updateSchedule restoreLast:last now:now tick:updateTickMs()];
    if (last > now) [defaults setObject:@(now) forKey:@"LastUpdateAttemptMs"];
    [self armUpdateCheck];
}
- (void)dailyUpdateCheck:(NSTimer *)timer {
    (void)timer;
    [self startUpdateCheck:NO];
}
- (void)checkForUpdates:(id)sender {
    (void)sender;
    [self startUpdateCheck:YES];
}
- (void)startUpdateCheck:(BOOL)manual {
    if (self.installingUpdate || self.reviewingUpdate) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (![self.updateSchedule startAutomatic:[defaults boolForKey:@"AutoUpdateCheck"] manual:manual tick:updateTickMs()]) {
        [self armUpdateCheck];
        return;
    }
    [self.updateTimer invalidate];
    self.updateTimer = nil;
    [defaults setObject:@(updateWallMs()) forKey:@"LastUpdateAttemptMs"];
    NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    __weak AppDelegate *weakSelf = self;
    EveronFetchVerifiedUpdate(current, ^(NSDictionary * _Nullable manifest, BOOL checked) {
        AppDelegate *owner = weakSelf;
        if (!owner) return;
        BOOL show = [owner.updateSchedule completeAt:updateTickMs()];
        [defaults setObject:@(updateWallMs()) forKey:@"LastUpdateAttemptMs"];
        [owner armUpdateCheck];
        NSString *version = manifest[@"version"];
        owner.availableUpdateVersion = version;
        owner.updateMenuItem.title = [owner updateMenuTitle];
        owner.pendingUpdateManual = show;
        owner.pendingUpdateMessage = nil;
        owner.pendingUpdateOffer = nil;
        if (version && (show || [defaults boolForKey:@"AutoUpdateCheck"])) {
            owner.pendingUpdateOffer = manifest;
            owner.pendingUpdateMessage = [[Localization string:@"update_available"] stringByAppendingString:version];
        } else if (show) {
            owner.pendingUpdateOffer = nil;
            owner.pendingUpdateMessage = [Localization string:checked ? @"update_current" : @"update_failed"];
        }
        [owner flushPendingUpdate];
    });
}
- (void)flushPendingUpdate {
    if (self.dialogOpen || self.sleeping || self.installingUpdate || !self.pendingUpdateMessage) return;
    BOOL manual = self.pendingUpdateManual;
    NSDictionary *offer = self.pendingUpdateOffer;
    NSString *version = offer[@"version"];
    NSString *message = self.pendingUpdateMessage;
    self.pendingUpdateMessage = nil;
    self.pendingUpdateOffer = nil;
    if (!manual && ![NSUserDefaults.standardUserDefaults boolForKey:@"AutoUpdateCheck"]) return;
    self.dialogOpen = YES;
    self.reviewingUpdate = YES;
    [self.updateTimer invalidate];
    self.updateTimer = nil;
    @try {
        NSAlert *alert = [NSAlert new];
        alert.icon = NSApp.applicationIconImage;
        alert.messageText = message;
        if (version) {
            NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
            NSNumber *size = offer[@"assets"][@"macos-universal"][@"size"];
            alert.informativeText = [NSString stringWithFormat:@"%@ → %@\n%llu KiB",
                current, version, (size.unsignedLongLongValue + 1023ULL) / 1024ULL];
            [alert addButtonWithTitle:[Localization string:@"update_download"]];
            [alert addButtonWithTitle:[Localization string:@"common_cancel"]];
            [alert addButtonWithTitle:[Localization string:@"update_release_page"]];
            alert.buttons[0].keyEquivalent = @"";
            alert.buttons[1].keyEquivalent = @"\033";
            [NSUserDefaults.standardUserDefaults setObject:version forKey:@"LastUpdateNotified"];
        } else [alert addButtonWithTitle:[Localization string:@"common_ok"]];
        if (manual) [NSApp activateIgnoringOtherApps:YES];
        NSModalResponse response = [alert runModal];
        if (version && response == NSAlertThirdButtonReturn) [self openUpdateRelease:version];
        if (version && response == NSAlertFirstButtonReturn) [self downloadUpdate:offer];
    } @finally {
        self.reviewingUpdate = NO;
        self.dialogOpen = NO;
        uint64_t tick = updateTickMs();
        if ([self.updateSchedule remainingAt:tick] == 0) {
            uint64_t now = updateWallMs();
            [self.updateSchedule restoreLast:now now:now tick:tick];
            [NSUserDefaults.standardUserDefaults setObject:@(now) forKey:@"LastUpdateAttemptMs"];
        }
        [self armUpdateCheck];
        [self flushPendingUpdate];
    }
}

- (void)openUpdateRelease:(NSString *)version {
    NSURL *url = [NSURL URLWithString:[@"https://github.com/StanleyLl0yd/everon/releases/tag/v" stringByAppendingString:version]];
    if (url) [NSWorkspace.sharedWorkspace openURL:url];
}
- (void)updateFallback:(NSString *)version {
    NSAlert *alert = [NSAlert new];
    alert.messageText = [Localization string:@"update_install_failed"];
    [alert addButtonWithTitle:[Localization string:@"update_release_page"]];
    [alert addButtonWithTitle:[Localization string:@"common_cancel"]];
    if ([alert runModal] == NSAlertFirstButtonReturn) [self openUpdateRelease:version];
}
- (NSAlert *)updateProgress:(NSString *)message cancel:(BOOL)cancel {
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    if (cancel) [alert addButtonWithTitle:[Localization string:@"common_cancel"]];
    else {
        NSButton *button = [alert addButtonWithTitle:[Localization string:@"common_ok"]];
        button.enabled = NO;
        button.keyEquivalent = @"";
    }
    NSProgressIndicator *progress = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0,0,240,20)];
    progress.indeterminate = YES;
    progress.style = NSProgressIndicatorStyleBar;
    [progress startAnimation:nil];
    alert.accessoryView = progress;
    return alert;
}
- (void)downloadUpdate:(NSDictionary<NSString *, id> *)offer {
    NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSString *version = offer[@"version"];
    if (self.installingUpdate || !version) return;
    self.installingUpdate = YES;
    [self.updateTimer invalidate];
    self.updateTimer = nil;
    @try {
        NSAlert *progress = [self updateProgress:[Localization string:@"update_downloading"] cancel:YES];
        __block BOOL done = NO, cancelled = NO;
        __block NSURL *stage = nil;
        NSURLSessionDataTask *task = EveronDownloadVerifiedUpdate(offer, current, ^(NSData * _Nullable data) {
            if (cancelled || !data) {
                done = YES;
                if (!cancelled) [NSApp stopModalWithCode:NSModalResponseOK];
                return;
            }
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                NSURL *prepared = EveronStageUpdate(offer, data, current);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (cancelled) {
                        if (prepared) [NSFileManager.defaultManager removeItemAtURL:prepared error:NULL];
                        done = YES;
                        return;
                    }
                    stage = prepared;
                    done = YES;
                    [NSApp stopModalWithCode:NSModalResponseOK];
                });
            });
        });
        (void)[progress runModal];
        if (!done) {
            cancelled = YES;
            [task cancel];
            // Keep the transaction busy until the cancelled task or staging
            // worker finishes. It cannot stop a later, unrelated modal dialog.
            while (!done) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
            return;
        }
        if (!stage) { [self updateFallback:version]; return; }
        NSAlert *confirm = [NSAlert new];
        confirm.messageText = [Localization string:@"update_install_confirm"];
        [confirm addButtonWithTitle:[Localization string:@"update_install_restart"]];
        [confirm addButtonWithTitle:[Localization string:@"common_cancel"]];
        if ([confirm runModal] != NSAlertFirstButtonReturn) {
            [NSFileManager.defaultManager removeItemAtURL:stage error:NULL];
            return;
        }
        [self persistState];
        if (![NSUserDefaults.standardUserDefaults synchronize]) {
            [NSFileManager.defaultManager removeItemAtURL:stage error:NULL];
            [self updateFallback:version];
            return;
        }
        NSAlert *preparing = [self updateProgress:[Localization string:@"update_preparing"] cancel:NO];
        __block BOOL authorized = NO, completed = NO;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            BOOL accepted = EveronStartUpdateHelper(stage);
            dispatch_async(dispatch_get_main_queue(), ^{
                authorized = accepted;
                completed = YES;
                [NSApp stopModalWithCode:NSModalResponseOK];
            });
        });
        // Do not permit a second installation or a premature process exit
        // between helper authorization and the controlled restart.
        while (!completed) (void)[preparing runModal];
        if (!authorized) {
            [NSFileManager.defaultManager removeItemAtURL:stage error:NULL];
            [self updateFallback:version];
            return;
        }
        self.installingUpdate = NO;
        [NSApp terminate:nil];
    } @finally {
        self.installingUpdate = NO;
        [self armUpdateCheck];
    }
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    return self.installingUpdate ? NSTerminateCancel : NSTerminateNow;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        @"Enabled": @NO,
        @"KeepDisplayAwake": @NO,
        @"NotifyOnToggle": @NO,
        @"AutoUpdateCheck": @YES,
        @"KeyPress": @0,
        @"KeyPressInterval": @60,
        @"LaunchAtLogin": @NO,
        @"Language": @"system",
        @"HotkeyPreset": @0,
        @"TimerMode": @0,
        @"TimerDuration": @60,
        @"TimerHour": @0,
        @"TimerMinute": @0,
        @"RespectBatterySaver": @NO,
        @"AllowDisplayOnBattery": @YES
    }];

    self.powerManager = [PowerManager new];
    self.hotkeyManager = [HotkeyManager new];
    __weak AppDelegate *weakSelf = self;
    self.hotkeyManager.handler = ^{
        [weakSelf toggleEnabled:nil];
    };

    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.enabled = [NSUserDefaults.standardUserDefaults boolForKey:@"Enabled"];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id savedEnd = [defaults objectForKey:@"TimerEnd"];
    NSInteger mode = [defaults integerForKey:@"TimerMode"];
    NSInteger minutes = [defaults integerForKey:@"TimerDuration"];
    NSInteger hour = [defaults integerForKey:@"TimerHour"], minute = [defaults integerForKey:@"TimerMinute"];
    if (mode < 0 || mode > 2 || minutes < 5 || minutes > 1440 || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
        self.enabled = NO;
        [defaults setInteger:0 forKey:@"TimerMode"];
        [defaults setInteger:60 forKey:@"TimerDuration"];
        [defaults setInteger:0 forKey:@"TimerHour"];
        [defaults setInteger:0 forKey:@"TimerMinute"];
        mode = 0;
    }
    NSInteger key = [defaults integerForKey:@"KeyPress"];
    if (key < 0 || key > 3) [defaults setInteger:0 forKey:@"KeyPress"];
    NSInteger period = [defaults integerForKey:@"KeyPressInterval"];
    if (period < 1 || period > 86400) [defaults setInteger:60 forKey:@"KeyPressInterval"];
    self.timerEnd = self.enabled && mode != EveronIndefinite && [savedEnd isKindOfClass:NSDate.class] ? savedEnd : nil;
    if (self.enabled && mode != EveronIndefinite) {
        NSTimeInterval remaining = [self.timerEnd timeIntervalSinceNow];
        if (!self.timerEnd || remaining <= 0 || !isfinite(remaining) || remaining > 48 * 3600.0 ||
            (mode == EveronDuration && remaining > minutes * 60.0 + 1)) {
            self.enabled = NO;
            self.timerEnd = nil;
        } else if (mode == EveronDuration) {
            self.durationDeadline = EveronContinuousNow() + remaining;
        }
    }
    [self persistState];
    NSString *activePath = [NSBundle.mainBundle pathForResource:@"Everon-menu" ofType:@"png"];
    NSString *inactivePath = [NSBundle.mainBundle pathForResource:@"Everon-menu-off" ofType:@"png"];
    self.activeImage = activePath ? [[NSImage alloc] initWithContentsOfFile:activePath] : nil;
    self.inactiveImage = inactivePath ? [[NSImage alloc] initWithContentsOfFile:inactivePath] : nil;
    if (!self.activeImage || !self.inactiveImage) {
        [NSApp terminate:nil];
        return;
    }
    for (NSImage *image in @[self.activeImage, self.inactiveImage]) {
        image.size = NSMakeSize(18,18);
        image.template = NO;
    }

    if (![self.hotkeyManager registerPreset:[NSUserDefaults.standardUserDefaults integerForKey:@"HotkeyPreset"]]) {
        [NSUserDefaults.standardUserDefaults setInteger:0 forKey:@"HotkeyPreset"];
    }

    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    [workspace addObserver:self selector:@selector(willSleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [workspace addObserver:self selector:@selector(didWake:) name:NSWorkspaceDidWakeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(powerChanged:) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(clockChanged:) name:NSSystemClockDidChangeNotification object:nil];
    self.powerSource = IOPSNotificationCreateRunLoopSource(PowerSourceChanged, (__bridge void *)self);
    if (self.powerSource) CFRunLoopAddSource(CFRunLoopGetMain(), self.powerSource, kCFRunLoopCommonModes);
    [self refreshRuntime];
    [self restoreUpdates];
    if (self.statusItem.button) EveronAcknowledgeUpdateReady();
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self.updateTimer invalidate];
    [self.tickTimer invalidate];
    [self.keyPressTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    if (self.powerSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), self.powerSource, kCFRunLoopCommonModes);
        CFRelease(self.powerSource);
        self.powerSource = NULL;
    }
    [self.powerManager setEnabled:NO keepDisplayAwake:NO error:NULL];
}

- (NSString *)updateMenuTitle {
    if (self.availableUpdateVersion) return [[Localization string:@"update_available"] stringByAppendingString:self.availableUpdateVersion];
    return [Localization string:@"menu_updates"];
}

- (void)rebuildMenu {
    NSMenu *menu = [NSMenu new];
    self.statusMenuItem = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
    self.statusMenuItem.enabled = NO;
    [menu addItem:self.statusMenuItem];
    [menu addItem:NSMenuItem.separatorItem];

    NSString *toggleTitle = [Localization string:self.enabled ? @"menu_disable" : @"menu_enable"];
    NSMenuItem *toggle = [[NSMenuItem alloc] initWithTitle:toggleTitle
                                                   action:@selector(toggleEnabled:)
                                            keyEquivalent:@""];
    toggle.target = self;
    [menu addItem:toggle];

    NSMenuItem *timerRoot = [[NSMenuItem alloc] initWithTitle:[Localization string:@"menu_timer"]
                                                       action:nil
                                                keyEquivalent:@""];
    NSMenu *timerMenu = [NSMenu new];
    [self addTimerItem:[Localization string:@"timer_15"] minutes:15 menu:timerMenu];
    [self addTimerItem:[Localization string:@"timer_30"] minutes:30 menu:timerMenu];
    [self addTimerItem:[Localization string:@"timer_60"] minutes:60 menu:timerMenu];
    [self addTimerItem:[Localization string:@"timer_120"] minutes:120 menu:timerMenu];
    [timerMenu addItem:NSMenuItem.separatorItem];

    NSMenuItem *custom = [[NSMenuItem alloc] initWithTitle:[Localization string:@"timer_custom"]
                                                    action:@selector(showCustomTimer:)
                                             keyEquivalent:@""];
    custom.target = self;
    [timerMenu addItem:custom];
    NSMenuItem *until = [[NSMenuItem alloc] initWithTitle:[Localization string:@"timer_until"]
                                                   action:@selector(showUntilTimer:)
                                            keyEquivalent:@""];
    until.target = self;
    [timerMenu addItem:until];
    timerRoot.submenu = timerMenu;
    [menu addItem:timerRoot];

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:[Localization string:@"menu_settings"]
                                                      action:@selector(showSettings:)
                                               keyEquivalent:@","];
    settings.target = self;
    [menu addItem:settings];

    NSMenuItem *about = [[NSMenuItem alloc] initWithTitle:[Localization string:@"menu_about"]
                                                   action:@selector(showAbout:)
                                            keyEquivalent:@""];
    about.target = self;
    [menu addItem:about];
    NSMenuItem *updates = [[NSMenuItem alloc] initWithTitle:[self updateMenuTitle] action:@selector(checkForUpdates:) keyEquivalent:@""];
    self.updateMenuItem = updates;
    updates.target = self;
    [menu addItem:updates];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:[Localization string:@"menu_quit"]
                                                  action:@selector(terminate:)
                                           keyEquivalent:@"q"];
    quit.target = NSApp;
    [menu addItem:quit];

    self.statusItem.menu = menu;
    [self updateStatus];
}

- (void)addTimerItem:(NSString *)title minutes:(NSInteger)minutes menu:(NSMenu *)menu {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                 action:@selector(startQuickTimer:)
                                          keyEquivalent:@""];
    item.target = self;
    item.tag = minutes;
    [menu addItem:item];
}

- (void)updateStatus {
    NSString *status = [Localization string:self.enabled ? @"status_enabled" : @"status_disabled"];
    if (self.paused) status = [status stringByAppendingFormat:@" · %@", [Localization string:@"status_paused"]];
    if (self.enabled && self.timerEnd) {
        NSTimeInterval remaining = [self remaining];
        if (remaining < 0) {
            remaining = 0;
        }
        NSInteger minutes = (NSInteger)ceil(remaining / 60.0);
        status = [NSString stringWithFormat:[Localization string:@"status_remaining"], status, (long)minutes];
    }
    self.statusMenuItem.title = status;
    self.statusItem.button.toolTip = status;

    NSImage *image = self.enabled && !self.paused && !self.powerFailed ? self.activeImage : self.inactiveImage;
    if (self.statusItem.button.image != image) self.statusItem.button.image = image;
    [self.statusItem.button setAccessibilityLabel:status];
}

- (void)toggleEnabled:(id)sender {
    (void)sender;
    [self setEnabledAndRestartTimer:!self.enabled];
}

- (NSTimeInterval)remaining {
    return EveronRemaining(self.timerEnd, self.durationDeadline, NSDate.date, EveronContinuousNow());
}

- (void)startConfiguredTimer {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    self.timerEnd = nil;
    self.durationDeadline = 0;
    if (!self.enabled) return;
    NSInteger mode = [defaults integerForKey:@"TimerMode"];
    if (mode == EveronDuration) {
        NSTimeInterval seconds = [defaults integerForKey:@"TimerDuration"] * 60.0;
        self.durationDeadline = EveronContinuousNow() + seconds;
        self.timerEnd = [NSDate dateWithTimeIntervalSinceNow:seconds];
    } else if (mode == EveronUntil) {
        self.timerEnd = EveronNextTime(NSCalendar.currentCalendar, NSDate.date,
            [defaults integerForKey:@"TimerHour"], [defaults integerForKey:@"TimerMinute"]);
        if (!self.timerEnd) self.enabled = NO;
    }
}

- (void)setEnabledAndRestartTimer:(BOOL)enabled {
    self.enabled = enabled;
    [self startConfiguredTimer];
    [self persistState];
    [self refreshRuntime];
    [self rebuildMenu];
    if (!self.powerFailed) [self notify:[Localization string:self.enabled ? @"notification_enabled" : @"notification_disabled"]];
}

- (void)refreshRuntime {
    if (self.sleeping) return;
    BOOL expired = self.enabled && self.timerEnd && [self remaining] <= 0;
    if (expired) {
        self.enabled = NO;
        [self startConfiguredTimer];
        [self persistState];
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    CFStringRef source = info ? IOPSGetProvidingPowerSourceType(info) : NULL;
    BOOL externalPower = source && CFEqual(source, CFSTR(kIOPMACPowerKey));
    if (info) CFRelease(info);
    EveronPowerDecision decision = EveronDecidePower(self.enabled, [defaults boolForKey:@"KeepDisplayAwake"],
        [defaults boolForKey:@"RespectBatterySaver"], [defaults boolForKey:@"AllowDisplayOnBattery"],
        !externalPower, NSProcessInfo.processInfo.lowPowerModeEnabled);
    self.paused = decision.paused;
    BOOL failed = ![self.powerManager setEnabled:decision.active keepDisplayAwake:decision.display error:NULL];
    BOOL warn = failed && !self.powerFailed;
    self.powerFailed = failed;
    if (failed) {
        self.enabled = NO;
        self.paused = NO;
        [self startConfiguredTimer];
        [self persistState];
    }
    [self updateKeyPressTimer];
    [self.tickTimer invalidate];
    self.tickTimer = nil;
    if (self.timerEnd || self.powerFailed || (self.enabled && !self.powerSource)) {
        NSTimeInterval delay = self.timerEnd ? fmax(0.01, fmin(60.0, [self remaining])) : 30;
        self.tickTimer = [NSTimer timerWithTimeInterval:delay target:self selector:@selector(tick:) userInfo:nil repeats:NO];
        [NSRunLoop.mainRunLoop addTimer:self.tickTimer forMode:NSRunLoopCommonModes];
    }
    if (!self.statusItem.menu || expired || warn) [self rebuildMenu]; else [self updateStatus];
    if (expired) [self notify:[Localization string:@"notification_expired"]];
    if (warn) [self showError:[Localization string:@"power_error"]];
}

- (void)powerChanged:(NSNotification *)notification {
    (void)notification;
    if (!NSThread.isMainThread) {
        [self performSelectorOnMainThread:@selector(powerChanged:) withObject:nil waitUntilDone:NO];
        return;
    }
    [self refreshRuntime];
}

- (void)clockChanged:(NSNotification *)notification {
    (void)notification;
    if (!NSThread.isMainThread) {
        [self performSelectorOnMainThread:@selector(clockChanged:) withObject:nil waitUntilDone:NO];
        return;
    }
    if (self.enabled && self.durationDeadline > 0) {
        self.timerEnd = [NSDate dateWithTimeIntervalSinceNow:[self remaining]];
        [self persistState];
    }
    [self refreshRuntime];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (self.updateSchedule && [defaults objectForKey:@"LastUpdateAttemptMs"])
        [defaults setObject:@([self.updateSchedule reconciledAttemptAt:updateWallMs() tick:updateTickMs()]) forKey:@"LastUpdateAttemptMs"];
    [self armUpdateCheck];
}

- (void)willSleep:(NSNotification *)notification {
    (void)notification;
    self.sleeping = YES;
    [self.updateTimer invalidate];
    self.updateTimer = nil;
    [self.keyPressTimer invalidate];
    self.keyPressTimer = nil;
    [self.tickTimer invalidate];
    self.tickTimer = nil;
}

- (void)didWake:(NSNotification *)notification {
    (void)notification;
    self.sleeping = NO;
    [self refreshRuntime];
    [self armUpdateCheck];
    [self flushPendingUpdate];
}

- (void)persistState {
    [NSUserDefaults.standardUserDefaults setBool:self.enabled forKey:@"Enabled"];
    if (self.timerEnd) {
        [NSUserDefaults.standardUserDefaults setObject:self.timerEnd forKey:@"TimerEnd"];
    } else {
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"TimerEnd"];
    }
}

- (void)startQuickTimer:(NSMenuItem *)sender {
    if (self.dialogOpen) return;
    [self startTimerForMinutes:sender.tag];
}

- (void)startTimerForMinutes:(NSInteger)minutes {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setInteger:EveronDuration forKey:@"TimerMode"];
    [defaults setInteger:minutes forKey:@"TimerDuration"];
    [self setEnabledAndRestartTimer:YES];
}

- (void)showCustomTimer:(id)sender {
    (void)sender;
    if (self.dialogOpen) return;
    self.dialogOpen = YES;
    @try {
    NSAlert *alert = [NSAlert new];
    alert.icon = NSApp.applicationIconImage;
    alert.messageText = [Localization string:@"custom_title"];
    alert.informativeText = [Localization string:@"custom_prompt"];
    [alert addButtonWithTitle:[Localization string:@"common_ok"]];
    [alert addButtonWithTitle:[Localization string:@"common_cancel"]];

    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 160, 24)];
    field.stringValue = @"60";
    alert.accessoryView = field;
    [NSApp activateIgnoringOtherApps:YES];

    if ([alert runModal] != NSAlertFirstButtonReturn) {
        return;
    }
    NSInteger minutes = 0;
    if (!EveronParseInteger(field.stringValue, 5, 1440, &minutes)) {
        [self showError:[Localization string:@"invalid_duration"]];
        return;
    }
    [self startTimerForMinutes:minutes];
    } @finally { self.dialogOpen = NO; [self flushPendingUpdate]; }
}

- (void)showUntilTimer:(id)sender {
    (void)sender;
    if (self.dialogOpen) return;
    self.dialogOpen = YES;
    @try {
    NSAlert *alert = [NSAlert new];
    alert.icon = NSApp.applicationIconImage;
    alert.messageText = [Localization string:@"until_title"];
    [alert addButtonWithTitle:[Localization string:@"common_ok"]];
    [alert addButtonWithTitle:[Localization string:@"common_cancel"]];

    NSDatePicker *picker = [[NSDatePicker alloc] initWithFrame:NSMakeRect(0, 0, 180, 28)];
    picker.datePickerStyle = NSDatePickerStyleTextFieldAndStepper;
    picker.datePickerElements = NSHourMinuteDatePickerElementFlag;
    picker.dateValue = [NSDate dateWithTimeIntervalSinceNow:3600];
    alert.accessoryView = picker;
    [NSApp activateIgnoringOtherApps:YES];

    if ([alert runModal] != NSAlertFirstButtonReturn) {
        return;
    }

    NSDateComponents *time = [NSCalendar.currentCalendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:picker.dateValue];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setInteger:EveronUntil forKey:@"TimerMode"];
    [defaults setInteger:time.hour forKey:@"TimerHour"];
    [defaults setInteger:time.minute forKey:@"TimerMinute"];
    [self setEnabledAndRestartTimer:YES];
    } @finally { self.dialogOpen = NO; [self flushPendingUpdate]; }
}

- (void)tick:(NSTimer *)timer {
    (void)timer;
    [self refreshRuntime];
}

- (void)updateKeyPressTimer {
    NSInteger key = [NSUserDefaults.standardUserDefaults integerForKey:@"KeyPress"];
    if (!self.enabled || self.paused || self.sleeping || self.powerFailed || key < 1 || key > 3 || !CGPreflightPostEventAccess()) {
        [self.keyPressTimer invalidate];
        self.keyPressTimer = nil;
        return;
    }
    if (self.keyPressTimer) return;

    NSTimeInterval interval = [NSUserDefaults.standardUserDefaults doubleForKey:@"KeyPressInterval"];
    if (interval < 1) {
        interval = 1;
    } else if (interval > 86400) {
        interval = 86400;
    }
    self.keyPressTimer = [NSTimer timerWithTimeInterval:interval target:self selector:@selector(sendSyntheticKey:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.keyPressTimer forMode:NSRunLoopCommonModes];
}

- (void)sendSyntheticKey:(NSTimer *)timer {
    (void)timer;
    [self refreshRuntime];
    if (!self.enabled || self.paused || self.sleeping || self.powerFailed || !CGPreflightPostEventAccess()) return;
    NSInteger setting = [NSUserDefaults.standardUserDefaults integerForKey:@"KeyPress"];
    CGKeyCode keyCode = 0;
    if (setting == 1) {
        keyCode = kVK_F15;
    } else if (setting == 2) {
        keyCode = kVK_F16;
    } else if (setting == 3) {
        keyCode = kVK_F17;
    } else {
        return;
    }

    CGEventRef down = CGEventCreateKeyboardEvent(NULL, keyCode, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, keyCode, false);
    if (down && up) {
        CGEventPost(kCGHIDEventTap, down);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (down) {
        CFRelease(down);
    }
    if (up) {
        CFRelease(up);
    }
}

- (void)openLoginItems:(id)sender {
    (void)sender;
    [SMAppService openSystemSettingsLoginItems];
}

- (void)showSettings:(id)sender {
    (void)sender;
    if (self.dialogOpen) return;
    self.dialogOpen = YES;
    @try {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSAlert *alert = [NSAlert new];
    alert.icon = NSApp.applicationIconImage;
    alert.messageText = [Localization string:@"settings_title"];
    [alert addButtonWithTitle:[Localization string:@"common_ok"]];
    [alert addButtonWithTitle:[Localization string:@"common_cancel"]];

    NSButton *display = [NSButton checkboxWithTitle:[Localization string:@"settings_keep_display"] target:nil action:nil];
    display.state = [defaults boolForKey:@"KeepDisplayAwake"] ? NSControlStateValueOn : NSControlStateValueOff;
    NSButton *notifications = [NSButton checkboxWithTitle:[Localization string:@"settings_notifications"] target:nil action:nil];
    notifications.state = [defaults boolForKey:@"NotifyOnToggle"] ? NSControlStateValueOn : NSControlStateValueOff;
    NSButton *autoUpdates = [NSButton checkboxWithTitle:[Localization string:@"settings_auto_update"] target:nil action:nil];
    autoUpdates.state = [defaults boolForKey:@"AutoUpdateCheck"] ? NSControlStateValueOn : NSControlStateValueOff;
    NSButton *login = [NSButton checkboxWithTitle:[Localization string:@"settings_launch_login"] target:nil action:nil];
    SMAppServiceStatus loginStatus = SMAppService.mainAppService.status;
    BOOL oldLogin = loginStatus == SMAppServiceStatusEnabled || loginStatus == SMAppServiceStatusRequiresApproval;
    login.state = oldLogin ? NSControlStateValueOn : NSControlStateValueOff;
    if (loginStatus == SMAppServiceStatusRequiresApproval)
        login.title = [Localization string:@"settings_login_pending"];
    if (loginStatus == SMAppServiceStatusNotFound) {
        login.title = [Localization string:@"settings_login_unavailable"];
        login.enabled = NO;
    }
    NSButton *loginItems = [NSButton buttonWithTitle:[Localization string:@"settings_open_login_items"]
                                             target:self action:@selector(openLoginItems:)];
    NSButton *saver = [NSButton checkboxWithTitle:[Localization string:@"settings_respect_saver"] target:nil action:nil];
    saver.state = [defaults boolForKey:@"RespectBatterySaver"] ? NSControlStateValueOn : NSControlStateValueOff;
    NSButton *battery = [NSButton checkboxWithTitle:[Localization string:@"settings_display_battery"] target:nil action:nil];
    battery.state = [defaults boolForKey:@"AllowDisplayOnBattery"] ? NSControlStateValueOn : NSControlStateValueOff;
    NSPopUpButton *mode = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [mode addItemsWithTitles:@[[Localization string:@"timer_indefinite"], [Localization string:@"custom_title"], [Localization string:@"until_title"]]];
    [mode selectItemAtIndex:[defaults integerForKey:@"TimerMode"]];
    NSTextField *duration = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%ld", (long)[defaults integerForKey:@"TimerDuration"]]];
    NSDatePicker *until = [[NSDatePicker alloc] initWithFrame:NSMakeRect(0,0,180,28)];
    until.datePickerStyle = NSDatePickerStyleTextFieldAndStepper;
    until.datePickerElements = NSHourMinuteDatePickerElementFlag;
    NSDateComponents *selectedTime = [NSDateComponents new];
    selectedTime.year=2001; selectedTime.month=1; selectedTime.day=15;
    selectedTime.hour=[defaults integerForKey:@"TimerHour"]; selectedTime.minute=[defaults integerForKey:@"TimerMinute"];
    NSDate *pickerDate = [NSCalendar.currentCalendar dateFromComponents:selectedTime];
    until.dateValue = pickerDate ? pickerDate : NSDate.date;

    NSPopUpButton *keyPress = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [keyPress addItemsWithTitles:@[[Localization string:@"common_off"], @"F15", @"F16", @"F17"]];
    [keyPress selectItemAtIndex:[defaults integerForKey:@"KeyPress"]];

    NSTextField *interval = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%ld", (long)[defaults integerForKey:@"KeyPressInterval"]]];

    NSPopUpButton *language = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    NSArray<NSString *> *languageCodes = @[@"system", @"en", @"ru", @"fr", @"de", @"it", @"es"];
    [language addItemsWithTitles:@[[Localization string:@"language_system"], @"English", @"Русский", @"Français", @"Deutsch", @"Italiano", @"Español"]];
    NSInteger languageIndex = [languageCodes indexOfObject:[Localization languageCode]];
    [language selectItemAtIndex:languageIndex == NSNotFound ? 0 : languageIndex];

    NSPopUpButton *hotkey = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [hotkey addItemsWithTitles:@[[Localization string:@"common_off"], @"⌃⌥E", @"⌃⌥⌘E"]];
    [hotkey selectItemAtIndex:[defaults integerForKey:@"HotkeyPreset"]];

    NSGridView *grid = [NSGridView gridViewWithViews:@[
        @[[NSTextField labelWithString:@""], display],
        @[[NSTextField labelWithString:@""], notifications],
        @[[NSTextField labelWithString:@""], autoUpdates],
        @[[NSTextField labelWithString:@""], login],
        @[[NSTextField labelWithString:@""], loginItems],
        @[[NSTextField labelWithString:@""], saver],
        @[[NSTextField labelWithString:@""], battery],
        @[[NSTextField labelWithString:[Localization string:@"menu_timer"]], mode],
        @[[NSTextField labelWithString:[Localization string:@"custom_prompt"]], duration],
        @[[NSTextField labelWithString:[Localization string:@"until_title"]], until],
        @[[NSTextField labelWithString:[Localization string:@"settings_key_press"]], keyPress],
        @[[NSTextField labelWithString:[Localization string:@"settings_interval"]], interval],
        @[[NSTextField labelWithString:[Localization string:@"settings_hotkey"]], hotkey],
        @[[NSTextField labelWithString:[Localization string:@"settings_language"]], language]
    ]];
    grid.rowSpacing = 8;
    grid.columnSpacing = 12;
    grid.frame = NSMakeRect(0, 0, 440, 408);
    alert.accessoryView = grid;
    [NSApp activateIgnoringOtherApps:YES];

    if ([alert runModal] != NSAlertFirstButtonReturn) {
        return;
    }

    NSInteger intervalValue = 0;
    if (!EveronParseInteger(interval.stringValue, 1, 86400, &intervalValue)) {
        [self showError:[Localization string:@"invalid_interval"]];
        return;
    }

    NSInteger durationValue = [defaults integerForKey:@"TimerDuration"];
    if (mode.indexOfSelectedItem == EveronDuration && !EveronParseInteger(duration.stringValue,5,1440,&durationValue)) {
        [self showError:[Localization string:@"invalid_duration"]];
        return;
    }
    if (keyPress.indexOfSelectedItem != 0 && !CGPreflightPostEventAccess() && !CGRequestPostEventAccess()) {
        [self showError:[Localization string:@"input_permission"]];
        return;
    }
    BOOL newLogin = login.state == NSControlStateValueOn;
    NSInteger oldHotkey = [defaults integerForKey:@"HotkeyPreset"];
    NSInteger hotkeyPreset = hotkey.indexOfSelectedItem;
    if (![self.hotkeyManager registerPreset:hotkeyPreset]) {
        [self showError:[Localization string:@"hotkey_error"]];
        return;
    }
    if (newLogin != oldLogin && ![self setLaunchAtLogin:newLogin]) {
        if (![self.hotkeyManager registerPreset:oldHotkey]) {
            [self.hotkeyManager registerPreset:0];
            [defaults setInteger:0 forKey:@"HotkeyPreset"];
        }
        return;
    }
    NSDateComponents *time = [NSCalendar.currentCalendar components:(NSCalendarUnitHour | NSCalendarUnitMinute) fromDate:until.dateValue];
    BOOL timerChanged = mode.indexOfSelectedItem != [defaults integerForKey:@"TimerMode"] ||
        (mode.indexOfSelectedItem == EveronDuration && durationValue != [defaults integerForKey:@"TimerDuration"]) ||
        (mode.indexOfSelectedItem == EveronUntil && (time.hour != [defaults integerForKey:@"TimerHour"] || time.minute != [defaults integerForKey:@"TimerMinute"]));
    [defaults setInteger:mode.indexOfSelectedItem forKey:@"TimerMode"];
    [defaults setInteger:durationValue forKey:@"TimerDuration"];
    [defaults setInteger:time.hour forKey:@"TimerHour"];
    [defaults setInteger:time.minute forKey:@"TimerMinute"];
    [defaults setBool:saver.state == NSControlStateValueOn forKey:@"RespectBatterySaver"];
    [defaults setBool:battery.state == NSControlStateValueOn forKey:@"AllowDisplayOnBattery"];
    if (timerChanged) { [self startConfiguredTimer]; [self persistState]; }

    [defaults setBool:display.state == NSControlStateValueOn forKey:@"KeepDisplayAwake"];
    [defaults setBool:notifications.state == NSControlStateValueOn forKey:@"NotifyOnToggle"];
    [defaults setBool:autoUpdates.state == NSControlStateValueOn forKey:@"AutoUpdateCheck"];
    [self armUpdateCheck];
    [defaults setBool:newLogin forKey:@"LaunchAtLogin"];
    [defaults setInteger:keyPress.indexOfSelectedItem forKey:@"KeyPress"];
    [defaults setInteger:intervalValue forKey:@"KeyPressInterval"];
    [defaults setInteger:hotkeyPreset forKey:@"HotkeyPreset"];
    [Localization setLanguageCode:languageCodes[language.indexOfSelectedItem]];

    if (notifications.state == NSControlStateValueOn) {
        [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                                                                           completionHandler:^(BOOL granted, NSError *error) {
            (void)granted;
            (void)error;
        }];
    }

    [self.keyPressTimer invalidate];
    self.keyPressTimer = nil;
    [self refreshRuntime];
    [self rebuildMenu];
    } @finally { self.dialogOpen = NO; [self flushPendingUpdate]; }
}

- (BOOL)setLaunchAtLogin:(BOOL)enabled {
    NSError *error = nil;
    SMAppService *service = SMAppService.mainAppService;
    BOOL success = enabled ? [service registerAndReturnError:&error] : [service unregisterAndReturnError:&error];
    if (!success) {
        NSString *message = error.localizedDescription;
        [self showError:message ? message : [Localization string:@"launch_error"]];
    }
    if (success && enabled && service.status == SMAppServiceStatusRequiresApproval) {
        NSAlert *approval = [NSAlert new];
        approval.messageText = [Localization string:@"settings_login_pending"];
        [approval addButtonWithTitle:[Localization string:@"settings_open_login_items"]];
        [approval addButtonWithTitle:[Localization string:@"common_cancel"]];
        if ([approval runModal] == NSAlertFirstButtonReturn) [SMAppService openSystemSettingsLoginItems];
    }
    return success;
}

- (void)showAbout:(id)sender {
    (void)sender;
    if (self.dialogOpen) return;
    self.dialogOpen = YES;
    @try {
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (!version) {
        version = @"";
    }
    NSAlert *alert = [NSAlert new];
    alert.icon = NSApp.applicationIconImage;
    alert.messageText = [NSString stringWithFormat:@"Everon %@", version];
    alert.informativeText = [NSString stringWithFormat:@"%@\n\nStanley Lloyd\nPolyForm Noncommercial 1.0.0",
                             [Localization string:@"about_tagline"]];
    [alert addButtonWithTitle:[Localization string:@"common_ok"]];
    [alert addButtonWithTitle:[Localization string:@"about_website"]];
    [alert addButtonWithTitle:[Localization string:@"about_privacy"]];
    [NSApp activateIgnoringOtherApps:YES];

    NSModalResponse response = [alert runModal];
    if (response == NSAlertSecondButtonReturn) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:EveronWebsiteURL]];
    } else if (response == NSAlertThirdButtonReturn) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:EveronPrivacyURL]];
    }
    } @finally { self.dialogOpen = NO; [self flushPendingUpdate]; }
}

- (void)notify:(NSString *)message {
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"NotifyOnToggle"]) {
        return;
    }
    UNMutableNotificationContent *content = [UNMutableNotificationContent new];
    content.title = @"Everon";
    content.body = message;
    UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString
                                                                          content:content
                                                                          trigger:nil];
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:nil];
}

- (void)showError:(NSString *)message {
    NSAlert *alert = [NSAlert new];
    alert.icon = NSApp.applicationIconImage;
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = @"Everon";
    alert.informativeText = message;
    [alert addButtonWithTitle:[Localization string:@"common_ok"]];
    [NSApp activateIgnoringOtherApps:YES];
    [alert runModal];
}

@end
