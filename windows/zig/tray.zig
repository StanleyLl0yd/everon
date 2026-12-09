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
const BitmapHeader = extern struct {
    size: u32 = 124,
    width: i32,
    height: i32,
    planes: u16 = 1,
    bits: u16 = 32,
    compression: u32 = 3,
    image_size: u32 = 0,
    xppm: i32 = 0,
    yppm: i32 = 0,
    used: u32 = 0,
    important: u32 = 0,
    red: u32 = 0xff0000,
    green: u32 = 0xff00,
    blue: u32 = 0xff,
    alpha: u32 = 0xff000000,
    rest: [68]u8 = @splat(0),
};
const IconInfo = extern struct { icon: i32, x: u32 = 0, y: u32 = 0, mask: H, color: H };
extern "shell32" fn Shell_NotifyIconW(u32, *Notify) callconv(.c) i32;
extern "user32" fn GetSystemMetrics(i32) callconv(.c) i32;
extern "user32" fn LoadImageW(H, a.ResourceName, u32, i32, i32, u32) callconv(.c) H;
extern "user32" fn LoadIconW(H, a.ResourceName) callconv(.c) H;
extern "user32" fn DestroyIcon(H) callconv(.c) i32;
extern "user32" fn GetDC(H) callconv(.c) H;
extern "user32" fn ReleaseDC(H, H) callconv(.c) i32;
extern "gdi32" fn CreateDIBSection(H, *const BitmapHeader, u32, *?[*]u8, H, u32) callconv(.c) H;
extern "gdi32" fn CreateCompatibleDC(H) callconv(.c) H;
extern "gdi32" fn DeleteDC(H) callconv(.c) i32;
extern "gdi32" fn DeleteObject(H) callconv(.c) i32;
extern "gdi32" fn SelectObject(H, H) callconv(.c) H;
extern "gdi32" fn CreateBitmap(i32, i32, u32, u32, ?*const anyopaque) callconv(.c) H;
extern "user32" fn DrawIconEx(H, i32, i32, H, i32, i32, u32, H, u32) callconv(.c) i32;
extern "user32" fn CreateIconIndirect(*const IconInfo) callconv(.c) H;
extern "user32" fn CreatePopupMenu() callconv(.c) H;
extern "user32" fn DestroyMenu(H) callconv(.c) i32;
extern "user32" fn GetMenuItemCount(H) callconv(.c) i32;
extern "user32" fn GetMenuItemID(H, i32) callconv(.c) u32;
extern "user32" fn GetSubMenu(H, i32) callconv(.c) H;
extern "user32" fn GetMenuState(H, u32, u32) callconv(.c) u32;
extern "user32" fn AppendMenuW(H, u32, usize, ?a.Wide) callconv(.c) i32;
extern "user32" fn GetCursorPos(*a.Point) callconv(.c) i32;
extern "user32" fn SetForegroundWindow(H) callconv(.c) i32;
extern "user32" fn TrackPopupMenu(H, u32, i32, i32, i32, H, ?*const a.Rect) callconv(.c) i32;
extern "user32" fn PostMessageW(H, u32, usize, isize) callconv(.c) i32;
pub const message = 0x8001;
const nif_message = 0x01;
const nif_icon = 0x02;
const nif_tip = 0x04;
const nif_info = 0x10;
const nif_showtip = 0x80;
fn copy(dst: []u16, src: []const u16) void {
    var n = @min(src.len, dst.len - 1);
    if (n != 0 and n < src.len and src[n-1] >= 0xd800 and src[n-1] <= 0xdbff) n -= 1;
    @memcpy(dst[0..n], src[0..n]);
    dst[n] = 0;
}
fn muted(source: H, width: i32, height: i32) H {
    if (source == null or width <= 0 or height <= 0 or width > 1024 or height > 1024) return null;
    const screen = GetDC(null) orelse return null;
    defer _ = ReleaseDC(null, screen);
    const header: BitmapHeader = .{ .width = width, .height = -height };
    var raw: ?[*]u8 = null;
    const color = CreateDIBSection(screen, &header, 0, &raw, null, 0) orelse return null;
    defer _ = DeleteObject(color);
    const memory = CreateCompatibleDC(screen) orelse return null;
    defer _ = DeleteDC(memory);
    const pixels = (raw orelse return null)[0..@as(usize,@intCast(width * height * 4))];
    const old = SelectObject(memory, color);
    if (old == null or @intFromPtr(old) == std.math.maxInt(usize)) return null;
    @memset(pixels, 0);
    const drawn = DrawIconEx(memory, 0, 0, source, width, height, 0, null, 3);
    _ = SelectObject(memory, old);
    if (drawn == 0) return null;
    var i: usize = 0;
    while (i < pixels.len) : (i += 4) {
        const gray = (@as(u32,pixels[i+2])*30 + @as(u32,pixels[i+1])*59 + @as(u32,pixels[i])*11)/100;
        const value: u8 = @intCast((gray + 180)/2);
        @memset(pixels[i..][0..3], value);
    }
    const mask = CreateBitmap(width, height, 1, 1, null) orelse return null;
    defer _ = DeleteObject(mask);
    return CreateIconIndirect(&.{ .icon = 1, .mask = mask, .color = color });
}
pub fn status(s: cfg.Settings, paused: bool, display: bool) a.Text {
    var t: a.Text = .{};
    const lang = s.language;
    const ru = lang == .russian;
    t.add(l.get(lang, if (s.enabled) .TooltipEnabled else .TooltipDisabled));
    if (!s.enabled) return t;
    if (paused) { t.add(w(" • ")); t.add(l.get(lang, .StatusBatterySaverPaused)); }
    if (s.virtual_key >= 0x7e and s.virtual_key <= 0x80) {
        t.add(w(" • F")); t.number(s.virtual_key - 0x6f,1);
        t.add(w("/")); t.number(s.period_sec,1); t.add(if (ru) w("с") else w("s"));
    }
    if (display) { t.add(w(" • ")); t.add(l.get(lang, .SettingsKeepDisplay)); }
    switch (s.timer.mode) {
        .duration => {
            const remaining = s.timer.remainingSeconds();
            if (remaining != 0 and remaining != tm.infinite) {
                const minutes: u32 = @intCast((@as(u64,remaining)+59)/60);
                t.add(w(" • ")); t.add(l.get(lang,.SettingsTimer)); t.add(w(" "));
                if (minutes >= 60) { t.number(minutes/60,1); t.add(if (ru) w("ч ") else w("h ")); }
                t.number(minutes%60,if (minutes>=60) 2 else 1); t.add(if (ru) w("м") else w("m"));
            }
        },
        .until_time => {
            t.add(w(" • ")); t.add(l.get(lang,.SettingsTimerUntil)); t.add(w(" "));
            if (tm.untilTomorrow(tm.localNow(),s.timer.until_time)) { t.add(l.get(lang,.SettingsTimerTomorrow)); t.add(w(" ")); }
            t.number(s.timer.until_time.hour,2); t.add(w(":")); t.number(s.timer.until_time.minute,2);
        },
        else => {},
    }
    return t;
}
pub const Tray = struct {
    data: Notify = std.mem.zeroes(Notify),
    active: H = null,
    inactive: H = null,
    owned: bool = false,
    added: bool = false,
    pub fn add(self: *Tray, hwnd: H, instance: H, on: bool) bool {
        self.remove();
        const width = GetSystemMetrics(49);
        const height = GetSystemMetrics(50);
        self.active = LoadImageW(instance,a.resource(101),1,width,height,0);
        self.owned = self.active != null;
        // Some resource loaders cannot load a particular size. Retry only the
        // application's own icon, never silently display an unrelated system icon.
        if (!self.owned) self.active = LoadIconW(instance,a.resource(101));
        if (self.active == null) return false;
        self.inactive = muted(self.active,width,height);
        self.data.size = @sizeOf(Notify);
        self.data.hwnd = hwnd;
        self.data.id = 1;
        self.data.flags = nif_message | nif_icon | nif_tip | nif_showtip;
        self.data.callback = message;
        self.data.icon = self.icon(on);
        copy(&self.data.tip,w("Everon"));
        self.added = Shell_NotifyIconW(0,&self.data)!=0;
        if (!self.added) { self.remove(); return false; }
        self.data.version = 4;
        self.data.flags = 0;
        if (Shell_NotifyIconW(4,&self.data)==0) { self.remove(); return false; }
        return true;
    }
    fn icon(self: *Tray, on: bool) H {
        if (on and self.active != null) return self.active;
        return if (self.inactive != null) self.inactive else self.active;
    }
    pub fn remove(self: *Tray) void {
        if (self.added) { self.data.flags = 0; _ = Shell_NotifyIconW(2,&self.data); }
        if (self.inactive != null) _ = DestroyIcon(self.inactive);
        if (self.owned and self.active != null) _ = DestroyIcon(self.active);
        self.* = .{};
    }
    pub fn refresh(self: *Tray, s: cfg.Settings, paused: bool, display: bool) void {
        if (!self.added) return;
        const t = status(s,paused,display);
        var next = self.data;
        @memset(&next.tip,0);
        copy(&next.tip,t.slice());
        next.icon = self.icon(s.enabled);
        next.flags = refreshFlags(&self.data,&next);
        if (next.flags == 0) return;
        if (Shell_NotifyIconW(1,&next)!=0) self.data = next;
    }
    pub fn notify(self: *Tray, lang: l.Language, text: []const u16, warning: bool) void {
        if (!self.added) return;
        copy(&self.data.title,l.get(lang,.ErrorTitle));
        copy(&self.data.info,text);
        self.data.flags = nif_info;
        self.data.info_flags = if (warning) 2 else 1;
        _ = Shell_NotifyIconW(1,&self.data);
    }
    pub fn menu(self: *Tray, s: cfg.Settings, paused: bool, display: bool, dialog: H) u32 {
        const owner = dialog orelse self.data.hwnd orelse return 0;
        const menu_handle = buildMenu(s,paused,display,dialog != null) orelse return 0;
        defer _ = DestroyMenu(menu_handle);
        var point: a.Point = .{ .x=0,.y=0 };
        if (GetCursorPos(&point)==0) return 0;
        _ = SetForegroundWindow(owner);
        const command = TrackPopupMenu(menu_handle,0x182,point.x,point.y,0,owner,null);
        _ = PostMessageW(owner,0,0,0);
        return if (command > 0) @intCast(command) else 0;
    }
};
fn refreshFlags(previous: *const Notify, next: *const Notify) u32 {
    var flags: u32 = 0;
    if (previous.icon != next.icon) flags |= nif_icon;
    if (!std.mem.eql(u16,&previous.tip,&next.tip)) flags |= nif_tip | nif_showtip;
    return flags;
}

