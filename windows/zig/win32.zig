const std = @import("std");
pub const w = std.unicode.utf8ToUtf16LeStringLiteral;
pub const Handle = ?*anyopaque;
pub const Wide = [*:0]const u16;
// MAKEINTRESOURCEW encodes a 16-bit ID as a pointer, not a string.
// Never dereference it or assume UTF-16 alignment.
pub const ResourceName = *const anyopaque;
pub const Point = extern struct { x: i32, y: i32 };
pub const Rect = extern struct { left: i32, top: i32, right: i32, bottom: i32 };
pub const Guid = extern struct { a: u32, b: u16, c: u16, d: [8]u8 };
pub const NMHDR = extern struct { hwnd: Handle, id: usize, code: u32 };
pub const Proc = *const fn (Handle, u32, usize, isize) callconv(.c) isize;
pub fn param(p: anytype) isize { return @bitCast(@intFromPtr(p)); }
pub fn resource(id: u16) ResourceName { return @ptrFromInt(id); }
pub fn low(v: usize) u16 { return @truncate(v); }
pub fn high(v: usize) u16 { return @truncate(v >> 16); }
pub const Text = struct {
    data: [512]u16 = @splat(0),
    len: usize = 0,
    pub fn add(self: *Text, value: []const u16) void {
        const n = @min(value.len, self.data.len - self.len - 1);
        @memcpy(self.data[self.len..][0..n], value[0..n]);
        self.len += n;
        self.data[self.len] = 0;
    }
    pub fn number(self: *Text, value: u32, width: u8) void {
        var b: [10]u16 = undefined;
        var n = value;
        var i: usize = b.len;
        while (true) {
            i -= 1;
            b[i] = @as(u16, @intCast(n % 10)) + '0';
            n /= 10;
            if (n == 0 and b.len - i >= width) break;
            if (i == 0) break;
        }
        self.add(b[i..]);
    }
    pub fn slice(self: *const Text) [:0]const u16 { return self.data[0..self.len :0]; }
};
pub extern "user32" fn DialogBoxParamW(Handle, ResourceName, Handle, Proc, isize) callconv(.c) isize;
pub extern "user32" fn EndDialog(Handle, isize) callconv(.c) i32;
pub extern "user32" fn SetWindowTextW(Handle, Wide) callconv(.c) i32;
pub extern "user32" fn SetDlgItemTextW(Handle, i32, Wide) callconv(.c) i32;
pub extern "user32" fn SetDlgItemInt(Handle, i32, u32, i32) callconv(.c) i32;
pub extern "user32" fn GetDlgItemInt(Handle, i32, *i32, i32) callconv(.c) u32;
pub extern "user32" fn GetDlgItem(Handle, i32) callconv(.c) Handle;
pub extern "user32" fn CheckDlgButton(Handle, i32, u32) callconv(.c) i32;
pub extern "user32" fn IsDlgButtonChecked(Handle, i32) callconv(.c) u32;
pub extern "user32" fn CheckRadioButton(Handle, i32, i32, i32) callconv(.c) i32;
pub extern "user32" fn EnableWindow(Handle, i32) callconv(.c) i32;
pub extern "user32" fn SetFocus(Handle) callconv(.c) Handle;
pub extern "user32" fn SendMessageW(Handle, u32, usize, isize) callconv(.c) isize;
pub extern "user32" fn SetWindowLongPtrW(Handle, i32, isize) callconv(.c) isize;
pub extern "user32" fn GetWindowLongPtrW(Handle, i32) callconv(.c) isize;
pub extern "user32" fn MessageBoxW(Handle, Wide, Wide, u32) callconv(.c) i32;
pub extern "user32" fn GetWindowRect(Handle, *Rect) callconv(.c) i32;
pub extern "user32" fn MonitorFromWindow(Handle, u32) callconv(.c) Handle;
const MonitorInfo = extern struct { size: u32, monitor: Rect, work: Rect, flags: u32 };
extern "user32" fn GetMonitorInfoW(Handle, *MonitorInfo) callconv(.c) i32;
extern "user32" fn SetWindowPos(Handle, Handle, i32, i32, i32, i32, u32) callconv(.c) i32;
pub extern "shell32" fn ShellExecuteW(Handle, Wide, Wide, ?Wide, ?Wide, i32) callconv(.c) Handle;
fn centerAxis(start: i32, end: i32, size: i32) i32 {
    const centered = start + @divTrunc(end - start - size, 2);
    return @max(start, @min(centered, end - size));
}

pub fn center(hwnd: Handle, parent: Handle) void {
    var r: Rect = undefined;
    if (GetWindowRect(hwnd, &r) == 0) return;
    var mi: MonitorInfo = undefined;
    mi.size = @sizeOf(MonitorInfo);
    if (GetMonitorInfoW(MonitorFromWindow(if (parent != null) parent else hwnd, 2), &mi) == 0) return;
    const x = centerAxis(mi.work.left, mi.work.right, r.right - r.left);
    const y = centerAxis(mi.work.top, mi.work.bottom, r.bottom - r.top);
    _ = SetWindowPos(hwnd, null, x, y, 0, 0, 0x15);
}
test "Win64 ABI and bounded text" {
    try std.testing.expectEqual(@as(usize, 24), @sizeOf(NMHDR));
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(Guid));
    var t: Text = .{};
    t.add(w("F"));
    t.number(15, 2);
    t.add(w("/"));
    t.number(5, 2);
    try std.testing.expectEqualSlices(u16, w("F15/05"), t.slice());
}

test "dialog centering clamps oversized windows to the monitor work area" {
    try std.testing.expectEqual(@as(i32, 350), centerAxis(0,1000,300));
    try std.testing.expectEqual(@as(i32, 0), centerAxis(0,1000,1200));
    try std.testing.expectEqual(@as(i32, -1300), centerAxis(-1600,0,1000));
    try std.testing.expectEqual(@as(i32, -1600), centerAxis(-1600,0,1800));
}

test "Win32 integer resources retain odd and even identifiers without alignment checks" {
    for ([_]u16{1,101,102,103,104,105,32512,65535}) |id| {
        try std.testing.expectEqual(@as(usize,id), @intFromPtr(resource(id)));
    }
}
