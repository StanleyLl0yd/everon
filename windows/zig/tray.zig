const std = @import("std");
const a = @import("win32.zig");
const l = @import("localization.zig");
const cfg = @import("settings.zig");
const tm = @import("timer.zig");
const H = a.Handle;
const w = a.w;
const Notify = extern struct {
    size: u32,
    hwnd: H,
    id: u32,
    flags: u32,
    callback: u32,
    icon: H,
    tip: [128]u16,
    state: u32,
    state_mask: u32,
    info: [256]u16,
    version: u32,
    title: [64]u16,
    info_flags: u32,
    guid: a.Guid,
    balloon: H,
};
extern "shell32" fn Shell_NotifyIconW(u32, *Notify) callconv(.c) i32;
extern "user32" fn GetSystemMetrics(i32) callconv(.c) i32;
extern "user32" fn LoadImageW(H, a.ResourceName, u32, i32, i32, u32) callconv(.c) H;
extern "user32" fn DestroyIcon(H) callconv(.c) i32;
extern "user32" fn CreatePopupMenu() callconv(.c) H;
extern "user32" fn DestroyMenu(H) callconv(.c) i32;
extern "user32" fn GetMenuItemCount(H) callconv(.c) i32;
extern "user32" fn GetMenuItemID(H, i32) callconv(.c) u32;
extern "user32" fn GetMenuStringW(H, u32, [*]u16, i32, u32) callconv(.c) i32;
extern "user32" fn GetSubMenu(H, i32) callconv(.c) H;
extern "user32" fn GetMenuState(H, u32, u32) callconv(.c) u32;
extern "user32" fn AppendMenuW(H, u32, usize, ?a.Wide) callconv(.c) i32;
extern "user32" fn GetCursorPos(*a.Point) callconv(.c) i32;
extern "user32" fn SetForegroundWindow(H) callconv(.c) i32;
extern "user32" fn TrackPopupMenu(H, u32, i32, i32, i32, H, ?*const a.Rect) callconv(.c) i32;
extern "user32" fn PostMessageW(H, u32, usize, isize) callconv(.c) i32;
pub const message = a.WM_APP + 1;
const nif_message = 0x01;
const nif_icon = 0x02;
const nif_tip = 0x04;
const nif_info = 0x10;
const nif_showtip = 0x80;
fn copy(dst: []u16, src: []const u16) void {
    var n = @min(src.len, dst.len - 1);
    if (n != 0 and n < src.len and src[n - 1] >= 0xd800 and src[n - 1] <= 0xdbff) n -= 1;
    @memcpy(dst[0..n], src[0..n]);
    dst[n] = 0;
}
pub fn status(s: cfg.Settings, paused: bool, display: bool, failed: bool) a.Text {
    var t: a.Text = .{};
    const lang = s.language;
    const ru = lang == .russian;
    if (failed) {
        t.add(l.get(lang, .StatusPowerFailure));
        return t;
    }
    t.add(l.get(lang, if (s.enabled) .TooltipEnabled else .TooltipDisabled));
    if (!s.enabled) return t;
    if (paused) {
        t.add(w(" • "));
        t.add(l.get(lang, .StatusBatterySaverPaused));
    }
    if (!paused and s.virtual_key >= 0x7e and s.virtual_key <= 0x80) {
        t.add(w(" • F"));
        t.number(s.virtual_key - 0x6f, 1);
        t.add(w("/"));
        t.number(s.period_sec, 1);
        t.add(if (ru) w("с") else w("s"));
    }
    if (display) {
        t.add(w(" • "));
        t.add(l.get(lang, .SettingsKeepDisplay));
    }
    switch (s.timer.mode) {
        .duration => {
            const remaining = s.timer.remainingSeconds();
            if (remaining != 0 and remaining != tm.infinite) {
                const minutes: u32 = @intCast((@as(u64, remaining) + 59) / 60);
                t.add(w(" • "));
                t.add(l.get(lang, .SettingsTimer));
                t.add(w(" "));
                if (minutes >= 60) {
                    t.number(minutes / 60, 1);
                    t.add(if (ru) w("ч ") else w("h "));
                }
                t.number(minutes % 60, if (minutes >= 60) 2 else 1);
                t.add(if (ru) w("м") else w("m"));
            }
        },
        .until_time => {
            t.add(w(" • "));
            t.add(l.get(lang, .SettingsTimerUntil));
            t.add(w(" "));
            if (tm.untilTomorrow(tm.localNow(), s.timer.until_time)) {
                t.add(l.get(lang, .SettingsTimerTomorrow));
                t.add(w(" "));
            }
            t.number(s.timer.until_time.hour, 2);
            t.add(w(":"));
            t.number(s.timer.until_time.minute, 2);
        },
        else => {},
    }
    return t;
}
pub const Tray = struct {
    data: Notify = std.mem.zeroes(Notify),
    active: H = null,
    inactive: H = null,
    added: bool = false,
    pub fn add(self: *Tray, hwnd: H, instance: H, on: bool) bool {
        self.remove();
        const width = GetSystemMetrics(a.SM_CXSMICON);
        const height = GetSystemMetrics(a.SM_CYSMICON);
        // Use the canonical sun raster derivatives without a background tile.
        self.active = LoadImageW(instance, a.resource(a.IDI_EVERON_TRAY), a.IMAGE_ICON, width, height, 0);
        self.inactive = LoadImageW(instance, a.resource(a.IDI_EVERON_TRAY_OFF), a.IMAGE_ICON, width, height, 0);
        if (self.active == null or self.inactive == null) {
            self.remove();
            return false;
        }
        self.data.size = @sizeOf(Notify);
        self.data.hwnd = hwnd;
        self.data.id = 1;
        self.data.flags = nif_message | nif_icon | nif_tip | nif_showtip;
        self.data.callback = message;
        self.data.icon = self.icon(on);
        copy(&self.data.tip, w("Everon"));
        self.added = Shell_NotifyIconW(0, &self.data) != 0;
        if (!self.added) {
            self.remove();
            return false;
        }
        self.data.version = 4;
        self.data.flags = 0;
        if (Shell_NotifyIconW(4, &self.data) == 0) {
            self.remove();
            return false;
        }
        return true;
    }
    fn icon(self: *Tray, on: bool) H {
        if (on and self.active != null) return self.active;
        return if (self.inactive != null) self.inactive else self.active;
    }
    pub fn remove(self: *Tray) void {
        if (self.added) {
            self.data.flags = 0;
            _ = Shell_NotifyIconW(2, &self.data);
        }
        if (self.inactive != null) _ = DestroyIcon(self.inactive);
        if (self.active != null) _ = DestroyIcon(self.active);
        self.* = .{};
    }
    pub fn refresh(self: *Tray, s: cfg.Settings, paused: bool, display: bool, failed: bool) void {
        if (!self.added) return;
        const t = status(s, paused, display, failed);
        var next = self.data;
        @memset(&next.tip, 0);
        copy(&next.tip, t.slice());
        next.icon = self.icon(s.enabled and !failed);
        next.flags = refreshFlags(&self.data, &next);
        if (next.flags == 0) return;
        if (Shell_NotifyIconW(1, &next) != 0) self.data = next;
    }
    pub fn notify(self: *Tray, lang: l.Language, text: []const u16, warning: bool) void {
        if (!self.added) return;
        copy(&self.data.title, l.get(lang, .ErrorTitle));
        copy(&self.data.info, text);
        self.data.flags = nif_info;
        self.data.info_flags = if (warning) 2 else 1;
        _ = Shell_NotifyIconW(1, &self.data);
    }
    pub fn menu(self: *Tray, s: cfg.Settings, paused: bool, display: bool, failed: bool, dialog: H, available: ?[3]u16) u32 {
        const owner = dialog orelse self.data.hwnd orelse return 0;
        const menu_handle = buildMenu(s, paused, display, failed, dialog != null, available) orelse return 0;
        defer _ = DestroyMenu(menu_handle);
        var point: a.Point = .{ .x = 0, .y = 0 };
        if (GetCursorPos(&point) == 0) return 0;
        _ = SetForegroundWindow(owner);
        const command = TrackPopupMenu(menu_handle, a.TPM_RIGHTBUTTON | a.TPM_NONOTIFY | a.TPM_RETURNCMD, point.x, point.y, 0, owner, null);
        _ = PostMessageW(owner, 0, 0, 0);
        return if (command > 0) @intCast(command) else 0;
    }
};
fn refreshFlags(previous: *const Notify, next: *const Notify) u32 {
    var flags: u32 = 0;
    if (previous.icon != next.icon) flags |= nif_icon;
    if (!std.mem.eql(u16, &previous.tip, &next.tip)) flags |= nif_tip | nif_showtip;
    return flags;
}