fn buildMenu(s: cfg.Settings, paused: bool, display: bool, dialog_open: bool) H {
    const menu_handle = CreatePopupMenu() orelse return null;
    const lang = s.language;
    const t = status(s,paused,display);
    _ = AppendMenuW(menu_handle,1,0,t.slice().ptr);
    _ = AppendMenuW(menu_handle,0x800,0,null);
    _ = AppendMenuW(menu_handle,0,40001,l.get(lang,if (s.enabled) .MenuDisable else .MenuEnable).ptr);
    if (dialog_open) {
        _ = AppendMenuW(menu_handle,0x800,0,null);
        _ = AppendMenuW(menu_handle,0,40004,l.get(lang,.MenuExit).ptr);
        return menu_handle;
    }
    if (CreatePopupMenu()) |sub| {
        const ids = [_]l.StringID{.MenuTimer15,.MenuTimer30,.MenuTimer60,.MenuTimer120};
        for ([_]u32{15,30,60,120},0..) |minutes,i| {
            const selected = s.enabled and s.timer.mode == .duration and s.timer.duration_minutes == minutes;
            _ = AppendMenuW(sub,if (selected) 8 else 0,40005+i,l.get(lang,ids[i]).ptr);
        }
        _ = AppendMenuW(sub,0x800,0,null);
        _ = AppendMenuW(sub,0,40010,l.get(lang,.MenuTimerCustom).ptr);
        _ = AppendMenuW(sub,0,40009,l.get(lang,.MenuTimerUntil).ptr);
        if (AppendMenuW(menu_handle,0x10,@intFromPtr(sub),l.get(lang,.MenuQuickTimer).ptr)==0) _ = DestroyMenu(sub);
    }
    _ = AppendMenuW(menu_handle,0x800,0,null);
    _ = AppendMenuW(menu_handle,0,40002,l.get(lang,.MenuSettings).ptr);
    _ = AppendMenuW(menu_handle,0,40003,l.get(lang,.MenuAbout).ptr);
    _ = AppendMenuW(menu_handle,0x800,0,null);
    _ = AppendMenuW(menu_handle,0,40004,l.get(lang,.MenuExit).ptr);
    return menu_handle;
}

