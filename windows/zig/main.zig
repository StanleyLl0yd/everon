const std = @import("std");
const a = @import("win32.zig");
const l = @import("localization.zig");
const cfg = @import("settings.zig");
const tm = @import("timer.zig");
const p = @import("power.zig");
const tr = @import("tray.zig");
const dialogs = @import("dialogs.zig");
const H = a.Handle;
const w = a.w;
const class = w("EveronMainWindow");
const WndClass = extern struct {
    style: u32 = 0,
    proc: a.Proc,
    cls_extra: i32 = 0,
    wnd_extra: i32 = 0,
    instance: H,
    icon: H = null,
    cursor: H = null,
    background: H = null,
    menu: ?a.Wide = null,
    name: a.Wide,
};
const Msg = extern struct { hwnd: H, message: u32, wp: usize, lp: isize, time: u32, point: a.Point, private: u32 };
const Controls = extern struct { size: u32 = 8, flags: u32 = 0xc100 };
extern "kernel32" fn GetModuleHandleW(?a.Wide) callconv(.c) H;
extern "kernel32" fn CreateMutexW(?*anyopaque, i32, a.Wide) callconv(.c) H;
extern "kernel32" fn GetLastError() callconv(.c) u32;
extern "kernel32" fn CloseHandle(H) callconv(.c) i32;
extern "kernel32" fn Sleep(u32) callconv(.c) void;
extern "shell32" fn SetCurrentProcessExplicitAppUserModelID(a.Wide) callconv(.c) i32;
extern "comctl32" fn InitCommonControlsEx(*const Controls) callconv(.c) i32;
extern "user32" fn RegisterClassW(*const WndClass) callconv(.c) u16;
extern "user32" fn RegisterWindowMessageW(a.Wide) callconv(.c) u32;
extern "user32" fn CreateWindowExW(u32, a.Wide, a.Wide, u32, i32, i32, i32, i32, H, H, H, ?*anyopaque) callconv(.c) H;
extern "user32" fn DestroyWindow(H) callconv(.c) i32;
extern "user32" fn FindWindowW(a.Wide, ?a.Wide) callconv(.c) H;
extern "user32" fn PostMessageW(H, u32, usize, isize) callconv(.c) i32;
extern "user32" fn PostQuitMessage(i32) callconv(.c) void;
extern "user32" fn DefWindowProcW(H, u32, usize, isize) callconv(.c) isize;
extern "user32" fn GetMessageW(*Msg, H, u32, u32) callconv(.c) i32;
extern "user32" fn TranslateMessage(*const Msg) callconv(.c) i32;
extern "user32" fn DispatchMessageW(*const Msg) callconv(.c) isize;
extern "user32" fn SetTimer(H, usize, u32, ?*anyopaque) callconv(.c) usize;
extern "user32" fn KillTimer(H, usize) callconv(.c) i32;
extern "user32" fn RegisterHotKey(H, i32, u32, u32) callconv(.c) i32;
extern "user32" fn UnregisterHotKey(H, i32) callconv(.c) i32;
extern "user32" fn RegisterPowerSettingNotification(H, *const a.Guid, u32) callconv(.c) H;
extern "user32" fn UnregisterPowerSettingNotification(H) callconv(.c) i32;
extern "user32" fn LoadIconW(H, a.ResourceName) callconv(.c) H;
const source_guid: a.Guid = .{ .a = 0x5d3e9a59, .b = 0xe9d5, .c = 0x4b00, .d = .{ 0xa6, 0xbd, 0xff, 0x34, 0xff, 0x51, 0x65, 0x48 } };
const saver_guid: a.Guid = .{ .a = 0xe00958c0, .b = 0xc213, .c = 0x4ace, .d = .{ 0xac, 0x77, 0xfe, 0xcc, 0xed, 0x2e, 0xee, 0xa5 } };
const key_timer = 1;
const deadline_timer = 2;
const refresh_timer = 3;
const retry_timer = 4;
const show_message = a.WM_APP + 2;
const pbt_apmresume_suspend = 7;
const pbt_apmpower_status_change = 0xa;
const pbt_apmresume_automatic = 0x12;
const pbt_power_setting_change = 0x8013;
const nin_select = 0x400;
const nin_keyselect = 0x401;

