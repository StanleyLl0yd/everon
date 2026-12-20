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
pub const UpdateStatus = struct {
    last: u64 = 0,
    next: u64 = 0,
    automatic: bool = false,
    checking: bool = false,
};
const State = struct {
    settings: cfg.Settings,
    parent: H,
    hwnd: H = null,
    updates: UpdateStatus = .{},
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
    _ = combo(hwnd, id, a.CB_ADDSTRING, 0, a.param(str.ptr));
}
fn select(hwnd: H, id: i32, index: usize) void {
    _ = combo(hwnd, id, a.CB_SETCURSEL, index, 0);
}
fn selection(hwnd: H, id: i32) usize {
    const n = combo(hwnd, id, a.CB_GETCURSEL, 0, 0);
    return if (n < 0) 0 else @intCast(n);
}
fn setTime(hwnd: H, id: i32, time: *const tm.SystemTime) void {
    _ = combo(hwnd, id, a.DTM_SETFORMATW, 0, a.param(w("HH:mm").ptr));
    _ = combo(hwnd, id, a.DTM_SETSYSTEMTIME, 0, a.param(time));
}
fn getTime(hwnd: H, id: i32) ?tm.SystemTime {
    var time: tm.SystemTime = undefined;
    if (combo(hwnd, id, a.DTM_GETSYSTEMTIME, 0, a.param(&time)) != 0) return null;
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
    const id: i32 = if (state.kind == .settings) a.IDC_TIMER_UNTIL_TIME else a.IDC_QUICK_UNTIL_TIME;
    const label: i32 = if (state.kind == .settings) a.IDC_TIMER_UNTIL_HINT else a.IDC_QUICK_UNTIL_HINT;
    const time = getTime(hwnd, id);
    const tomorrow = if (time) |t| tm.untilTomorrow(tm.localNow(), t) else false;
    _ = a.SetDlgItemTextW(hwnd, label, if (tomorrow) l.get(state.settings.language, .SettingsTimerTomorrow).ptr else w(""));
}
fn controls(hwnd: H, state: *State) void {
    const key_on = selection(hwnd, a.IDC_KEY_COMBO) != 0;
    for ([_]i32{ a.IDC_PERIOD_EDIT, a.IDC_PERIOD_LABEL, a.IDC_PERIOD_SECONDS_LABEL }) |id| enabled(hwnd, id, key_on);
    enabled(hwnd, a.IDC_ALLOW_DISPLAY_BATTERY, checked(hwnd, a.IDC_KEEPDISPLAY_CHECK));
    enabled(hwnd, a.IDC_AUTOSTART_CHECK, state.settings.auto_start_status != .unavailable and state.settings.auto_start_status != .unsupported);
    const duration = checked(hwnd, a.IDC_TIMER_DURATION);
    enabled(hwnd, a.IDC_TIMER_DURATION_EDIT, duration);
    enabled(hwnd, a.IDC_TIMER_DURATION_LABEL, duration);
    const until = checked(hwnd, a.IDC_TIMER_UNTIL);
    enabled(hwnd, a.IDC_TIMER_UNTIL_TIME, until);
    enabled(hwnd, a.IDC_TIMER_UNTIL_HINT, until);
    hint(hwnd, state);
}
fn updateTime(text: *a.Text, ms: u64, lang: Lang) void {
    const date = tm.localFromFileTimeMs(ms) orelse {
        text.add(l.get(lang, if (ms == 0) .UpdateNever else .UpdateUnknown));
        return;
    };
    text.number(date.year, 4);
    text.add(w("-"));
    text.number(date.month, 2);
    text.add(w("-"));
    text.number(date.day, 2);
    text.add(w(" "));
    text.number(date.hour, 2);
    text.add(w(":"));
    text.number(date.minute, 2);
}
fn updateLabels(hwnd: H, state: *State) void {
    const lang = state.settings.language;
    var last: a.Text = .{};
    last.add(l.get(lang, .UpdateLast));
    updateTime(&last, state.updates.last, lang);
    _ = a.SetDlgItemTextW(hwnd, a.IDC_UPDATE_LAST, last.slice().ptr);
    var next: a.Text = .{};
    next.add(l.get(lang, .UpdateNext));
    if (!state.updates.automatic) {
        next.add(l.get(lang, .UpdateOff));
    } else if (state.updates.checking) {
        next.add(l.get(lang, .UpdateInProgress));
    } else updateTime(&next, state.updates.next, lang);
    _ = a.SetDlgItemTextW(hwnd, a.IDC_UPDATE_NEXT, next.slice().ptr);
}
pub fn refreshUpdateStatus(status: UpdateStatus) void {
    const state = active_state orelse return;
    if (state.kind != .settings or state.hwnd == null) return;
    state.updates = status;
    updateLabels(state.hwnd, state);
}
fn localizeSettings(hwnd: H, state: *State, key_index: usize, hotkey_index: usize) void {
    const lang = state.settings.language;
    title(hwnd, lang, .SettingsTitle);
    const labels = [_]struct { i32, S }{
        .{ a.IDC_LANGUAGE_LABEL, .SettingsLanguage },            .{ a.IDC_GENERAL_GROUP, .SettingsGeneral },                     .{ a.IDC_HOTKEYS_GROUP, .SettingsHotkeys },
        .{ a.IDC_PERIOD_LABEL, .SettingsPeriod },                .{ a.IDC_PERIOD_SECONDS_LABEL, .SettingsPeriodSeconds },        .{ a.IDC_KEYPRESS_LABEL, .SettingsKeyPress },
        .{ a.IDC_KEEPDISPLAY_CHECK, .SettingsKeepDisplay },      .{ a.IDC_RESPECT_BATTERY_SAVER, .SettingsRespectBatterySaver }, .{ a.IDC_ALLOW_DISPLAY_BATTERY, .SettingsAllowDisplayOnBattery },
        .{ a.IDC_NOTIFY_TOGGLE_CHECK, .SettingsNotifyOnToggle }, .{ a.IDC_AUTOUPDATE_CHECK, .SettingsAutoUpdate },               .{ a.IDC_AUTOSTART_CHECK, .SettingsAutoStart },
        .{ a.IDC_HOTKEY_LABEL, .SettingsHotkeyLabel },           .{ a.IDC_TIMER_GROUP, .SettingsTimer },                         .{ a.IDC_TIMER_INDEFINITE, .SettingsTimerIndefinite },
        .{ a.IDC_TIMER_DURATION, .SettingsTimerDuration },       .{ a.IDC_TIMER_DURATION_LABEL, .SettingsTimerMinutes },         .{ a.IDC_TIMER_UNTIL, .SettingsTimerUntilTime },
        .{ 1, .ButtonOK },                                       .{ 2, .ButtonCancel },
    };
    for (labels) |item| tx(hwnd, item[0], lang, item[1]);
    tx(hwnd, a.IDC_AUTOSTART_CHECK, lang, switch (state.settings.auto_start_status) {
        .different_path => .SettingsAutoStartOther,
        .unavailable => .SettingsAutoStartUnknown,
        .unsupported => .SettingsAutoStartUnsupported,
        else => .SettingsAutoStart,
    });
    _ = combo(hwnd, a.IDC_KEY_COMBO, a.CB_RESETCONTENT, 0, 0);
    add(hwnd, a.IDC_KEY_COMBO, l.get(lang, .SettingsKeyPressOff));
    for ([_][:0]const u16{ w("F15"), w("F16"), w("F17") }) |v| add(hwnd, a.IDC_KEY_COMBO, v);
    select(hwnd, a.IDC_KEY_COMBO, key_index);
    _ = combo(hwnd, a.IDC_HOTKEY_COMBO, a.CB_RESETCONTENT, 0, 0);
    for (keys, 0..) |key, i| add(hwnd, a.IDC_HOTKEY_COMBO, if (i == 0) l.get(lang, .SettingsHotkeyNone) else key.label);
    select(hwnd, a.IDC_HOTKEY_COMBO, hotkey_index);
    controls(hwnd, state);
    updateLabels(hwnd, state);
}
fn initSettings(hwnd: H, state: *State) void {
    const s = &state.settings;
    for (std.enums.values(Lang)) |lang| add(hwnd, a.IDC_LANGUAGE_COMBO, l.name(lang));
    select(hwnd, a.IDC_LANGUAGE_COMBO, @backingInt(s.language));
    _ = a.SetDlgItemInt(hwnd, a.IDC_PERIOD_EDIT, s.period_sec, 0);
    check(hwnd, a.IDC_KEEPDISPLAY_CHECK, s.keep_display);
    check(hwnd, a.IDC_RESPECT_BATTERY_SAVER, s.respect_battery_saver);
    check(hwnd, a.IDC_ALLOW_DISPLAY_BATTERY, s.allow_display_on_battery);
    check(hwnd, a.IDC_NOTIFY_TOGGLE_CHECK, s.notify_toggle);
    check(hwnd, a.IDC_AUTOUPDATE_CHECK, s.auto_update);
    check(hwnd, a.IDC_AUTOSTART_CHECK, s.auto_start);
    _ = a.SetDlgItemInt(hwnd, a.IDC_TIMER_DURATION_EDIT, s.timer.duration_minutes, 0);
    const radio: i32 = switch (s.timer.mode) {
        .duration => a.IDC_TIMER_DURATION,
        .until_time => a.IDC_TIMER_UNTIL,
        else => a.IDC_TIMER_INDEFINITE,
    };
    _ = a.CheckRadioButton(hwnd, a.IDC_TIMER_INDEFINITE, a.IDC_TIMER_UNTIL, radio);
    const time = if (s.timer.until_time.year == 0) tm.localNow() else s.timer.until_time;
    setTime(hwnd, a.IDC_TIMER_UNTIL_TIME, &time);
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
    _ = a.MessageBoxW(hwnd, l.get(state.settings.language, label).ptr, l.get(state.settings.language, caption).ptr, a.MB_ICONWARNING);
    _ = a.SetFocus(a.GetDlgItem(hwnd, id));
    return false;
}
fn accept(hwnd: H, state: *State) bool {
    const s = &state.settings;
    if (state.kind == .duration or (state.kind == .settings and checked(hwnd, a.IDC_TIMER_DURATION))) {
        const id: i32 = if (state.kind == .duration) a.IDC_QUICK_DURATION_EDIT else a.IDC_TIMER_DURATION_EDIT;
        var ok: i32 = 0;
        const minutes = a.GetDlgItemInt(hwnd, id, &ok, 0);
        if (ok == 0 or minutes < tm.min_duration or minutes > tm.max_duration)
            return invalid(hwnd, state, .ErrorInvalidTimerDuration, .ErrorInvalidTimerTitle, id);
        if (s.timer.mode != .duration or s.timer.duration_minutes != minutes) s.timer.clearDeadline();
        s.timer.mode = .duration;
        s.timer.duration_minutes = minutes;
    } else if (state.kind == .until or (state.kind == .settings and checked(hwnd, a.IDC_TIMER_UNTIL))) {
        const id: i32 = if (state.kind == .until) a.IDC_QUICK_UNTIL_TIME else a.IDC_TIMER_UNTIL_TIME;
        const time = getTime(hwnd, id) orelse return false;
        if (s.timer.mode != .until_time or s.timer.until_time.hour != time.hour or s.timer.until_time.minute != time.minute) s.timer.clearDeadline();
        s.timer.mode = .until_time;
        s.timer.until_time = time;
    } else if (state.kind == .settings) {
        s.timer.mode = .indefinite;
        s.timer.clearDeadline();
    }
    if (state.kind != .settings) return true;
    const key = selection(hwnd, a.IDC_KEY_COMBO);
    s.virtual_key = if (key >= 1 and key <= 3) @intCast(0x7d + key) else 0;
    var ok: i32 = 0;
    const period = a.GetDlgItemInt(hwnd, a.IDC_PERIOD_EDIT, &ok, 0);
    if (ok != 0 and cfg.validPeriod(period)) s.period_sec = period else if (s.virtual_key != 0)
        return invalid(hwnd, state, .ErrorInvalidPeriod, .ErrorInvalidPeriodTitle, a.IDC_PERIOD_EDIT);
    s.keep_display = checked(hwnd, a.IDC_KEEPDISPLAY_CHECK);
    s.respect_battery_saver = checked(hwnd, a.IDC_RESPECT_BATTERY_SAVER);
    s.allow_display_on_battery = checked(hwnd, a.IDC_ALLOW_DISPLAY_BATTERY);
    s.notify_toggle = checked(hwnd, a.IDC_NOTIFY_TOGGLE_CHECK);
    s.auto_update = checked(hwnd, a.IDC_AUTOUPDATE_CHECK);
    s.auto_start = checked(hwnd, a.IDC_AUTOSTART_CHECK);
    const index = selection(hwnd, a.IDC_HOTKEY_COMBO);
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
        const icon = LoadImageW(module, a.resource(a.IDI_EVERON), a.IMAGE_ICON, GetSystemMetrics(if (small) a.SM_CXSMICON else a.SM_CXICON), GetSystemMetrics(if (small) a.SM_CYSMICON else a.SM_CYICON), a.LR_SHARED);
        if (icon != null) _ = a.SendMessageW(hwnd, a.WM_SETICON, kind, @bitCast(@intFromPtr(icon)));
    }
    const lang = state.settings.language;
    switch (state.kind) {
        .settings => initSettings(hwnd, state),
        .duration => {
            title(hwnd, lang, .QuickDurationTitle);
            tx(hwnd, a.IDC_QUICK_DURATION_LABEL, lang, .QuickDurationLabel);
            const minutes = if (state.settings.timer.mode == .duration) state.settings.timer.duration_minutes else 60;
            _ = a.SetDlgItemInt(hwnd, a.IDC_QUICK_DURATION_EDIT, minutes, 0);
        },
        .until => {
            title(hwnd, lang, .QuickUntilTitle);
            tx(hwnd, a.IDC_QUICK_UNTIL_LABEL, lang, .QuickUntilLabel);
            const time = if (state.settings.timer.until_time.year == 0) tm.localNow() else state.settings.timer.until_time;
            setTime(hwnd, a.IDC_QUICK_UNTIL_TIME, &time);
            hint(hwnd, state);
        },
        .about => {
            title(hwnd, lang, .AboutTitle);
            tx(hwnd, a.IDC_ABOUT_VERSION, lang, .AboutVersion);
            tx(hwnd, a.IDC_ABOUT_TAGLINE, lang, .AboutTagline);
            _ = a.SetDlgItemTextW(hwnd, a.IDC_ABOUT_AUTHOR, w("Stanley Lloyd"));
            tx(hwnd, a.IDC_ABOUT_LICENSE, lang, .AboutLicense);
            link(hwnd, a.IDC_ABOUT_LINK, website, l.get(lang, .AboutWebsite), w(" - stanleyll0yd.github.io"));
            link(hwnd, a.IDC_ABOUT_PRIVACY, privacy, l.get(lang, .AboutPrivacy), w(""));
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
    if (msg == a.WM_INITDIALOG) {
        if (state.hwnd != null or hwnd == null or lp != a.param(state)) return 0;
        state.hwnd = hwnd;
        init(hwnd, state);
        return 1;
    }
    if (state.hwnd == null or hwnd != state.hwnd) return 0;
    if (msg == a.WM_COMMAND) {
        const id = a.low(wp);
        if (id == 1 or id == 2) {
            if (id == 2 or state.kind == .about or accept(hwnd, state)) _ = a.EndDialog(hwnd, id);
            return 1;
        }
        if (state.kind == .settings) {
            if (id == a.IDC_LANGUAGE_COMBO and a.high(wp) == a.CBN_SELCHANGE) {
                const index = selection(hwnd, a.IDC_LANGUAGE_COMBO);
                if (index < 6) {
                    const k = selection(hwnd, a.IDC_KEY_COMBO);
                    const h = selection(hwnd, a.IDC_HOTKEY_COMBO);
                    state.settings.language = @fromBackingInt(@intCast(index));
                    localizeSettings(hwnd, state, k, h);
                }
                return 1;
            }
            if (id == a.IDC_KEY_COMBO or id == a.IDC_KEEPDISPLAY_CHECK or id == a.IDC_TIMER_INDEFINITE or id == a.IDC_TIMER_DURATION or id == a.IDC_TIMER_UNTIL) {
                controls(hwnd, state);
                return 1;
            }
        }
    }
    if (msg == a.WM_NOTIFY and lp != 0) {
        const hdr: *const a.NMHDR = @ptrFromInt(@as(usize, @bitCast(lp)));
        const code: i32 = @bitCast(hdr.code);
        if (code == -759 and (hdr.id == a.IDC_TIMER_UNTIL_TIME or hdr.id == a.IDC_QUICK_UNTIL_TIME) and hdr.hwnd == a.GetDlgItem(hwnd, @intCast(hdr.id))) hint(hwnd, state);
        if (state.kind == .about and (code == -2 or code == -4) and (hdr.id == a.IDC_ABOUT_LINK or hdr.id == a.IDC_ABOUT_PRIVACY) and hdr.hwnd == a.GetDlgItem(hwnd, @intCast(hdr.id))) {
            const url = if (hdr.id == a.IDC_ABOUT_LINK) website else privacy;
            if (@intFromPtr(a.ShellExecuteW(hwnd, w("open"), url, null, null, 1)) <= 32)
                _ = a.MessageBoxW(hwnd, url, w("Everon"), a.MB_ICONINFORMATION);
            return 1;
        }
    }
    return 0;
}
pub fn showSettings(instance: H, parent: H, settings: *cfg.Settings, updates: UpdateStatus) bool {
    var state = State{ .settings = settings.*, .parent = parent, .kind = .settings, .updates = updates };
    if (runDialog(instance, a.IDD_SETTINGS, &state) != 1) return false;
    settings.* = state.settings;
    return true;
}
pub fn quick(instance: H, parent: H, settings: *cfg.Settings, until: bool) bool {
    var state = State{ .settings = settings.*, .parent = parent, .kind = if (until) .until else .duration };
    if (runDialog(instance, if (until) a.IDD_QUICK_UNTIL else a.IDD_QUICK_DURATION, &state) != 1) return false;
    settings.timer = state.settings.timer;
    return true;
}
pub fn about(instance: H, parent: H, lang: Lang) void {
    var state = State{ .settings = .{ .language = lang }, .parent = parent, .kind = .about };
    if (runDialog(instance, a.IDD_ABOUT, &state) == -1) {
        var t: a.Text = .{};
        for ([_]S{ .AboutVersion, .AboutTagline, .AboutLicense, .AboutWebsite, .AboutPrivacy }) |id| {
            t.add(l.get(lang, id));
            t.add(w("\n"));
        }
        t.add(w("Stanley Lloyd\n"));
        t.add(website);
        t.add(w("\n"));
        t.add(privacy);
        _ = a.MessageBoxW(parent, t.slice().ptr, l.get(lang, .AboutTitle).ptr, a.MB_ICONINFORMATION);
    }
}