fn buildMenu(s: cfg.Settings, paused: bool, display: bool, failed: bool, dialog_open: bool, available: ?[3]u16) H {
    const menu_handle = CreatePopupMenu() orelse return null;
    const lang = s.language;
    const t = status(s, paused, display, failed);
    _ = AppendMenuW(menu_handle, a.MF_GRAYED, 0, t.slice().ptr);
    _ = AppendMenuW(menu_handle, a.MF_SEPARATOR, 0, null);
    _ = AppendMenuW(menu_handle, a.MF_STRING, a.IDM_TOGGLE, l.get(lang, if (s.enabled) .MenuDisable else .MenuEnable).ptr);
    if (dialog_open) {
        _ = AppendMenuW(menu_handle, a.MF_SEPARATOR, 0, null);
        _ = AppendMenuW(menu_handle, a.MF_STRING, a.IDM_EXIT, l.get(lang, .MenuExit).ptr);
        return menu_handle;
    }
    if (CreatePopupMenu()) |sub| {
        const ids = [_]l.StringID{ .MenuTimer15, .MenuTimer30, .MenuTimer60, .MenuTimer120 };
        for ([_]u32{ 15, 30, 60, 120 }, 0..) |minutes, i| {
            const selected = s.enabled and s.timer.mode == .duration and s.timer.duration_minutes == minutes;
            _ = AppendMenuW(sub, if (selected) a.MF_CHECKED else a.MF_STRING, a.IDM_TIMER_15 + i, l.get(lang, ids[i]).ptr);
        }
        _ = AppendMenuW(sub, a.MF_SEPARATOR, 0, null);
        _ = AppendMenuW(sub, a.MF_STRING, a.IDM_TIMER_CUSTOM, l.get(lang, .MenuTimerCustom).ptr);
        _ = AppendMenuW(sub, a.MF_STRING, a.IDM_TIMER_UNTIL, l.get(lang, .MenuTimerUntil).ptr);
        if (AppendMenuW(menu_handle, a.MF_POPUP, @intFromPtr(sub), l.get(lang, .MenuQuickTimer).ptr) == 0) _ = DestroyMenu(sub);
    }
    _ = AppendMenuW(menu_handle, a.MF_SEPARATOR, 0, null);
    _ = AppendMenuW(menu_handle, a.MF_STRING, a.IDM_SETTINGS, l.get(lang, .MenuSettings).ptr);
    _ = AppendMenuW(menu_handle, a.MF_STRING, a.IDM_ABOUT, l.get(lang, .MenuAbout).ptr);
    var update_label: a.Text = .{};
    if (available) |version| {
        update_label.add(l.get(lang, .UpdateAvailable));
        for (version, 0..) |part, i| {
            if (i != 0) update_label.add(w("."));
            update_label.number(part, 1);
        }
    } else update_label.add(l.get(lang, .MenuCheckUpdates));
    _ = AppendMenuW(menu_handle, a.MF_STRING, a.IDM_CHECK_UPDATES, update_label.slice().ptr);
    _ = AppendMenuW(menu_handle, a.MF_SEPARATOR, 0, null);
    _ = AppendMenuW(menu_handle, a.MF_STRING, a.IDM_EXIT, l.get(lang, .MenuExit).ptr);
    return menu_handle;
}

