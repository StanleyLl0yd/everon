#import "HotkeyManager.h"
#import <Carbon/Carbon.h>

@interface HotkeyManager ()
- (BOOL)invoke:(EventHotKeyID)hotkeyID;
@end

static OSStatus EveronHotKeyHandler(EventHandlerCallRef nextHandler, EventRef event, void *userData) {
    (void)nextHandler;
    EventHotKeyID identifier = {0, 0};
    OSStatus status = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID,
        NULL, sizeof(identifier), NULL, &identifier);
    if (status != noErr) return eventNotHandledErr;
    HotkeyManager *manager = (__bridge HotkeyManager *)userData;
    return [manager invoke:identifier] ? noErr : eventNotHandledErr;
}

@implementation HotkeyManager {
    EventHotKeyRef _hotKey;
    EventHandlerRef _eventHandler;
    NSInteger _preset;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        EventTypeSpec type = {kEventClassKeyboard, kEventHotKeyPressed};
        InstallApplicationEventHandler(&EveronHotKeyHandler, 1, &type,
            (__bridge void *)self, &_eventHandler);
    }
    return self;
}
- (BOOL)registerPreset:(NSInteger)preset {
    if (preset < 0 || preset > 2) return NO;
    if (preset == _preset) return YES;
    EventHotKeyRef replacement = NULL;
    if (preset != 0) {
        if (!_eventHandler) return NO;
        UInt32 modifiers = controlKey | optionKey;
        if (preset == 2) modifiers |= cmdKey;
        EventHotKeyID identifier = {0x4556524E, (UInt32)preset};
        if (RegisterEventHotKey(kVK_ANSI_E, modifiers, identifier,
                GetApplicationEventTarget(), 0, &replacement) != noErr) return NO;
    }
    if (_hotKey && UnregisterEventHotKey(_hotKey) != noErr) {
        if (replacement) UnregisterEventHotKey(replacement);
        return NO;
    }
    _hotKey = replacement;
    _preset = preset;
    return YES;
}
- (BOOL)invoke:(EventHotKeyID)identifier {
    if (identifier.signature != 0x4556524E || !_hotKey || identifier.id != (UInt32)_preset) return NO;
    if (self.handler) self.handler();
    return YES;
}
- (void)dealloc {
    if (_hotKey) UnregisterEventHotKey(_hotKey);
    if (_eventHandler) RemoveEventHandler(_eventHandler);
}
@end