fn powerEventResetsKey(event: usize) ?bool {
    return switch (event) {
        pbt_apmresume_suspend, pbt_apmresume_automatic => true,
        pbt_apmpower_status_change, pbt_power_setting_change => false,
        else => null,
    };
}

fn keyWait(due: u64, now: u64) u32 {
    return @intCast(@min(due -| now, std.math.maxInt(u32)));
}

const key_errors = blk: {
    @setEvalBranchQuota(100000);
    break :blk [_][:0]const u16{
        w("Periodic key input failed. Everon will keep preventing sleep without synthetic key presses."),
        w("Не удалось отправить периодическое нажатие клавиши. Everon продолжит предотвращать сон без эмуляции клавиш."),
        w("L'envoi périodique de la touche a échoué. Everon continuera d'empêcher la veille sans frappe synthétique."),
        w("Das periodische Tastensignal ist fehlgeschlagen. Everon verhindert den Ruhezustand weiterhin ohne simulierte Tastendrücke."),
        w("L'invio periodico del tasto non è riuscito. Everon continuerà a impedire la sospensione senza pressioni simulate."),
        w("Falló el envío periódico de la tecla. Everon seguirá evitando la suspensión sin pulsaciones simuladas."),
    };
};
const App = struct {
    instance: H = null,
    hwnd: H = null,
    taskbar: u32 = 0,
    settings: cfg.Settings = .{},
    power: p.Power = .{},
    tray: tr.Tray = .{},
    paused: bool = false,
    key_failed: bool = false,
    power_failed: bool = false,
    hotkey_registered: bool = false,
    ac: H = null,
    saver: H = null,
    modal: bool = false,
    menu_open: bool = false,
    exit_pending: bool = false,
    closing: bool = false,
    ready: bool = false,
    key_due: u64 = 0,
    fn warn(self: *App, id: l.StringID) void {
        if (self.tray.added) self.tray.notify(self.settings.language, l.get(self.settings.language, id), true) else _ = a.MessageBoxW(self.hwnd, l.get(self.settings.language, id).ptr, l.get(self.settings.language, .ErrorTitle).ptr, a.MB_ICONWARNING);
    }
    fn notify(self: *App, id: l.StringID) void {
        self.tray.notify(self.settings.language, l.get(self.settings.language, id), false);
    }
    fn save(self: *App) void {
        if (!self.settings.save(cfg.path)) self.warn(.ErrorSaveSettings);
    }
    fn cancel(self: *App, id: usize) void {
        _ = KillTimer(self.hwnd, id);
    }
    fn set(self: *App, id: usize, ms: u32) bool {
        return SetTimer(self.hwnd, id, ms, null) != 0;
    }
    fn keyFailure(self: *App) void {
        if (!self.key_failed) self.tray.notify(self.settings.language, key_errors[@backingInt(self.settings.language)], true);
        self.key_failed = true;
    }
    fn powerUpdate(self: *App) void {
        const s = self.settings;
        const decision = p.evaluate(s.enabled, s.keep_display, s.respect_battery_saver, s.allow_display_on_battery, p.query());
        self.paused = decision.paused;
        if (self.power.apply(decision)) {
            self.power_failed = false;
            self.cancel(retry_timer);
        } else {
            const first_failure = !self.power_failed;
            self.power_failed = true;
            _ = self.set(retry_timer, 30000);
            if (first_failure) self.warn(.ErrorPowerState);
        }
    }
    fn refresh(self: *App) void {
        self.tray.refresh(self.settings, self.paused, self.power.display);
    }
    fn registerHotkey(self: *App) void {
        if (self.hotkey_registered) _ = UnregisterHotKey(self.hwnd, 1);
        self.hotkey_registered = false;
        const key = self.settings.hotkey;
        if (!key.enabled) return;
        if (key.valid()) self.hotkey_registered = RegisterHotKey(self.hwnd, 1, key.modifiers | a.MOD_NOREPEAT, key.vk) != 0;
        if (!self.hotkey_registered) self.warn(.NotifyHotkeyFailed);
    }
    fn disable(self: *App, expired: bool) void {
        self.settings.enabled = false;
        self.settings.timer.clearDeadline();
        self.settings.dirty = true;
        self.armKey();
        self.cancel(deadline_timer);
        self.cancel(refresh_timer);
        // Release sleep prevention before registry I/O or a modal warning.
        self.powerUpdate();
        self.save();
        if (expired) self.notify(.NotifyTimerExpired);
    }
    fn expire(self: *App) bool {
        if (!self.settings.enabled or self.settings.timer.mode == .indefinite) return false;
        if (!tm.validDeadline(self.settings.timer.end_utc)) {
            self.disable(false);
            self.warn(.ErrorTimerState);
            return true;
        }
        if (!self.settings.timer.expired()) return false;
        self.disable(true);
        return true;
    }
    fn armKey(self: *App) void {
        self.cancel(key_timer);
        self.key_due = 0;
        if (self.settings.enabled and !self.paused and self.settings.virtual_key != 0) {
            const ms = self.settings.period_sec * 1000;
            const due = tm.tickNow() + ms;
            if (self.set(key_timer, ms)) self.key_due = due else self.keyFailure();
        }
    }
    fn apply(self: *App, reset_key: bool) void {
        self.cancel(deadline_timer);
        self.cancel(refresh_timer);
        _ = self.expire();
        if (self.settings.enabled and self.settings.timer.mode != .indefinite) {
            const remaining = self.settings.timer.remainingMs();
            const interval = @max(1, @min(remaining, 600000));
            if (!self.set(deadline_timer, interval)) {
                self.disable(false);
                self.warn(.ErrorTimerState);
            }
        }
        const was_paused = self.paused;
        self.powerUpdate();
        if (reset_key or was_paused != self.paused or !self.settings.enabled) self.armKey();
        if (self.settings.enabled and (self.settings.timer.mode != .indefinite or self.ac == null or self.saver == null or self.power_failed))
            _ = self.set(refresh_timer, 30000);
        self.refresh();
    }
    fn toggle(self: *App) void {
        const was_enabled = self.settings.enabled;
        self.settings.enabled = !was_enabled;
        if (was_enabled) self.settings.timer.clearDeadline() else self.settings.timer.start();
        self.settings.dirty = true;
        self.key_failed = false;
        self.apply(true);
        self.save();
        if (self.settings.notify_toggle) self.notify(if (self.settings.enabled) .NotifyEnabled else .NotifyDisabled);
    }
    fn finishDialog(self: *App) bool {
        self.modal = false;
        if (self.exit_pending and !self.closing) _ = DestroyWindow(self.hwnd);
        return self.exit_pending or self.closing;
    }
    fn quick(self: *App, minutes: ?u32, until: bool) void {
        if (self.modal) return;
        var staged = self.settings;
        if (minutes) |n| {
            staged.timer.mode = .duration;
            staged.timer.duration_minutes = n;
        } else {
            self.modal = true;
            const accepted = dialogs.quick(self.instance, self.hwnd, &staged, until);
            if (self.finishDialog() or !accepted) return;
        }
        const was = self.settings.enabled;
        self.settings.timer = staged.timer;
        self.settings.timer.start();
        self.settings.enabled = true;
        self.settings.dirty = true;
        self.apply(true);
        self.save();
        if (!was and self.settings.enabled and self.settings.notify_toggle) self.notify(.NotifyEnabled);
    }
    fn showSettings(self: *App) void {
        if (self.closing or self.menu_open) return;
        if (self.modal) {
            dialogs.activate();
            return;
        }
        self.settings.auto_start = cfg.autoStartEnabled();
        const original = self.settings;
        var staged = original;
        self.modal = true;
        const accepted = dialogs.showSettings(self.instance, self.hwnd, &staged);
        if (self.finishDialog() or !accepted) return;
        // A nested modal message loop can expire or toggle the live timer.
        const changed_timer = original.timer.mode != staged.timer.mode or original.timer.duration_minutes != staged.timer.duration_minutes or original.timer.until_time.hour != staged.timer.until_time.hour or original.timer.until_time.minute != staged.timer.until_time.minute;
        staged.enabled = self.settings.enabled;
        if (!changed_timer) staged.timer = self.settings.timer else if (staged.enabled) staged.timer.start() else staged.timer.clearDeadline();
        const previous = self.settings;
        const autostart_changed = staged.auto_start != previous.auto_start;
        if (autostart_changed and !cfg.setAutoStart(staged.auto_start)) {
            self.warn(.ErrorAutoStart);
            return;
        }
        staged.markChanges(previous);
        if (!staged.save(cfg.path)) {
            if (autostart_changed) _ = cfg.setAutoStart(previous.auto_start);
            var rollback = previous;
            rollback.dirty = true;
            _ = rollback.save(cfg.path);
            self.warn(.ErrorSaveSettings);
            return;
        }
        self.settings = staged;
        self.key_failed = false;
        self.registerHotkey();
        self.apply(true);
    }
    fn command(self: *App, id: u32) void {
        switch (id) {
            a.IDM_TOGGLE => self.toggle(),
            a.IDM_SETTINGS => self.showSettings(),
            a.IDM_ABOUT => {
                if (self.modal) return;
                self.modal = true;
                dialogs.about(self.instance, self.hwnd, self.settings.language);
                _ = self.finishDialog();
            },
            a.IDM_EXIT => {
                if (self.modal) {
                    if (dialogs.cancelActive()) self.exit_pending = true else dialogs.activate();
                } else _ = DestroyWindow(self.hwnd);
            },
            a.IDM_TIMER_15 => self.quick(15, false),
            a.IDM_TIMER_30 => self.quick(30, false),
            a.IDM_TIMER_60 => self.quick(60, false),
            a.IDM_TIMER_120 => self.quick(120, false),
            a.IDM_TIMER_UNTIL => self.quick(null, true),
            a.IDM_TIMER_CUSTOM => self.quick(null, false),
            else => {},
        }
    }
    fn timer(self: *App, id: usize) void {
        if (self.expire()) {
            self.apply(true);
            return;
        }
        switch (id) {
            key_timer => {
                if (!self.settings.enabled or self.paused or self.key_due == 0) return;
                const wait = keyWait(self.key_due, tm.tickNow());
                if (wait != 0) {
                    // A queued WM_TIMER may belong to a previous arm.
                    if (!self.set(key_timer, wait)) {
                        self.cancel(key_timer);
                        self.key_due = 0;
                        self.keyFailure();
                    }
                    return;
                }
                if (!p.sendKey(self.settings.virtual_key)) self.keyFailure() else self.key_failed = false;
                // Re-arm from delivery, not the old periodic timer cadence.
                self.armKey();
            },
            deadline_timer => self.apply(false),
            refresh_timer => self.apply(false),
            retry_timer => self.apply(false),
            else => {},
        }
    }
    fn cleanup(self: *App) void {
        self.closing = true;
        self.ready = false;
        for ([_]usize{ key_timer, deadline_timer, refresh_timer, retry_timer }) |id| self.cancel(id);
        if (self.hotkey_registered) _ = UnregisterHotKey(self.hwnd, 1);
        if (self.ac != null) _ = UnregisterPowerSettingNotification(self.ac);
        if (self.saver != null) _ = UnregisterPowerSettingNotification(self.saver);
        _ = self.power.apply(.{});
        self.tray.remove();
    }
};
var app: App = .{};
fn proc(hwnd: H, msg: u32, wp: usize, lp: isize) callconv(.c) isize {
    if (msg == a.WM_DESTROY) {
        app.cleanup();
        PostQuitMessage(0);
        return 0;
    }
    if (!app.ready) return DefWindowProcW(hwnd, msg, wp, lp);
    if (app.taskbar != 0 and msg == app.taskbar) {
        if (!app.tray.add(hwnd, app.instance, app.settings.enabled)) app.warn(.ErrorTrayIcon);
        app.refresh();
        return 0;
    }
    switch (msg) {
        tr.message => {
            if (app.expire()) app.apply(true) else app.refresh();
            const event = a.low(@bitCast(lp));
            if (event == a.WM_CONTEXTMENU) {
                if (!app.menu_open) {
                    const owner = if (app.modal) dialogs.menuOwner() else null;
                    if (app.modal and owner == null) {
                        dialogs.activate();
                        return 0;
                    }
                    app.menu_open = true;
                    const selected = app.tray.menu(app.settings, app.paused, app.power.display, owner);
                    app.menu_open = false;
                    if (!app.closing) app.command(selected);
                }
            } else if (event == nin_select or event == nin_keyselect) app.showSettings();
            return 0;
        },
        show_message => {
            app.showSettings();
            return 0;
        },
        a.WM_CLOSE => {
            if (!app.menu_open) app.command(a.IDM_EXIT);
            return 0;
        },
        a.WM_HOTKEY => {
            if (wp == 1 and app.hotkey_registered) app.toggle();
            return 0;
        },
        a.WM_TIMER => {
            app.timer(wp);
            return 0;
        },
        a.WM_POWERBROADCAST => {
            if (powerEventResetsKey(wp)) |reset_key| app.apply(reset_key);
            return 1;
        },
        a.WM_TIMECHANGE => {
            app.apply(false);
            return 0;
        },
        a.WM_QUERYENDSESSION => return 1,
        a.WM_ENDSESSION => {
            if (wp != 0) app.cleanup();
            return 0;
        },
        else => return DefWindowProcW(hwnd, msg, wp, lp),
    }
}
pub fn main() u8 {
    _ = SetCurrentProcessExplicitAppUserModelID(w("Everon"));
    const mutex = CreateMutexW(null, 1, w("Local\\Everon_SingleInstance_Mutex")) orelse return 1;
    const already = GetLastError() == 183;
    defer _ = CloseHandle(mutex);
    app.settings = cfg.Settings.load(cfg.path);
    if (already) {
        for (0..50) |_| {
            if (FindWindowW(class, null)) |window| {
                if (PostMessageW(window, show_message, 0, 0) != 0) return 0;
            }
            Sleep(100);
        }
        app.warn(.ErrorAlreadyRunning);
        return 0;
    }
    app.settings.auto_start = cfg.autoStartEnabled();
    app.instance = GetModuleHandleW(null);
    if (InitCommonControlsEx(&.{}) == 0) return 1;
    app.taskbar = RegisterWindowMessageW(w("TaskbarCreated"));
    const app_icon = LoadIconW(app.instance, a.resource(a.IDI_EVERON)) orelse {
        app.warn(.ErrorTrayIcon);
        return 1;
    };
    const wc: WndClass = .{ .proc = proc, .instance = app.instance, .icon = app_icon, .name = class };
    if (RegisterClassW(&wc) == 0) return 1;
    app.hwnd = CreateWindowExW(0, class, w("Everon"), 0xcf0000, 0, 0, 0, 0, null, null, app.instance, null);
    if (app.hwnd == null) return 1;
    defer {
        if (!app.closing) _ = DestroyWindow(app.hwnd);
    }
    // Explorer may not be ready when Windows starts the application.
    for (0..20) |attempt| {
        if (app.tray.add(app.hwnd, app.instance, app.settings.enabled)) break;
        if (attempt < 19) Sleep(500);
    }
    if (!app.tray.added) {
        app.warn(.ErrorTrayIcon);
        return 1;
    }
    if (app.settings.enabled) app.settings.timer.restoreDeadline();
    app.ac = RegisterPowerSettingNotification(app.hwnd, &source_guid, 0);
    app.saver = RegisterPowerSettingNotification(app.hwnd, &saver_guid, 0);
    app.ready = true;
    app.registerHotkey();
    app.apply(true);
    var message: Msg = undefined;
    while (true) {
        const result = GetMessageW(&message, null, 0, 0);
        if (result == 0) return 0;
        if (result == -1) return 1;
        _ = TranslateMessage(&message);
        _ = DispatchMessageW(&message);
    }
}

test "key timer rejects stale delivery and handles delayed delivery" {
    try std.testing.expectEqual(@as(u32, 500), keyWait(1500, 1000));
    try std.testing.expectEqual(@as(u32, 0), keyWait(1500, 1500));
    try std.testing.expectEqual(@as(u32, 0), keyWait(1500, 1800));
    const new_due: u64 = 1800 + 1000;
    try std.testing.expectEqual(@as(u32, 800), keyWait(new_due, 2000));
    try std.testing.expectEqual(@as(u32, 0), keyWait(new_due, 2800));
}

test "power status notifications preserve key cadence unless resuming" {
    try std.testing.expectEqual(@as(?bool, false), powerEventResetsKey(pbt_apmpower_status_change));
    try std.testing.expectEqual(@as(?bool, false), powerEventResetsKey(pbt_power_setting_change));
    try std.testing.expectEqual(@as(?bool, true), powerEventResetsKey(pbt_apmresume_suspend));
    try std.testing.expectEqual(@as(?bool, true), powerEventResetsKey(pbt_apmresume_automatic));
    try std.testing.expectEqual(@as(?bool, null), powerEventResetsKey(0));
}