test "tray ABI" {
    try std.testing.expectEqual(@as(usize, 976), @sizeOf(Notify));
}

test "tray refresh avoids redundant shell updates and retains independent icon and tooltip changes" {
    const previous: Notify = std.mem.zeroes(Notify);
    var next = previous;
    try std.testing.expectEqual(@as(u32, 0), refreshFlags(&previous, &next));
    copy(&next.tip, w("Everon"));
    try std.testing.expectEqual(@as(u32, 0x84), refreshFlags(&previous, &next));
    next.icon = @ptrFromInt(0x1000);
    try std.testing.expectEqual(@as(u32, 0x86), refreshFlags(&previous, &next));
    @memset(&next.tip, 0);
    try std.testing.expectEqual(@as(u32, 0x02), refreshFlags(&previous, &next));
}

test "native tray menu has all commands and checks only the selected active duration" {
    var settings: cfg.Settings = .{ .enabled = true, .language = .english, .timer = .{ .mode = .duration, .duration_minutes = 30 } };
    for ([_]bool{ true, false }) |active| {
        settings.enabled = active;
        const menu_handle = buildMenu(settings, false, false, false, false, null) orelse return error.MenuCreationFailed;
        defer _ = DestroyMenu(menu_handle);
        try std.testing.expectEqual(@as(i32, 10), GetMenuItemCount(menu_handle));
        try std.testing.expectEqual(@as(u32, 40001), GetMenuItemID(menu_handle, 2));
        try std.testing.expectEqual(@as(u32, 40002), GetMenuItemID(menu_handle, 5));
        try std.testing.expectEqual(@as(u32, 40003), GetMenuItemID(menu_handle, 6));
        try std.testing.expectEqual(@as(u32, 40011), GetMenuItemID(menu_handle, 7));
        try std.testing.expectEqual(@as(u32, 40004), GetMenuItemID(menu_handle, 9));
        const sub = GetSubMenu(menu_handle, 3) orelse return error.SubmenuCreationFailed;
        try std.testing.expectEqual(@as(i32, 7), GetMenuItemCount(sub));
        for (0..4) |i| {
            const id: u32 = @intCast(40005 + i);
            try std.testing.expectEqual(id, GetMenuItemID(sub, @intCast(i)));
            const flags = GetMenuState(sub, id, 0);
            try std.testing.expect(flags != std.math.maxInt(u32));
            try std.testing.expectEqual(active and i == 1, flags & 8 != 0);
        }
        try std.testing.expectEqual(@as(u32, 40010), GetMenuItemID(sub, 5));
        try std.testing.expectEqual(@as(u32, 40009), GetMenuItemID(sub, 6));
    }
}

