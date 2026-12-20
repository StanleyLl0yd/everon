const std = @import("std");
const timers = @import("timer.zig");
const power = @import("power.zig");
const loc = @import("localization.zig");
const Hotkey = @import("hotkey.zig").Hotkey;
const w = std.unicode.utf8ToUtf16LeStringLiteral;

pub const path = w("Software\\Everon");
const run_path = w("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const app_name = w("Everon");
const HKEY = ?*anyopaque;
const hkcu: HKEY = @ptrFromInt(0xffffffff80000001);
const key_read: u32 = 0x20019;
const key_write: u32 = 0x20006;
const rrf_dword: u32 = 0x10;
const rrf_qword: u32 = 0x40;
const rrf_binary: u32 = 8;
const rrf_string: u32 = 0x10000006;
const reg_dword: u32 = 4;
const reg_qword: u32 = 11;
const reg_binary: u32 = 3;
const reg_string: u32 = 1;
const reg_expand_string: u32 = 2;

extern "advapi32" fn RegOpenKeyExW(HKEY, [*:0]const u16, u32, u32, *HKEY) callconv(.c) i32;
extern "advapi32" fn RegCreateKeyExW(HKEY, [*:0]const u16, u32, ?[*:0]u16, u32, u32, ?*anyopaque, *HKEY, ?*u32) callconv(.c) i32;
extern "advapi32" fn RegCloseKey(HKEY) callconv(.c) i32;
extern "advapi32" fn RegGetValueW(HKEY, ?[*:0]const u16, [*:0]const u16, u32, ?*u32, ?*anyopaque, *u32) callconv(.c) i32;
extern "advapi32" fn RegSetKeyValueW(HKEY, ?[*:0]const u16, [*:0]const u16, u32, ?*const anyopaque, u32) callconv(.c) i32;
extern "advapi32" fn RegDeleteValueW(HKEY, [*:0]const u16) callconv(.c) i32;
extern "advapi32" fn RegDeleteTreeW(HKEY, [*:0]const u16) callconv(.c) i32;
extern "kernel32" fn GetModuleFileNameW(?*anyopaque, [*]u16, u32) callconv(.c) u32;
extern "kernel32" fn ExpandEnvironmentStringsW([*:0]const u16, ?[*]u16, u32) callconv(.c) u32;
extern "kernel32" fn CompareStringOrdinal([*]const u16, i32, [*]const u16, i32, i32) callconv(.c) i32;
extern "kernel32" fn GetCurrentProcessId() callconv(.c) u32;

fn open(key_path: [*:0]const u16) HKEY {
    var key: HKEY = null;
    if (RegOpenKeyExW(hkcu, key_path, 0, key_read, &key) != 0) return null;
    return key;
}

fn create(key_path: [*:0]const u16) HKEY {
    var key: HKEY = null;
    if (RegCreateKeyExW(hkcu, key_path, 0, null, 0, key_write, null, &key, null) != 0) return null;
    return key;
}

fn read(comptime T: type, key: HKEY, name: [*:0]const u16, flags: u32) ?T {
    var value: T = undefined;
    var size: u32 = @sizeOf(T);
    if (RegGetValueW(key, null, name, flags, null, &value, &size) != 0 or size != @sizeOf(T)) return null;
    return value;
}

fn valuePresent(key: HKEY, name: [*:0]const u16) bool {
    var size: u32 = 0;
    return RegGetValueW(key, null, name, 0xffff, null, null, &size) != 2;
}

fn readBool(key: HKEY, name: [*:0]const u16, default: bool) bool {
    return if (read(u32, key, name, rrf_dword)) |value| value != 0 else default;
}

fn readString(key: HKEY, name: [*:0]const u16, buffer: []u16, kind: ?*u32) ?[:0]const u16 {
    if (buffer.len < 2) return null;
    var bytes: u32 = @intCast((buffer.len - 1) * 2);
    if (RegGetValueW(key, null, name, rrf_string, kind, buffer.ptr, &bytes) != 0) return null;
    if (bytes % 2 != 0 or bytes > (buffer.len - 1) * 2) return null;
    const count = bytes / 2;
    buffer[count] = 0;
    const end = std.mem.indexOfScalar(u16, buffer[0..count], 0) orelse count;
    return buffer[0..end :0];
}

fn write(key: HKEY, name: [*:0]const u16, kind: u32, value: anytype) bool {
    return RegSetKeyValueW(key, null, name, kind, &value, @sizeOf(@TypeOf(value))) == 0;
}

fn writeProfileValue(key: HKEY, name: [*:0]const u16, comptime kind: u32, value: anytype) bool {
    if (kind == reg_string) return writeString(key, name, value);
    return write(key, name, kind, value);
}

fn writeString(key: HKEY, name: [*:0]const u16, value: [:0]const u16) bool {
    return RegSetKeyValueW(key, null, name, reg_string, value.ptr, @intCast((value.len + 1) * 2)) == 0;
}

pub const AutoStartStatus = enum { absent, registered, different_path, unavailable, unsupported };
pub const AutoStartWrite = enum { ok, failed, path_too_long };

pub const Settings = struct {
    period_sec: u32 = 59,
    virtual_key: u16 = 0,
    keep_display: bool = false,
    respect_battery_saver: bool = false,
    allow_display_on_battery: bool = true,
    notify_toggle: bool = false,
    auto_update: bool = true,
    auto_start: bool = false,
    auto_start_status: AutoStartStatus = .absent,
    enabled: bool = true,
    language: loc.Language = .english,
    hotkey: Hotkey = .{},
    timer: timers.Timer = .{},
    dirty: bool = true,

    pub fn defaults() Settings {
        return .{ .language = loc.detect(), .timer = .{ .until_time = timers.localNow() } };
    }

    pub fn load(key_path: [*:0]const u16) Settings {
        var self = defaults();
        self.dirty = false;
        const key = open(key_path) orelse return self;
        defer _ = RegCloseKey(key);

        if (read(u32, key, w("PeriodSec"), rrf_dword)) |value| {
            if (validPeriod(value)) self.period_sec = value;
        }
        if (read(u32, key, w("VkKey"), rrf_dword)) |value| {
            if (power.validKey(value)) self.virtual_key = @intCast(value);
        }
        self.keep_display = readBool(key, w("KeepDisplayOn"), self.keep_display);
        self.respect_battery_saver = readBool(key, w("RespectBatterySaver"), self.respect_battery_saver);
        self.allow_display_on_battery = readBool(key, w("AllowDisplayOnBattery"), self.allow_display_on_battery);
        self.notify_toggle = readBool(key, w("ShowToggleNotifications"), self.notify_toggle);
        self.auto_update = readBool(key, w("AutoUpdateCheck"), self.auto_update);
        const enabled = read(u32, key, w("Enabled"), rrf_dword);
        if (enabled) |value| self.enabled = value != 0;
        var buffer: [65]u16 = undefined;
        if (readString(key, w("Language"), &buffer, null)) |value| self.language = loc.parse(value);
        if (readString(key, w("Hotkey"), &buffer, null)) |value| {
            self.hotkey = Hotkey.parse(value);
            if (self.hotkey.enabled and !self.hotkey.valid()) self.hotkey = .{};
        }

        const mode = read(u32, key, w("TimerMode"), rrf_dword);
        const duration = read(u32, key, w("TimerDuration"), rrf_dword);
        const until = read(timers.SystemTime, key, w("TimerUntilTime"), rrf_binary);
        const end = read(u64, key, w("TimerEndUtc"), rrf_qword);
        if (mode) |value| self.timer.mode = @fromBackingInt(value);
        if (duration) |value| self.timer.duration_minutes = value;
        if (until) |value| self.timer.until_time = value;
        if (end) |value| self.timer.end_utc = value;

        // Preserve pre-timer profiles, but never interpret a partial timer record as indefinite.
        const missing_mode = mode == null and (valuePresent(key, w("TimerMode")) or
            valuePresent(key, w("TimerDuration")) or valuePresent(key, w("TimerUntilTime")) or valuePresent(key, w("TimerEndUtc")));
        const invalid_config = missing_mode or !self.timer.valid() or
            (self.timer.mode == .duration and duration == null) or (self.timer.mode == .until_time and until == null);
        const invalid_active = self.enabled and ((self.timer.mode != .indefinite and
            (enabled == null or !timers.validDeadline(self.timer.end_utc))) or
            (self.timer.mode == .indefinite and self.timer.end_utc != 0));
        if (invalid_config or invalid_active) {
            if (invalid_config) self.timer = .{ .until_time = timers.localNow() };
            self.enabled = false;
            self.timer.clearDeadline();
            self.dirty = true;
        }
        return self;
    }

    pub fn save(self: *Settings, key_path: [*:0]const u16) bool {
        if (!self.dirty) return true;
        const key = create(key_path) orelse return false;
        defer _ = RegCloseKey(key);

        return self.saveProfile(key, writeProfileValue);
    }

    fn saveProfile(self: *Settings, key: HKEY, comptime put: anytype) bool {
        // Disable on disk before changing a linked profile; never commit Enabled until every field succeeds.
        if (!put(key, w("Enabled"), reg_dword, @as(u32, 0))) return false;
        var ok = true;
        ok = put(key, w("PeriodSec"), reg_dword, self.period_sec) and ok;
        ok = put(key, w("VkKey"), reg_dword, @as(u32, self.virtual_key)) and ok;
        ok = put(key, w("KeepDisplayOn"), reg_dword, @as(u32, @intFromBool(self.keep_display))) and ok;
        ok = put(key, w("RespectBatterySaver"), reg_dword, @as(u32, @intFromBool(self.respect_battery_saver))) and ok;
        ok = put(key, w("AllowDisplayOnBattery"), reg_dword, @as(u32, @intFromBool(self.allow_display_on_battery))) and ok;
        ok = put(key, w("ShowToggleNotifications"), reg_dword, @as(u32, @intFromBool(self.notify_toggle))) and ok;
        ok = put(key, w("AutoUpdateCheck"), reg_dword, @as(u32, @intFromBool(self.auto_update))) and ok;
        ok = put(key, w("Language"), reg_string, loc.code(self.language)) and ok;
        var hotkey_buffer: [64]u16 = undefined;
        ok = put(key, w("Hotkey"), reg_string, self.hotkey.formatRegistry(&hotkey_buffer)) and ok;
        ok = put(key, w("TimerMode"), reg_dword, @backingInt(self.timer.mode)) and ok;
        ok = put(key, w("TimerDuration"), reg_dword, self.timer.duration_minutes) and ok;
        ok = put(key, w("TimerUntilTime"), reg_binary, self.timer.until_time) and ok;
        const end: u64 = if (self.enabled and self.timer.mode != .indefinite) self.timer.end_utc else 0;
        ok = put(key, w("TimerEndUtc"), reg_qword, end) and ok;
        if (ok and self.enabled) ok = put(key, w("Enabled"), reg_dword, @as(u32, 1));
        if (ok) self.dirty = false;
        return ok;
    }

    pub fn refreshAutoStart(self: *Settings) void {
        self.auto_start_status = autoStartStatus();
        self.auto_start = self.auto_start_status == .registered;
    }

    pub fn markChanges(self: *Settings, original: Settings) void {
        var a = self.*;
        var b = original;
        a.dirty = false;
        b.dirty = false;
        a.auto_start = false;
        b.auto_start = false;
        a.auto_start_status = .absent;
        b.auto_start_status = .absent;
        a.timer.monotonic_deadline_ms = 0;
        b.timer.monotonic_deadline_ms = 0;
        self.dirty = self.dirty or original.dirty or !std.meta.eql(a, b);
    }
};

// Separate from the staged Settings dialog so an in-flight check cannot be
// overwritten by accepting or cancelling a previously opened settings dialog.
pub const UpdateHistory = struct {
    last_attempt_ms: u64 = 0,
    actual_attempt_ms: u64 = 0,
    last_notified: u64 = 0,
    pub fn load(key_path: [*:0]const u16) UpdateHistory {
        const key = open(key_path) orelse return .{};
        defer _ = RegCloseKey(key);
        const last = read(u64, key, w("LastUpdateAttemptMs"), rrf_qword) orelse 0;
        return .{
            .last_attempt_ms = last,
            .actual_attempt_ms = read(u64, key, w("LastUpdateActualAttemptMs"), rrf_qword) orelse last,
            .last_notified = read(u64, key, w("LastUpdateNotified"), rrf_qword) orelse 0,
        };
    }
    pub fn save(self: UpdateHistory, key_path: [*:0]const u16) bool {
        const key = create(key_path) orelse return false;
        defer _ = RegCloseKey(key);
        const attempt = write(key, w("LastUpdateAttemptMs"), reg_qword, self.last_attempt_ms);
        const notified = write(key, w("LastUpdateNotified"), reg_qword, self.last_notified);
        const actual = write(key, w("LastUpdateActualAttemptMs"), reg_qword, self.actual_attempt_ms);
        return attempt and notified and actual;
    }
};

pub const UpdateCache = [1410]u8;

pub fn loadUpdateCache(key_path: [*:0]const u16) ?UpdateCache {
    const key = open(key_path) orelse return null;
    defer _ = RegCloseKey(key);
    return read(UpdateCache, key, w("VerifiedUpdateOffer"), rrf_binary);
}

pub fn saveUpdateCache(key_path: [*:0]const u16, cache: ?UpdateCache) void {
    const key = create(key_path) orelse return;
    defer _ = RegCloseKey(key);
    if (cache) |value| {
        _ = write(key, w("VerifiedUpdateOffer"), reg_binary, value);
    } else {
        _ = RegDeleteValueW(key, w("VerifiedUpdateOffer"));
    }
}

pub fn validPeriod(value: u32) bool {
    return value >= 1 and value <= 86400;
}

// Normal paths need no allocation; long paths are bounded by Win32's command-line limit.
const WideBuffer = struct {
    stack: [512]u16 = undefined,
    heap: ?[]u16 = null,

    fn get(self: *WideBuffer, count: usize) ?[]u16 {
        if (count > 32771) return null;
        if (count <= self.stack.len) return self.stack[0..count];
        if (self.heap) |old| {
            if (old.len >= count) return old[0..count];
            std.heap.page_allocator.free(old);
            self.heap = null;
        }
        const buffer = std.heap.page_allocator.alloc(u16, count) catch return null;
        self.heap = buffer;
        return buffer;
    }

    fn deinit(self: *WideBuffer) void {
        if (self.heap) |buffer| std.heap.page_allocator.free(buffer);
        self.heap = null;
    }
};

fn executablePath(storage: *WideBuffer) ?[:0]const u16 {
    var capacity: usize = 512;
    while (capacity <= 32768) : (capacity *= 2) {
        const buffer = storage.get(capacity) orelse return null;
        const length = GetModuleFileNameW(null, buffer.ptr, @intCast(buffer.len));
        if (length == 0) return null;
        if (length < buffer.len) {
            buffer[length] = 0;
            return buffer[0..length :0];
        }
    }
    return null;
}

fn executableToken(command: []const u16) []const u16 {
    if (command.len == 0) return command;
    if (command[0] == '"') {
        const end = std.mem.indexOfScalar(u16, command[1..], '"') orelse return command[0..0];
        return command[1 .. 1 + end];
    }
    for (command, 0..) |c, i| {
        if (c == ' ' or c == '\t') return command[0..i];
    }
    return command;
}

fn comparableAutoStartPath(raw: []const u16) []const u16 {
    const prefix = w("\\\\?\\");
    const plain = if (std.mem.startsWith(u16, raw, prefix)) raw[prefix.len..] else raw;
    if (plain.len < 4 or !((plain[0] >= 'A' and plain[0] <= 'Z') or (plain[0] >= 'a' and plain[0] <= 'z')) or plain[1] != ':' or plain[2] != '\\') return raw;
    var pieces = std.mem.splitScalar(u16, plain[3..], '\\');
    while (pieces.next()) |piece| {
        if (piece.len == 0 or std.mem.eql(u16, piece, w(".")) or std.mem.eql(u16, piece, w("..")) or
            std.mem.indexOfScalar(u16, piece, ':') != null or std.mem.indexOfScalar(u16, piece, '/') != null or piece[piece.len - 1] == '.' or piece[piece.len - 1] == ' ')
            return raw;
    }
    return plain;
}

fn sameAutoStartPath(a: []const u16, b: []const u16) bool {
    const left = comparableAutoStartPath(a);
    const right = comparableAutoStartPath(b);
    return CompareStringOrdinal(left.ptr, @intCast(left.len), right.ptr, @intCast(right.len), 1) == 2;
}

const run_command_limit = 260;

fn commandLengthSupported(path_length: usize) bool {
    return path_length <= run_command_limit - 2;
}

pub fn autoStartStatus() AutoStartStatus {
    var key: HKEY = null;
    const opened = RegOpenKeyExW(hkcu, run_path, 0, key_read, &key);
    if (opened == 2 or opened == 3) return .absent;
    if (opened != 0) return .unavailable;
    defer _ = RegCloseKey(key);

    var bytes: u32 = 0;
    var kind: u32 = 0;
    const queried = RegGetValueW(key, null, app_name, rrf_string, &kind, null, &bytes);
    if (queried == 2) return .absent;
    if (queried != 0 or bytes < 2 or bytes % 2 != 0) return .unavailable;
    var stored_storage: WideBuffer = .{};
    defer stored_storage.deinit();
    const stored_buffer = stored_storage.get(@as(usize, bytes) / 2 + 2) orelse return .unavailable;
    var command = readString(key, app_name, stored_buffer, &kind) orelse return .unavailable;
    if (command.len > run_command_limit) return .unsupported;
    var expanded_storage: WideBuffer = .{};
    defer expanded_storage.deinit();
    if (kind == reg_expand_string) {
        const required = ExpandEnvironmentStringsW(command.ptr, null, 0);
        if (required == 0) return .unavailable;
        if (required > run_command_limit + 1) return .unsupported;
        const expanded = expanded_storage.get(required) orelse return .unavailable;
        const written = ExpandEnvironmentStringsW(command.ptr, expanded.ptr, @intCast(expanded.len));
        if (written == 0 or written > expanded.len) return .unavailable;
        const length = written - 1;
        expanded[length] = 0;
        command = expanded[0..length :0];
    }
    const token = executableToken(command);
    if (token.len == 0) return .unavailable;
    var exe_storage: WideBuffer = .{};
    defer exe_storage.deinit();
    const executable = executablePath(&exe_storage) orelse return .unavailable;
    return if (sameAutoStartPath(token, executable)) .registered else .different_path;
}

pub fn autoStartEnabled() bool {
    return autoStartStatus() == .registered;
}

pub fn setAutoStart(enable: bool) AutoStartWrite {
    var exe_storage: WideBuffer = .{};
    defer exe_storage.deinit();
    const executable: [:0]const u16 = if (enable) executablePath(&exe_storage) orelse return .failed else w("");
    if (enable and !commandLengthSupported(executable.len)) return .path_too_long;
    const key = create(run_path) orelse return .failed;
    defer _ = RegCloseKey(key);
    if (!enable) {
        const status = RegDeleteValueW(key, app_name);
        return if (status == 0 or status == 2) .ok else .failed;
    }
    var command_storage: WideBuffer = .{};
    defer command_storage.deinit();
    const command = command_storage.get(executable.len + 3) orelse return .failed;
    command[0] = '"';
    @memcpy(command[1 .. 1 + executable.len], executable);
    command[executable.len + 1] = '"';
    command[executable.len + 2] = 0;
    return if (writeString(key, app_name, command[0 .. executable.len + 2 :0])) .ok else .failed;
}

test "Run command length includes both quotes" {
    try std.testing.expect(commandLengthSupported(258));
    try std.testing.expect(!commandLengthSupported(259));
    try std.testing.expect(!commandLengthSupported(32768));
}

test "persisted fields and runtime-only deadline have separate dirty state" {
    const original: Settings = .{ .dirty = false };
    var staged = original;
    staged.timer.monotonic_deadline_ms = 789;
    staged.markChanges(original);
    try std.testing.expect(!staged.dirty);
    staged.period_sec = 120;
    staged.markChanges(original);
    try std.testing.expect(staged.dirty);
    try std.testing.expectEqual(@as(u32, 59), original.period_sec);
    try std.testing.expect(validPeriod(1) and validPeriod(86400));
    try std.testing.expect(!validPeriod(0) and !validPeriod(86401));
}

test "settings round trip and corrupted data" {
    var ascii: [96]u8 = undefined;
    const key_name = try std.fmt.bufPrint(&ascii, "Software\\Everon\\Tests\\Zig-{d}", .{GetCurrentProcessId()});
    var wide: [96]u16 = undefined;
    for (key_name, 0..) |c, i| wide[i] = c;
    wide[key_name.len] = 0;
    const test_path = wide[0..key_name.len :0];
    _ = RegDeleteTreeW(hkcu, test_path.ptr);
    defer _ = RegDeleteTreeW(hkcu, test_path.ptr);
    var settings = Settings.defaults();
    settings.period_sec = 321;
    settings.virtual_key = 0x80;
    settings.keep_display = true;
    settings.respect_battery_saver = true;
    settings.allow_display_on_battery = false;
    settings.notify_toggle = true;
    try std.testing.expect(settings.auto_update);
    settings.auto_update = false;
    settings.language = .german;
    settings.hotkey = .{ .enabled = true, .modifiers = 6, .vk = 'E' };
    settings.timer.mode = .duration;
    settings.timer.duration_minutes = 45;
    settings.timer.start();
    try std.testing.expect(settings.save(test_path.ptr));
    try std.testing.expect(!settings.dirty);
    var loaded = Settings.load(test_path.ptr);
    try std.testing.expectEqual(settings.period_sec, loaded.period_sec);
    try std.testing.expectEqual(settings.virtual_key, loaded.virtual_key);
    try std.testing.expect(loaded.keep_display and loaded.respect_battery_saver and !loaded.allow_display_on_battery and loaded.notify_toggle and loaded.enabled);
    try std.testing.expect(!loaded.auto_update);
    const history: UpdateHistory = .{ .last_attempt_ms = 123456789, .actual_attempt_ms = 123450000, .last_notified = 0x000300030001 };
    try std.testing.expect(history.save(test_path.ptr));
    try std.testing.expectEqual(history, UpdateHistory.load(test_path.ptr));
    settings.dirty = true;
    try std.testing.expect(settings.save(test_path.ptr));
    try std.testing.expectEqual(history, UpdateHistory.load(test_path.ptr));
    {
        const key = create(test_path.ptr) orelse return error.RegistryCreateFailed;
        defer _ = RegCloseKey(key);
        try std.testing.expectEqual(@as(i32, 0), RegDeleteValueW(key, w("LastUpdateActualAttemptMs")));
    }
    try std.testing.expectEqual(history.last_attempt_ms, UpdateHistory.load(test_path.ptr).actual_attempt_ms);
    const cached: UpdateCache = @splat(0x5a);
    saveUpdateCache(test_path.ptr, cached);
    try std.testing.expectEqual(cached, loadUpdateCache(test_path.ptr) orelse return error.RegistryReadFailed);
    saveUpdateCache(test_path.ptr, null);
    try std.testing.expect(loadUpdateCache(test_path.ptr) == null);
    try std.testing.expectEqual(settings.language, loaded.language);
    try std.testing.expectEqual(settings.hotkey, loaded.hotkey);
    try std.testing.expectEqual(settings.timer.mode, loaded.timer.mode);
    try std.testing.expectEqual(settings.timer.duration_minutes, loaded.timer.duration_minutes);
    try std.testing.expectEqual(settings.timer.end_utc, loaded.timer.end_utc);
    try std.testing.expectEqual(@as(u64, 0), loaded.timer.monotonic_deadline_ms);

    // A missing deadline must not renew an active timer.
    {
        const key = create(test_path.ptr) orelse return error.RegistryCreateFailed;
        defer _ = RegCloseKey(key);
        try std.testing.expectEqual(@as(i32, 0), RegDeleteValueW(key, w("TimerEndUtc")));
    }
    loaded = Settings.load(test_path.ptr);
    try std.testing.expectEqual(@as(u64, 0), loaded.timer.end_utc);
    try std.testing.expect(loaded.timer.expired());
    try std.testing.expect(!loaded.enabled and loaded.dirty);

    {
        const key = create(test_path.ptr) orelse return error.RegistryCreateFailed;
        defer _ = RegCloseKey(key);
        try std.testing.expect(writeString(key, w("PeriodSec"), w("not-a-number")));
        try std.testing.expect(write(key, w("VkKey"), reg_dword, @as(u32, 0x10080)));
        try std.testing.expect(write(key, w("TimerMode"), reg_dword, @as(u32, 99)));
        try std.testing.expect(writeString(key, w("Hotkey"), w("1,2147483648,69")));
    }
    loaded = Settings.load(test_path.ptr);
    try std.testing.expectEqual(@as(u32, 59), loaded.period_sec);
    try std.testing.expectEqual(@as(u16, 0), loaded.virtual_key);
    try std.testing.expectEqual(timers.Mode.indefinite, loaded.timer.mode);
    try std.testing.expect(!loaded.hotkey.enabled);
    try std.testing.expect(!loaded.enabled and loaded.dirty);
    try std.testing.expect(!power.evaluate(loaded.enabled, true, false, true, .{}).prevent_sleep);

    for ([_]timers.Mode{ .duration, .until_time }) |mode| {
        settings.timer.mode = mode;
        settings.timer.start();
        settings.dirty = true;
        try std.testing.expect(settings.save(test_path.ptr));
        {
            const key = create(test_path.ptr) orelse return error.RegistryCreateFailed;
            defer _ = RegCloseKey(key);
            const field = if (mode == .duration) w("TimerDuration") else w("TimerUntilTime");
            try std.testing.expectEqual(@as(i32, 0), RegDeleteValueW(key, field));
        }
        loaded = Settings.load(test_path.ptr);
        try std.testing.expect(!loaded.enabled and loaded.dirty);
        try std.testing.expectEqual(@as(u64, 0), loaded.timer.end_utc);
    }
    settings.timer.mode = .duration;
    settings.timer.start();
    settings.dirty = true;
    try std.testing.expect(settings.save(test_path.ptr));
    {
        const key = create(test_path.ptr) orelse return error.RegistryCreateFailed;
        defer _ = RegCloseKey(key);
        try std.testing.expectEqual(@as(i32, 0), RegDeleteValueW(key, w("TimerMode")));
    }
    loaded = Settings.load(test_path.ptr);
    try std.testing.expect(!loaded.enabled and loaded.dirty);
    settings.timer.mode = .indefinite;
    settings.timer.clearDeadline();
    settings.dirty = true;
    try std.testing.expect(settings.save(test_path.ptr));
    loaded = Settings.load(test_path.ptr);
    try std.testing.expect(loaded.enabled and !loaded.dirty);
}

test "autostart path token parsing" {
    try std.testing.expect(std.mem.eql(u16, executableToken(w("\"C:\\Some Folder\\Everon.exe\" /argument")), w("C:\\Some Folder\\Everon.exe")));
    try std.testing.expect(std.mem.eql(u16, executableToken(w("C:\\Everon.exe /argument")), w("C:\\Everon.exe")));
    try std.testing.expectEqual(@as(usize, 0), executableToken(w("\"C:\\Everon.exe")).len);
}

test "autostart recognizes the same ordinary and extended local executable path" {
    try std.testing.expect(sameAutoStartPath(w("C:\\Some Folder\\Everon.exe"), w("\\\\?\\c:\\Some Folder\\Everon.exe")));
    try std.testing.expect(sameAutoStartPath(w("\\\\?\\C:\\Everon.exe"), w("c:\\Everon.exe")));
    try std.testing.expect(!sameAutoStartPath(w("C:\\Everon.exe"), w("\\\\?\\C:\\Other\\Everon.exe")));
    try std.testing.expect(!sameAutoStartPath(w("C:\\Everon.exe"), w("\\\\?\\C:\\.\\Everon.exe")));
    try std.testing.expect(!sameAutoStartPath(w("C:\\Everon.exe"), w("\\\\?\\C:\\Everon.exe.")));
}

test "each profile write failure leaves the old record or disabled state" {
    const Injector = struct {
        var calls: usize = 0;
        var fail_at: usize = 0;
        fn put(key: HKEY, name: [*:0]const u16, comptime kind: u32, value: anytype) bool {
            calls += 1;
            if (calls == fail_at) return false;
            return writeProfileValue(key, name, kind, value);
        }
    };
    var ascii: [96]u8 = undefined;
    const key_name = try std.fmt.bufPrint(&ascii, "Software\\Everon\\Tests\\WriteFault-{d}", .{GetCurrentProcessId()});
    var wide: [96]u16 = undefined;
    for (key_name, 0..) |c, i| wide[i] = c;
    wide[key_name.len] = 0;
    const test_path = wide[0..key_name.len :0];
    _ = RegDeleteTreeW(hkcu, test_path.ptr);
    defer _ = RegDeleteTreeW(hkcu, test_path.ptr);
    var original = Settings.defaults();
    original.timer.mode = .duration;
    original.timer.start();
    try std.testing.expect(original.save(test_path.ptr));
    var next = original;
    next.timer.duration_minutes = 15;
    next.timer.start();
    next.dirty = true;
    const key = create(test_path.ptr) orelse return error.RegistryCreateFailed;
    defer _ = RegCloseKey(key);
    Injector.calls = 0;
    Injector.fail_at = 0;
    try std.testing.expect(next.saveProfile(key, Injector.put));
    const count = Injector.calls;
    try std.testing.expect(count > 2);
    for (1..count + 1) |failure| {
        original.dirty = true;
        try std.testing.expect(original.save(test_path.ptr));
        next.dirty = true;
        Injector.calls = 0;
        Injector.fail_at = failure;
        try std.testing.expect(!next.saveProfile(key, Injector.put));
        try std.testing.expect(next.dirty);
        const loaded = Settings.load(test_path.ptr);
        if (failure == 1) {
            try std.testing.expect(loaded.enabled);
            try std.testing.expectEqual(original.timer.end_utc, loaded.timer.end_utc);
        } else try std.testing.expect(!loaded.enabled);
    }
    Injector.fail_at = 0;
    try std.testing.expect(next.saveProfile(key, Injector.put));
    try std.testing.expect(Settings.load(test_path.ptr).enabled);
}
