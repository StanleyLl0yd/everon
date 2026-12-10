const std = @import("std");
const a = @import("win32.zig");
const l = @import("localization.zig");
const tm = @import("timer.zig");
const cfg = @import("settings.zig");
const w = a.w;
const H = a.Handle;
const Lang = l.Language;
const S = l.StringID;
const Key = struct { label: [:0]const u16, mods: u32, vk: u32 };
const keys = [_]Key{
    .{ .label = w(""), .mods = 0, .vk = 0 },
    .{ .label = w("Ctrl+Shift+E"), .mods = 6, .vk = 'E' },
    .{ .label = w("Ctrl+Alt+E"), .mods = 3, .vk = 'E' },
    .{ .label = w("Alt+F12"), .mods = 1, .vk = 0x7b },
    .{ .label = w("Ctrl+Shift+F12"), .mods = 6, .vk = 0x7b },
};
const State = struct {
    settings: cfg.Settings,
    parent: H,
    hwnd: H = null,
    kind: enum { settings, duration, until, about },
};
fn tx(hwnd: H, id: i32, lang: Lang, sid: S) void {
    _ = a.SetDlgItemTextW(hwnd, id, l.get(lang, sid).ptr);
}
fn title(hwnd: H, lang: Lang, sid: S) void {
    _ = a.SetWindowTextW(hwnd, l.get(lang, sid).ptr);
}
fn check(hwnd: H, id: i32, yes: bool) void {
    _ = a.CheckDlgButton(hwnd, id, @intFromBool(yes));
}
fn checked(hwnd: H, id: i32) bool {
    return a.IsDlgButtonChecked(hwnd, id) == 1;
}
fn enabled(hwnd: H, id: i32, yes: bool) void {
    _ = a.EnableWindow(a.GetDlgItem(hwnd, id), @intFromBool(yes));
}
fn combo(hwnd: H, id: i32, msg: u32, wp: usize, lp: isize) isize {
    return a.SendMessageW(a.GetDlgItem(hwnd, id), msg, wp, lp);
}
fn add(hwnd: H, id: i32, str: [:0]const u16) void {
    _ = combo(hwnd, id, 0x143, 0, a.param(str.ptr));
}
fn select(hwnd: H, id: i32, index: usize) void {
    _ = combo(hwnd, id, 0x14e, index, 0);
}
fn selection(hwnd: H, id: i32) usize {
    const n = combo(hwnd, id, 0x147, 0, 0);
    return if (n < 0) 0 else @intCast(n);
}
fn setTime(hwnd: H, id: i32, time: *const tm.SystemTime) void {
    _ = combo(hwnd, id, 0x1032, 0, a.param(w("HH:mm").ptr)); // DTM_SETFORMATW
    _ = combo(hwnd, id, 0x1002, 0, a.param(time));
}
fn getTime(hwnd: H, id: i32) ?tm.SystemTime {
    var time: tm.SystemTime = undefined;
    if (combo(hwnd, id, 0x1001, 0, a.param(&time)) != 0) return null;
    const now = tm.localNow();
    time.year = now.year;
    time.month = now.month;
    time.day = now.day;
    time.day_of_week = now.day_of_week;
    time.second = 0;
    time.milliseconds = 0;
    return time;
}
fn hint(hwnd: H, state: *State) void {
    const id: i32 = if (state.kind == .settings) 1020 else 1033;
    const label: i32 = if (state.kind == .settings) 1027 else 1034;
    const time = getTime(hwnd, id);
    const tomorrow = if (time) |t| tm.untilTomorrow(tm.localNow(), t) else false;
    _ = a.SetDlgItemTextW(hwnd, label, if (tomorrow) l.get(state.settings.language, .SettingsTimerTomorrow).ptr else w(""));
}
fn controls(hwnd: H, state: *State) void {
    const key_on = selection(hwnd, 1002) != 0;
    for ([_]i32{ 1001, 1010, 1011 }) |id| enabled(hwnd, id, key_on);
    enabled(hwnd, 1029, checked(hwnd, 1003));
    const duration = checked(hwnd, 1016);
    enabled(hwnd, 1017, duration);
    enabled(hwnd, 1018, duration);
    const until = checked(hwnd, 1019);
    enabled(hwnd, 1020, until);
    enabled(hwnd, 1027, until);
    hint(hwnd, state);
}
fn localizeSettings(hwnd: H, state: *State, key_index: usize, hotkey_index: usize) void {
    const lang = state.settings.language;
    title(hwnd, lang, .SettingsTitle);
    const labels = [_]struct { i32, S }{
        .{ 1000, .SettingsLanguage },       .{ 1008, .SettingsGeneral },             .{ 1009, .SettingsHotkeys },
        .{ 1010, .SettingsPeriod },         .{ 1011, .SettingsPeriodSeconds },       .{ 1012, .SettingsKeyPress },
        .{ 1003, .SettingsKeepDisplay },    .{ 1028, .SettingsRespectBatterySaver }, .{ 1029, .SettingsAllowDisplayOnBattery },
        .{ 1021, .SettingsNotifyOnToggle }, .{ 1004, .SettingsAutoStart },           .{ 1013, .SettingsHotkeyLabel },
        .{ 1014, .SettingsTimer },          .{ 1015, .SettingsTimerIndefinite },     .{ 1016, .SettingsTimerDuration },
        .{ 1018, .SettingsTimerMinutes },   .{ 1019, .SettingsTimerUntilTime },      .{ 1, .ButtonOK },
        .{ 2, .ButtonCancel },
    };
    for (labels) |item| tx(hwnd, item[0], lang, item[1]);
    _ = combo(hwnd, 1002, 0x14b, 0, 0);
    add(hwnd, 1002, l.get(lang, .SettingsKeyPressOff));
    for ([_][:0]const u16{ w("F15"), w("F16"), w("F17") }) |v| add(hwnd, 1002, v);
    select(hwnd, 1002, key_index);
    _ = combo(hwnd, 1007, 0x14b, 0, 0);
    for (keys, 0..) |key, i| add(hwnd, 1007, if (i == 0) l.get(lang, .SettingsHotkeyNone) else key.label);
    select(hwnd, 1007, hotkey_index);
    controls(hwnd, state);
}
fn initSettings(hwnd: H, state: *State) void {
    const s = &state.settings;
    for (std.enums.values(Lang)) |lang| add(hwnd, 1005, l.name(lang));
    select(hwnd, 1005, @backingInt(s.language));
    _ = a.SetDlgItemInt(hwnd, 1001, s.period_sec, 0);
    check(hwnd, 1003, s.keep_display);
    check(hwnd, 1028, s.respect_battery_saver);
    check(hwnd, 1029, s.allow_display_on_battery);
    check(hwnd, 1021, s.notify_toggle);
    check(hwnd, 1004, s.auto_start);
    _ = a.SetDlgItemInt(hwnd, 1017, s.timer.duration_minutes, 0);
    const radio: i32 = switch (s.timer.mode) {
        .duration => 1016,
        .until_time => 1019,
        else => 1015,
    };
    _ = a.CheckRadioButton(hwnd, 1015, 1019, radio);
    const time = if (s.timer.until_time.year == 0) tm.localNow() else s.timer.until_time;
    setTime(hwnd, 1020, &time);
    const key_index: usize = if (s.virtual_key >= 0x7e and s.virtual_key <= 0x80) s.virtual_key - 0x7d else 0;
    var hotkey_index: usize = 0;
    if (s.hotkey.enabled) for (keys, 0..) |key, i| {
        if (key.mods == s.hotkey.modifiers and key.vk == s.hotkey.vk) {
            hotkey_index = i;
            break;
        }
    };
    localizeSettings(hwnd, state, key_index, hotkey_index);
}
fn invalid(hwnd: H, state: *State, label: S, caption: S, id: i32) bool {
    _ = a.MessageBoxW(hwnd, l.get(state.settings.language, label).ptr, l.get(state.settings.language, caption).ptr, 0x30);
    _ = a.SetFocus(a.GetDlgItem(hwnd, id));
    return false;
}
fn accept(hwnd: H, state: *State) bool {
    const s = &state.settings;
    if (state.kind == .duration or (state.kind == .settings and checked(hwnd, 1016))) {
        const id: i32 = if (state.kind == .duration) 1031 else 1017;
        var ok: i32 = 0;
        const minutes = a.GetDlgItemInt(hwnd, id, &ok, 0);
        if (ok == 0 or minutes < tm.min_duration or minutes > tm.max_duration)
            return invalid(hwnd, state, .ErrorInvalidTimerDuration, .ErrorInvalidTimerTitle, id);
        if (s.timer.mode != .duration or s.timer.duration_minutes != minutes) s.timer.clearDeadline();
        s.timer.mode = .duration;
        s.timer.duration_minutes = minutes;
    } else if (state.kind == .until or (state.kind == .settings and checked(hwnd, 1019))) {
        const id: i32 = if (state.kind == .until) 1033 else 1020;
        const time = getTime(hwnd, id) orelse return false;
        if (s.timer.mode != .until_time or s.timer.until_time.hour != time.hour or s.timer.until_time.minute != time.minute) s.timer.clearDeadline();
        s.timer.mode = .until_time;
        s.timer.until_time = time;
    } else if (state.kind == .settings) {
        s.timer.mode = .indefinite;
        s.timer.clearDeadline();
    }
    if (state.kind != .settings) return true;
    const key = selection(hwnd, 1002);
    s.virtual_key = if (key >= 1 and key <= 3) @intCast(0x7d + key) else 0;
    var ok: i32 = 0;
    const period = a.GetDlgItemInt(hwnd, 1001, &ok, 0);
    if (ok != 0 and cfg.validPeriod(period)) s.period_sec = period else if (s.virtual_key != 0)
        return invalid(hwnd, state, .ErrorInvalidPeriod, .ErrorInvalidPeriodTitle, 1001);
    s.keep_display = checked(hwnd, 1003);
    s.respect_battery_saver = checked(hwnd, 1028);
    s.allow_display_on_battery = checked(hwnd, 1029);
    s.notify_toggle = checked(hwnd, 1021);
    s.auto_start = checked(hwnd, 1004);
    const index = selection(hwnd, 1007);
    if (index < keys.len) {
        const k = keys[index];
        s.hotkey = .{ .enabled = index != 0, .modifiers = k.mods, .vk = k.vk };
    }
    return true;
}
const website = w("https://stanleyll0yd.github.io/apps/everon/");
const privacy = w("https://stanleyll0yd.github.io/apps/everon/privacy/");
fn link(hwnd: H, id: i32, url: [:0]const u16, label: [:0]const u16, suffix: [:0]const u16) void {
    var t: a.Text = .{};
    t.add(w("<a href=\""));
    t.add(url);
    t.add(w("\">"));
    t.add(label);
    t.add(suffix);
    t.add(w("</a>"));
    _ = a.SetDlgItemTextW(hwnd, id, t.slice().ptr);
}
extern "kernel32" fn GetModuleHandleW(?a.Wide) callconv(.c) H;
extern "user32" fn LoadImageW(H, a.ResourceName, u32, i32, i32, u32) callconv(.c) H;
extern "user32" fn GetSystemMetrics(i32) callconv(.c) i32;
fn init(hwnd: H, state: *State) void {
    const module = GetModuleHandleW(null);
    for ([_]usize{ 0, 1 }) |kind| {
        const small = kind == 0;
        const icon = LoadImageW(module, a.resource(101), 1, GetSystemMetrics(if (small) 49 else 11), GetSystemMetrics(if (small) 50 else 12), 0x8000);
        if (icon != null) _ = a.SendMessageW(hwnd, 0x80, kind, @bitCast(@intFromPtr(icon)));
    }
    const lang = state.settings.language;
    switch (state.kind) {
        .settings => initSettings(hwnd, state),
        .duration => {
            title(hwnd, lang, .QuickDurationTitle);
            tx(hwnd, 1030, lang, .QuickDurationLabel);
            const minutes = if (state.settings.timer.mode == .duration) state.settings.timer.duration_minutes else 60;
            _ = a.SetDlgItemInt(hwnd, 1031, minutes, 0);
        },
        .until => {
            title(hwnd, lang, .QuickUntilTitle);
            tx(hwnd, 1032, lang, .QuickUntilLabel);
            const time = if (state.settings.timer.until_time.year == 0) tm.localNow() else state.settings.timer.until_time;
            setTime(hwnd, 1033, &time);
            hint(hwnd, state);
        },
        .about => {
            title(hwnd, lang, .AboutTitle);
            tx(hwnd, 1022, lang, .AboutVersion);
            tx(hwnd, 1023, lang, .AboutTagline);
            _ = a.SetDlgItemTextW(hwnd, 1024, w("Stanley Lloyd"));
            tx(hwnd, 1025, lang, .AboutLicense);
            link(hwnd, 1026, website, l.get(lang, .AboutWebsite), w(" - stanleyll0yd.github.io"));
            link(hwnd, 1035, privacy, l.get(lang, .AboutPrivacy), w(""));
        },
    }
    tx(hwnd, 1, lang, .ButtonOK);
    tx(hwnd, 2, lang, .ButtonCancel);
    a.center(hwnd, state.parent);
}
// A single modal dialog is owned by the GUI thread.
var active_state: ?*State = null;
extern "user32" fn SetForegroundWindow(H) callconv(.c) i32;
extern "user32" fn GetLastActivePopup(H) callconv(.c) H;
extern "user32" fn IsWindowEnabled(H) callconv(.c) i32;