test "tray tooltip copy preserves termination and does not split a surrogate pair" {
    var tip: [4]u16 = @splat(0);
    copy(&tip, &[_]u16{ 'A', 'B', 0xd83d, 0xde00 });
    try std.testing.expectEqualSlices(u16, &[_]u16{ 'A', 'B', 0, 0 }, &tip);
    copy(&tip, w("abc"));
    try std.testing.expectEqualSlices(u16, &[_]u16{ 'a', 'b', 'c', 0 }, &tip);
}

test "modal tray menu keeps only toggle and exit actions" {
    const settings: cfg.Settings = .{};
    const menu_handle = buildMenu(settings, false, false, false, true, null) orelse return error.MenuCreationFailed;
    defer _ = DestroyMenu(menu_handle);
    try std.testing.expectEqual(@as(i32, 5), GetMenuItemCount(menu_handle));
    try std.testing.expectEqual(@as(u32, 40001), GetMenuItemID(menu_handle, 2));
    try std.testing.expectEqual(@as(u32, 40004), GetMenuItemID(menu_handle, 4));
}

test "power failure is displayed instead of claiming enabled or disabled" {
    for ([_]bool{ true, false }) |enabled| {
        const settings: cfg.Settings = .{ .enabled = enabled, .language = .english, .virtual_key = 0x7e };
        const text = status(settings, false, true, true);
        try std.testing.expect(std.mem.eql(u16, text.slice(), l.get(.english, .StatusPowerFailure)));
    }
}

test "verified offer keeps manual update command available without notification" {
    const settings: cfg.Settings = .{ .language = .english };
    const menu_handle = buildMenu(settings, false, false, false, false, .{ 3, 3, 6 }) orelse return error.MenuCreationFailed;
    defer _ = DestroyMenu(menu_handle);
    try std.testing.expectEqual(@as(u32, a.IDM_CHECK_UPDATES), GetMenuItemID(menu_handle, 7));
    try std.testing.expectEqual(@as(u32, 0), GetMenuState(menu_handle, a.IDM_CHECK_UPDATES, 0) & 3);
}

test "verified version is visible in the actual native menu label" {
    for ([_]?[3]u16{ null, .{ 3, 3, 6 } }) |version| {
        const menu_handle = buildMenu(.{ .language = .english }, false, false, false, false, version) orelse return error.MenuCreationFailed;
        defer _ = DestroyMenu(menu_handle);
        var label: [128]u16 = @splat(0);
        const count = GetMenuStringW(menu_handle, a.IDM_CHECK_UPDATES, &label, label.len, 0);
        try std.testing.expect(count > 0);
        var expected: a.Text = .{};
        expected.add(l.get(.english, if (version != null) .UpdateAvailable else .MenuCheckUpdates));
        if (version != null) expected.add(w("3.3.6"));
        try std.testing.expectEqualSlices(u16, expected.slice(), label[0..@intCast(count)]);
    }
}
