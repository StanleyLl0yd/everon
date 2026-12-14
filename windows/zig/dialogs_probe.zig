const std = @import("std");
const a = @import("win32.zig");
const dialogs = @import("dialogs.zig");
const cfg = @import("settings.zig");
const tm = @import("timer.zig");
const l = @import("localization.zig");
const H = a.Handle;
const w = a.w;
const Controls = extern struct { size: u32 = 8, flags: u32 = a.ICC_DATE_CLASSES | a.ICC_STANDARD_CLASSES | a.ICC_LINK_CLASS };
const EnumProc = *const fn (H, isize) callconv(.c) i32;
const ThreadProc = *const fn (?*anyopaque) callconv(.c) u32;
extern "kernel32" fn GetModuleHandleW(?a.Wide) callconv(.c) H;
extern "kernel32" fn GetCurrentThreadId() callconv(.c) u32;
extern "kernel32" fn ExitProcess(u32) callconv(.c) noreturn;
extern "kernel32" fn CreateThread(?*anyopaque, usize, ThreadProc, ?*anyopaque, u32, ?*u32) callconv(.c) H;
extern "kernel32" fn WaitForSingleObject(H, u32) callconv(.c) u32;
extern "kernel32" fn CloseHandle(H) callconv(.c) i32;
extern "kernel32" fn Sleep(u32) callconv(.c) void;
extern "kernel32" fn GetStdHandle(u32) callconv(.c) H;
extern "kernel32" fn WriteFile(H, [*]const u8, u32, *u32, ?*anyopaque) callconv(.c) i32;
extern "comctl32" fn InitCommonControlsEx(*const Controls) callconv(.c) i32;
extern "user32" fn EnumThreadWindows(u32, EnumProc, isize) callconv(.c) i32;
extern "user32" fn IsWindowVisible(H) callconv(.c) i32;
extern "user32" fn GetWindow(H, u32) callconv(.c) H;
extern "user32" fn GetClassNameW(H, [*]u16, i32) callconv(.c) i32;
extern "user32" fn GetDlgItemTextW(H, i32, [*]u16, i32) callconv(.c) u32;
extern "user32" fn GetWindowTextW(H, [*]u16, i32) callconv(.c) i32;
extern "user32" fn IsWindowEnabled(H) callconv(.c) i32;
extern "user32" fn IsWindow(H) callconv(.c) i32;
extern "user32" fn PostMessageW(H, u32, usize, isize) callconv(.c) i32;

const Case = enum { duration_cancel, duration_min, duration_max, duration_low_invalid, duration_high_invalid, until_cancel, until_accept, about };
const Search = struct { control: i32, owner: H = null, result: H = null };
const LinkItem = extern struct {
    mask: u32 = 0xb,
    index: i32 = 0,
    state: u32 = 0,
    state_mask: u32 = 2,
    id: [48]u16 = @splat(0),
    url: [2084]u16 = @splat(0),
};
comptime {
    if (@sizeOf(LinkItem) != 4280) @compileError("Unexpected LITEM layout");
}
var scenario: Case = .duration_cancel;
var language: l.Language = .english;
var stage: u8 = 0;
var deadline: u64 = 0;
var observed_warning: bool = false;
var gui_thread: u32 = 0;
var primary: H = null;
var warning_window: H = null;