test "tray ABI" {
    try std.testing.expectEqual(@as(usize,976),@sizeOf(Notify));
    try std.testing.expectEqual(@as(usize,124),@sizeOf(BitmapHeader));
    try std.testing.expectEqual(@as(usize,32),@sizeOf(IconInfo));
}

test "tray refresh avoids redundant shell updates and retains independent icon and tooltip changes" {
    const previous: Notify = std.mem.zeroes(Notify);
    var next = previous;
    try std.testing.expectEqual(@as(u32,0),refreshFlags(&previous,&next));
    copy(&next.tip,w("Everon"));
    try std.testing.expectEqual(@as(u32,0x84),refreshFlags(&previous,&next));
    next.icon = @ptrFromInt(0x1000);
    try std.testing.expectEqual(@as(u32,0x86),refreshFlags(&previous,&next));
    @memset(&next.tip,0);
    try std.testing.expectEqual(@as(u32,0x02),refreshFlags(&previous,&next));
}

test "native tray menu has all commands and checks only the selected active duration" {
    var settings: cfg.Settings = .{ .enabled = true, .language = .english, .timer = .{ .mode = .duration, .duration_minutes = 30 } };
    for ([_]bool{true,false}) |active| {
        settings.enabled = active;
        const menu_handle = buildMenu(settings,false,false,false) orelse return error.MenuCreationFailed;
        defer _ = DestroyMenu(menu_handle);
        try std.testing.expectEqual(@as(i32,9),GetMenuItemCount(menu_handle));
        try std.testing.expectEqual(@as(u32,40001),GetMenuItemID(menu_handle,2));
        try std.testing.expectEqual(@as(u32,40002),GetMenuItemID(menu_handle,5));
        try std.testing.expectEqual(@as(u32,40003),GetMenuItemID(menu_handle,6));
        try std.testing.expectEqual(@as(u32,40004),GetMenuItemID(menu_handle,8));
        const sub = GetSubMenu(menu_handle,3) orelse return error.SubmenuCreationFailed;
        try std.testing.expectEqual(@as(i32,7),GetMenuItemCount(sub));
        for (0..4) |i| {
            const id: u32 = @intCast(40005+i);
            try std.testing.expectEqual(id,GetMenuItemID(sub,@intCast(i)));
            const flags = GetMenuState(sub,id,0);
            try std.testing.expect(flags != std.math.maxInt(u32));
            try std.testing.expectEqual(active and i == 1,flags & 8 != 0);
        }
        try std.testing.expectEqual(@as(u32,40010),GetMenuItemID(sub,5));
        try std.testing.expectEqual(@as(u32,40009),GetMenuItemID(sub,6));
    }
}

test "tray tooltip copy preserves termination and does not split a surrogate pair" {
    var tip: [4]u16 = @splat(0);
    copy(&tip,&[_]u16{'A','B',0xd83d,0xde00});
    try std.testing.expectEqualSlices(u16,&[_]u16{'A','B',0,0},&tip);
    copy(&tip,w("abc"));
    try std.testing.expectEqualSlices(u16,&[_]u16{'a','b','c',0},&tip);
}

test "modal tray menu keeps only toggle and exit actions" {
    const settings: cfg.Settings = .{};
    const menu_handle = buildMenu(settings,false,false,true) orelse return error.MenuCreationFailed;
    defer _ = DestroyMenu(menu_handle);
    try std.testing.expectEqual(@as(i32,5),GetMenuItemCount(menu_handle));
    try std.testing.expectEqual(@as(u32,40001),GetMenuItemID(menu_handle,2));
    try std.testing.expectEqual(@as(u32,40004),GetMenuItemID(menu_handle,4));
}