pub fn menuOwner() H {
    const state = active_state orelse return null;
    if (state.hwnd == null or IsWindowEnabled(state.hwnd) == 0) return null;
    return state.hwnd;
}
pub fn activate() void {
    const state = active_state orelse return;
    if (state.hwnd) |hwnd| {
        _ = SetForegroundWindow(GetLastActivePopup(hwnd) orelse hwnd);
    }
}
pub fn cancelActive() bool {
    const hwnd = menuOwner() orelse return false;
    return a.EndDialog(hwnd, 2) != 0;
}
fn runDialog(instance: H, id: u16, state: *State) isize {
    if (active_state != null) return -1;
    active_state = state;
    defer active_state = null;
    return a.DialogBoxParamW(instance, a.resource(id), state.parent, proc, a.param(state));
}
fn proc(hwnd: H, msg: u32, wp: usize, lp: isize) callconv(.c) isize {
    const state = active_state orelse return 0;
    if (msg == 0x110) {
        if (state.hwnd != null or hwnd == null or lp != a.param(state)) return 0;
        state.hwnd = hwnd;
        init(hwnd, state);
        return 1;
    }
    if (state.hwnd == null or hwnd != state.hwnd) return 0;
    if (msg == 0x111) {
        const id = a.low(wp);
        if (id == 1 or id == 2) {
            if (id == 2 or state.kind == .about or accept(hwnd, state)) _ = a.EndDialog(hwnd, id);
            return 1;
        }
        if (state.kind == .settings) {
            if (id == 1005 and a.high(wp) == 1) {
                const index = selection(hwnd, 1005);
                if (index < 6) {
                    const k = selection(hwnd, 1002);
                    const h = selection(hwnd, 1007);
                    state.settings.language = @fromBackingInt(@intCast(index));
                    localizeSettings(hwnd, state, k, h);
                }
                return 1;
            }
            if (id == 1002 or id == 1003 or id == 1015 or id == 1016 or id == 1019) {
                controls(hwnd, state);
                return 1;
            }
        }
    }
    if (msg == 0x4e and lp != 0) {
        const hdr: *const a.NMHDR = @ptrFromInt(@as(usize, @bitCast(lp)));
        const code: i32 = @bitCast(hdr.code);
        if (code == -759 and (hdr.id == 1020 or hdr.id == 1033) and hdr.hwnd == a.GetDlgItem(hwnd, @intCast(hdr.id))) hint(hwnd, state);
        if (state.kind == .about and (code == -2 or code == -4) and (hdr.id == 1026 or hdr.id == 1035) and hdr.hwnd == a.GetDlgItem(hwnd, @intCast(hdr.id))) {
            const url = if (hdr.id == 1026) website else privacy;
            if (@intFromPtr(a.ShellExecuteW(hwnd, w("open"), url, null, null, 1)) <= 32)
                _ = a.MessageBoxW(hwnd, url, w("Everon"), 0x40);
            return 1;
        }
    }
    return 0;
}
pub fn showSettings(instance: H, parent: H, settings: *cfg.Settings) bool {
    var state = State{ .settings = settings.*, .parent = parent, .kind = .settings };
    if (runDialog(instance, 102, &state) != 1) return false;
    settings.* = state.settings;
    return true;
}
pub fn quick(instance: H, parent: H, settings: *cfg.Settings, until: bool) bool {
    var state = State{ .settings = settings.*, .parent = parent, .kind = if (until) .until else .duration };
    if (runDialog(instance, if (until) 105 else 104, &state) != 1) return false;
    settings.timer = state.settings.timer;
    return true;
}
pub fn about(instance: H, parent: H, lang: Lang) void {
    var state = State{ .settings = .{ .language = lang }, .parent = parent, .kind = .about };
    if (runDialog(instance, 103, &state) == -1) {
        var t: a.Text = .{};
        for ([_]S{ .AboutVersion, .AboutTagline, .AboutLicense, .AboutWebsite, .AboutPrivacy }) |id| {
            t.add(l.get(lang, id));
            t.add(w("\n"));
        }
        t.add(w("Stanley Lloyd\n"));
        t.add(website);
        t.add(w("\n"));
        t.add(privacy);
        _ = a.MessageBoxW(parent, t.slice().ptr, l.get(lang, .AboutTitle).ptr, 0x40);
    }
}
