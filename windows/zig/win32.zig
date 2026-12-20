const std = @import("std");
pub const w = std.unicode.utf8ToUtf16LeStringLiteral;
pub const WM_DESTROY = 0x2;
pub const WM_CLOSE = 0x10;
pub const WM_QUERYENDSESSION = 0x11;
pub const WM_ENDSESSION = 0x16;
pub const WM_TIMECHANGE = 0x1e;
pub const WM_NOTIFY = 0x4e;
pub const WM_CONTEXTMENU = 0x7b;
pub const WM_SETICON = 0x80;
pub const WM_INITDIALOG = 0x110;
pub const WM_COMMAND = 0x111;
pub const WM_TIMER = 0x113;
pub const WM_POWERBROADCAST = 0x218;
pub const WM_HOTKEY = 0x312;
pub const WM_APP = 0x8000;
pub const MOD_NOREPEAT = 0x4000;
pub const TPM_RIGHTBUTTON = 0x2;
pub const TPM_NONOTIFY = 0x80;
pub const TPM_RETURNCMD = 0x100;
pub const MF_STRING = 0x0;
pub const MF_GRAYED = 0x1;
pub const MF_CHECKED = 0x8;
pub const MF_POPUP = 0x10;
pub const MF_SEPARATOR = 0x800;
pub const CB_ADDSTRING = 0x143;
pub const CB_GETCURSEL = 0x147;
pub const CB_RESETCONTENT = 0x14b;
pub const CB_SETCURSEL = 0x14e;
pub const DTM_GETSYSTEMTIME = 0x1001;
pub const DTM_SETSYSTEMTIME = 0x1002;
pub const DTM_SETFORMATW = 0x1032;
pub const CBN_SELCHANGE = 0x1;
pub const MB_ICONWARNING = 0x30;
pub const MB_ICONINFORMATION = 0x40;
pub const IMAGE_ICON = 0x1;
pub const LR_SHARED = 0x8000;
pub const SM_CXICON = 0xb;
pub const SM_CYICON = 0xc;
pub const SM_CXSMICON = 0x31;
pub const SM_CYSMICON = 0x32;
pub const SWP_NOSIZE = 0x1;
pub const SWP_NOZORDER = 0x4;
pub const SWP_NOACTIVATE = 0x10;
pub const MONITOR_DEFAULTTONEAREST = 0x2;
pub const GWL_STYLE = -16;
pub const WS_TABSTOP = 0x10000;
pub const LM_GETITEM = 0x703;
pub const IDOK = 0x1;
pub const IDCANCEL = 0x2;
pub const WM_USER = 0x400;
pub const ICC_DATE_CLASSES = 0x100;
pub const ICC_STANDARD_CLASSES = 0x4000;
pub const ICC_LINK_CLASS = 0x8000;
pub const TDM_CLICK_BUTTON = 0x466;
pub const TDM_SET_PROGRESS_BAR_MARQUEE = 0x46b;
pub const TDM_ENABLE_BUTTON = 0x46f;
pub const TDN_CREATED = 0x0;
pub const TDN_BUTTON_CLICKED = 0x2;
pub const TDN_TIMER = 0x4;
pub const TDF_SHOW_MARQUEE_PROGRESS_BAR = 0x400;
pub const TDF_CALLBACK_TIMER = 0x800;
pub const TDF_POSITION_RELATIVE_TO_WINDOW = 0x1000;
pub const TDCBF_OK_BUTTON = 0x1;
pub const TDCBF_CANCEL_BUTTON = 0x8;
pub const MB_YESNO = 0x4;
pub const MB_ICONQUESTION = 0x20;
pub const MB_DEFBUTTON2 = 0x100;
pub const IDYES = 0x6;
pub const WS_OVERLAPPEDWINDOW = 0xcf0000;
pub const INFINITE = 0xffffffff;
pub const PBT_APMRESUMESUSPEND = 0x7;
pub const PBT_APMPOWERSTATUSCHANGE = 0xa;
pub const PBT_APMRESUMEAUTOMATIC = 0x12;
pub const PBT_POWERSETTINGCHANGE = 0x8013;
pub const NIN_SELECT = 0x400;
pub const NIN_KEYSELECT = 0x401;
pub const PRIMARY_LANG_ID_MASK = 0x3ff;
pub const LANG_RUSSIAN = 0x19;
pub const LANG_FRENCH = 0xc;
pub const LANG_GERMAN = 0x7;
pub const LANG_ITALIAN = 0x10;
pub const LANG_SPANISH = 0xa;
pub const ERROR_ALREADY_EXISTS = 0xb7;
pub const DEVICE_NOTIFY_WINDOW_HANDLE = 0x0;
pub const SW_SHOWNORMAL = 0x1;