fn classEquals(hwnd: H, expected: []const u16) bool {
    var buf: [64]u16 = undefined;
    const n = GetClassNameW(hwnd, &buf, buf.len);
    return n > 0 and std.mem.eql(u16, buf[0..@intCast(n)], expected);
}
fn findProc(hwnd: H, lp: isize) callconv(.c) i32 {
    const search: *Search = @ptrFromInt(@as(usize, @bitCast(lp)));
    if (IsWindowVisible(hwnd) == 0 or !classEquals(hwnd, w("#32770")) or a.GetDlgItem(hwnd, search.control) == null) return 1;
    if (search.owner != null and GetWindow(hwnd, 4) != search.owner) return 1;
    search.result = hwnd;
    return 0;
}
fn find(control: i32, owner: H) H {
    var search: Search = .{ .control = control, .owner = owner };
    _ = EnumThreadWindows(gui_thread, findProc, a.param(&search));
    return search.result;
}
fn textEquals(hwnd: H, id: i32, expected: []const u16) bool {
    var buf: [256]u16 = undefined;
    const n = GetDlgItemTextW(hwnd, id, &buf, buf.len);
    return std.mem.eql(u16, buf[0..n], expected);
}
fn titleEquals(hwnd: H, expected: []const u16) bool {
    var buf: [256]u16 = undefined;
    const n = GetWindowTextW(hwnd, &buf, buf.len);
    return n > 0 and std.mem.eql(u16, buf[0..@intCast(n)], expected);
}
fn log(comptime format: []const u8, args: anytype) void {
    var buffer: [512]u8 = undefined;
    const message = std.fmt.bufPrint(&buffer, format, args) catch return;
    var written: u32 = 0;
    _ = WriteFile(GetStdHandle(@bitCast(@as(i32, -12))), message.ptr, @intCast(message.len), &written, null);
}
fn describe(hwnd: H, _: isize) callconv(.c) i32 {
    var class: [64]u16 = undefined;
    const length = GetClassNameW(hwnd, &class, class.len);
    log("window=0x{x} owner=0x{x} visible={d} enabled={d} class32770={d} expectedWarningTitle={d} IDOK=0x{x} IDCANCEL=0x{x} duration=0x{x}\n", .{
        @intFromPtr(hwnd),                                                                      @intFromPtr(GetWindow(hwnd, 4)),                                           IsWindowVisible(hwnd),              IsWindowEnabled(hwnd),
        @intFromBool(length > 0 and std.mem.eql(u16, class[0..@intCast(length)], w("#32770"))), @intFromBool(titleEquals(hwnd, l.get(language, .ErrorInvalidTimerTitle))), @intFromPtr(a.GetDlgItem(hwnd, 1)), @intFromPtr(a.GetDlgItem(hwnd, 2)),
        @intFromPtr(a.GetDlgItem(hwnd, a.IDC_QUICK_DURATION_EDIT)),
    });
    return 1;
}
fn require(ok: bool, code: u32) void {
    if (!ok) {
        log("dialog probe failure: {s} language={s} stage={d} code={d} primary=0x{x} warning=0x{x}\n", .{
            @tagName(scenario), @tagName(language), stage, code, @intFromPtr(primary), @intFromPtr(warning_window),
        });
        if (gui_thread != 0) _ = EnumThreadWindows(gui_thread, describe, 0);
        ExitProcess(code);
    }
}
fn command(hwnd: H, id: usize) void {
    require(PostMessageW(hwnd, a.WM_COMMAND, id, 0) != 0, 80);
}
fn setMinutes(hwnd: H, minutes: u32) void {
    require(a.SetDlgItemInt(hwnd, a.IDC_QUICK_DURATION_EDIT, minutes, 0) != 0, 81);
    var valid: i32 = 0;
    require(a.GetDlgItemInt(hwnd, a.IDC_QUICK_DURATION_EDIT, &valid, 0) == minutes and valid != 0, 89);
}
fn checkAbout(hwnd: H) void {
    require(titleEquals(hwnd, l.get(language, .AboutTitle)), 79);
    require(textEquals(hwnd, a.IDC_ABOUT_VERSION, l.get(language, .AboutVersion)), 82);
    require(textEquals(hwnd, a.IDC_ABOUT_TAGLINE, l.get(language, .AboutTagline)), 83);
    require(textEquals(hwnd, a.IDC_ABOUT_AUTHOR, w("Stanley Lloyd")), 84);
    require(textEquals(hwnd, a.IDC_ABOUT_LICENSE, l.get(language, .AboutLicense)), 85);
    for ([_]i32{ a.IDC_ABOUT_LINK, a.IDC_ABOUT_PRIVACY }) |id| {
        const control = a.GetDlgItem(hwnd, id);
        require(control != null and classEquals(control, w("SysLink")), 86);
        require((a.GetWindowLongPtrW(control, a.GWL_STYLE) & a.WS_TABSTOP) != 0, 87);
        var item: LinkItem = .{};
        require(a.SendMessageW(control, a.LM_GETITEM, 0, a.param(&item)) != 0, 70);
        const expected = if (id == a.IDC_ABOUT_LINK) w("https://stanleyll0yd.github.io/apps/everon/") else w("https://stanleyll0yd.github.io/apps/everon/privacy/");
        const end = std.mem.indexOfScalar(u16, &item.url, 0) orelse ExitProcess(71);
        require(std.mem.eql(u16, item.url[0..end], expected) and (item.state & 2) != 0, 72);
    }
    require(textEquals(hwnd, 1, l.get(language, .ButtonOK)), 88);
}
fn drive() void {
    const control: i32 = switch (scenario) {
        .about => a.IDC_ABOUT_VERSION,
        .until_cancel, .until_accept => a.IDC_QUICK_UNTIL_TIME,
        else => a.IDC_QUICK_DURATION_EDIT,
    };
    if (stage == 0) {
        const hwnd = find(control, null) orelse return;
        primary = hwnd;
        // Repeated initialization must not replace the live dialog state.
        _ = a.SendMessageW(hwnd, a.WM_INITDIALOG, 0, 1);
        switch (scenario) {
            .about => {
                checkAbout(hwnd);
                stage = 3;
                command(hwnd, 1);
            },
            .until_cancel, .until_accept => {
                require(titleEquals(hwnd, l.get(language, .QuickUntilTitle)), 73);
                require(textEquals(hwnd, a.IDC_QUICK_UNTIL_LABEL, l.get(language, .QuickUntilLabel)), 91);
                const picker = a.GetDlgItem(hwnd, a.IDC_QUICK_UNTIL_TIME);
                require(classEquals(picker, w("SysDateTimePick32")), 92);
                var time = tm.localNow();
                time.hour = 12;
                time.minute = 34;
                time.second = 0;
                time.milliseconds = 0;
                require(a.SendMessageW(picker, a.DTM_SETSYSTEMTIME, 0, a.param(&time)) != 0, 93);
                stage = 3;
                command(hwnd, if (scenario == .until_cancel) 2 else 1);
            },
            else => {
                require(titleEquals(hwnd, l.get(language, .QuickDurationTitle)), 74);
                require(textEquals(hwnd, a.IDC_QUICK_DURATION_LABEL, l.get(language, .QuickDurationLabel)), 94);
                var valid: i32 = 0;
                require(a.GetDlgItemInt(hwnd, a.IDC_QUICK_DURATION_EDIT, &valid, 0) == 30 and valid != 0, 95);
                const minutes: u32 = switch (scenario) {
                    .duration_min => 5,
                    .duration_max => 1440,
                    .duration_low_invalid => 4,
                    .duration_high_invalid => 1441,
                    else => 47,
                };
                setMinutes(hwnd, minutes);
                stage = if (scenario == .duration_low_invalid or scenario == .duration_high_invalid) 1 else 3;
                command(hwnd, if (scenario == .duration_cancel) 2 else 1);
            },
        }
    } else if (stage == 1) {
        const hwnd = primary orelse ExitProcess(76);
        require(IsWindow(hwnd) != 0, 76);
        const warning = find(1, hwnd) orelse find(2, hwnd) orelse return;
        require(warning != hwnd and IsWindowEnabled(hwnd) == 0, 77);
        require(titleEquals(warning, l.get(language, .ErrorInvalidTimerTitle)), 75);
        // A single-button MessageBox can expose IDCANCEL instead of IDOK.
        const button_id: i32 = if (a.GetDlgItem(warning, 1) != null) 1 else 2;
        const button = a.GetDlgItem(warning, button_id);
        require(button != null and classEquals(button, w("Button")) and IsWindowVisible(button) != 0 and IsWindowEnabled(button) != 0, 78);
        warning_window = warning;
        observed_warning = true;
        stage = 2;
        require(PostMessageW(warning, a.WM_COMMAND, @intCast(button_id), @bitCast(@intFromPtr(button))) != 0, 80);
    } else if (stage == 2) {
        const hwnd = primary orelse ExitProcess(76);
        require(IsWindow(hwnd) != 0, 76);
        if (IsWindow(warning_window) != 0 or IsWindowEnabled(hwnd) == 0) return;
        setMinutes(hwnd, 47);
        stage = 3;
        command(hwnd, 1);
    }
}
fn worker(_: ?*anyopaque) callconv(.c) u32 {
    while (stage != 3) {
        const offset: u32 = if (scenario == .about)
            32 + @as(u32, @backingInt(language)) * 4
        else
            @as(u32, @backingInt(scenario)) * 4;
        require(tm.tickNow() < deadline, 100 + offset + @as(u32, stage));
        drive();
        if (stage != 3) Sleep(50);
    }
    return 0;
}
fn start(which: Case, lang: l.Language) H {
    scenario = which;
    language = lang;
    stage = 0;
    observed_warning = false;
    primary = null;
    warning_window = null;
    gui_thread = GetCurrentThreadId();
    deadline = tm.tickNow() + 10000;
    return CreateThread(null, 0, worker, null, 0, null) orelse ExitProcess(96);
}
fn stop(thread: H) void {
    require(WaitForSingleObject(thread, 15000) == 0, 97);
    require(CloseHandle(thread) != 0, 99);
    require(stage == 3, 98);
    log("dialog probe PASS: {s} language={s}\n", .{ @tagName(scenario), @tagName(language) });
}
pub fn main() u8 {
    if (InitCommonControlsEx(&.{}) == 0) return 1;
    const instance = GetModuleHandleW(null) orelse return 2;
    for ([_]Case{ .duration_cancel, .duration_min, .duration_max, .duration_low_invalid, .duration_high_invalid, .until_cancel, .until_accept }) |which| {
        var settings: cfg.Settings = .{};
        settings.language = .english;
        settings.timer.mode = .duration;
        settings.timer.duration_minutes = 30;
        const timer = start(which, .english);
        const accepted = dialogs.quick(instance, null, &settings, which == .until_cancel or which == .until_accept);
        stop(timer);
        switch (which) {
            .duration_cancel, .until_cancel => {
                if (accepted or settings.timer.mode != .duration or settings.timer.duration_minutes != 30) return 3;
            },
            .duration_min, .duration_max, .duration_low_invalid, .duration_high_invalid => {
                const expected: u32 = switch (which) {
                    .duration_min => 5,
                    .duration_max => 1440,
                    else => 47,
                };
                if (!accepted or settings.timer.mode != .duration or settings.timer.duration_minutes != expected) return 4;
                if ((which == .duration_low_invalid or which == .duration_high_invalid) and !observed_warning) return 5;
            },
            .until_accept => {
                if (!accepted or settings.timer.mode != .until_time or settings.timer.until_time.hour != 12 or settings.timer.until_time.minute != 34) return 6;
            },
            else => unreachable,
        }
    }
    for (std.enums.values(l.Language)) |lang| {
        const timer = start(.about, lang);
        dialogs.about(instance, null, lang);
        stop(timer);
    }
    return 0;
}