pub const IDI_EVERON = 101;
pub const IDD_SETTINGS = 102;
pub const IDD_ABOUT = 103;
pub const IDD_QUICK_DURATION = 104;
pub const IDD_QUICK_UNTIL = 105;
pub const IDI_EVERON_TRAY = 106;
pub const IDI_EVERON_TRAY_OFF = 107;
pub const IDC_STATIC = -1;
pub const IDC_LANGUAGE_LABEL = 1000;
pub const IDC_PERIOD_EDIT = 1001;
pub const IDC_KEY_COMBO = 1002;
pub const IDC_KEEPDISPLAY_CHECK = 1003;
pub const IDC_AUTOSTART_CHECK = 1004;
pub const IDC_LANGUAGE_COMBO = 1005;
pub const IDC_HOTKEY_COMBO = 1007;
pub const IDC_GENERAL_GROUP = 1008;
pub const IDC_HOTKEYS_GROUP = 1009;
pub const IDC_PERIOD_LABEL = 1010;
pub const IDC_PERIOD_SECONDS_LABEL = 1011;
pub const IDC_KEYPRESS_LABEL = 1012;
pub const IDC_HOTKEY_LABEL = 1013;
pub const IDC_TIMER_GROUP = 1014;
pub const IDC_TIMER_INDEFINITE = 1015;
pub const IDC_TIMER_DURATION = 1016;
pub const IDC_TIMER_DURATION_EDIT = 1017;
pub const IDC_TIMER_DURATION_LABEL = 1018;
pub const IDC_TIMER_UNTIL = 1019;
pub const IDC_TIMER_UNTIL_TIME = 1020;
pub const IDC_NOTIFY_TOGGLE_CHECK = 1021;
pub const IDC_ABOUT_VERSION = 1022;
pub const IDC_ABOUT_TAGLINE = 1023;
pub const IDC_ABOUT_AUTHOR = 1024;
pub const IDC_ABOUT_LICENSE = 1025;
pub const IDC_ABOUT_LINK = 1026;
pub const IDC_TIMER_UNTIL_HINT = 1027;
pub const IDC_RESPECT_BATTERY_SAVER = 1028;
pub const IDC_ALLOW_DISPLAY_BATTERY = 1029;
pub const IDC_QUICK_DURATION_LABEL = 1030;
pub const IDC_QUICK_DURATION_EDIT = 1031;
pub const IDC_QUICK_UNTIL_LABEL = 1032;
pub const IDC_QUICK_UNTIL_TIME = 1033;
pub const IDC_QUICK_UNTIL_HINT = 1034;
pub const IDC_ABOUT_PRIVACY = 1035;
pub const IDC_AUTOUPDATE_CHECK = 1036;
pub const IDC_UPDATE_LAST = 1037;
pub const IDC_UPDATE_NEXT = 1038;
pub const IDM_TOGGLE = 40001;
pub const IDM_SETTINGS = 40002;
pub const IDM_ABOUT = 40003;
pub const IDM_EXIT = 40004;
pub const IDM_TIMER_15 = 40005;
pub const IDM_TIMER_30 = 40006;
pub const IDM_TIMER_60 = 40007;
pub const IDM_TIMER_120 = 40008;
pub const IDM_TIMER_UNTIL = 40009;
pub const IDM_TIMER_CUSTOM = 40010;
pub const IDM_CHECK_UPDATES = 40011;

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
pub fn param(p: anytype) isize {
    return @bitCast(@intFromPtr(p));
}
pub fn resource(id: u16) ResourceName {
    return @ptrFromInt(id);
}
pub fn low(v: usize) u16 {
    return @truncate(v);
}
pub fn high(v: usize) u16 {
    return @truncate(v >> 16);
}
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
    pub fn slice(self: *const Text) [:0]const u16 {
        return self.data[0..self.len :0];
    }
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
    if (GetMonitorInfoW(MonitorFromWindow(if (parent != null) parent else hwnd, MONITOR_DEFAULTTONEAREST), &mi) == 0) return;
    const x = centerAxis(mi.work.left, mi.work.right, r.right - r.left);
    const y = centerAxis(mi.work.top, mi.work.bottom, r.bottom - r.top);
    _ = SetWindowPos(hwnd, null, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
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
    try std.testing.expectEqual(@as(i32, 350), centerAxis(0, 1000, 300));
    try std.testing.expectEqual(@as(i32, 0), centerAxis(0, 1000, 1200));
    try std.testing.expectEqual(@as(i32, -1300), centerAxis(-1600, 0, 1000));
    try std.testing.expectEqual(@as(i32, -1600), centerAxis(-1600, 0, 1800));
}

test "Win32 integer resources retain odd and even identifiers without alignment checks" {
    for ([_]u16{ 1, 101, 102, 103, 104, 105, 32512, 65535 }) |id| {
        try std.testing.expectEqual(@as(usize, id), @intFromPtr(resource(id)));
    }
}

comptime {
    if ((TPM_RIGHTBUTTON | TPM_NONOTIFY | TPM_RETURNCMD) != 0x182 or
        (SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) != 0x15 or
        MOD_NOREPEAT != 0x4000 or MF_SEPARATOR != 0x800 or
        WM_TIMER != 0x113 or WM_POWERBROADCAST != 0x218 or WM_TIMECHANGE != 0x1e or
        DTM_SETFORMATW != 0x1032 or DTM_SETSYSTEMTIME != 0x1002 or DTM_GETSYSTEMTIME != 0x1001 or
        (ICC_DATE_CLASSES | ICC_STANDARD_CLASSES | ICC_LINK_CLASS) != 0xc100 or
        (TDF_POSITION_RELATIVE_TO_WINDOW | TDF_CALLBACK_TIMER | TDF_SHOW_MARQUEE_PROGRESS_BAR) != 0x1c00 or
        (MB_DEFBUTTON2 | MB_ICONQUESTION | MB_YESNO) != 0x124 or
        (MB_DEFBUTTON2 | MB_ICONWARNING | MB_YESNO) != 0x134 or
        TDM_CLICK_BUTTON != WM_USER + 102 or TDM_SET_PROGRESS_BAR_MARQUEE != WM_USER + 107 or TDM_ENABLE_BUTTON != WM_USER + 111 or
        WS_OVERLAPPEDWINDOW != 0xcf0000 or INFINITE != 0xffffffff or
        PBT_POWERSETTINGCHANGE != 0x8013 or NIN_SELECT != 0x400 or NIN_KEYSELECT != 0x401 or PRIMARY_LANG_ID_MASK != 0x3ff)
        @compileError("Unexpected Win32 constants");
}
