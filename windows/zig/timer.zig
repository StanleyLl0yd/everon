const std = @import("std");

pub const SystemTime = extern struct {
    year: u16 = 0,
    month: u16 = 0,
    day_of_week: u16 = 0,
    day: u16 = 0,
    hour: u16 = 0,
    minute: u16 = 0,
    second: u16 = 0,
    milliseconds: u16 = 0,
};

const FileTime = extern struct { low: u32, high: u32 };
extern "kernel32" fn GetSystemTimeAsFileTime(*FileTime) callconv(.c) void;
extern "kernel32" fn GetLocalTime(*SystemTime) callconv(.c) void;
extern "kernel32" fn GetTickCount64() callconv(.c) u64;
extern "kernel32" fn TzSpecificLocalTimeToSystemTime(?*const anyopaque, *const SystemTime, *SystemTime) callconv(.c) i32;
extern "kernel32" fn SystemTimeToFileTime(*const SystemTime, *FileTime) callconv(.c) i32;

pub const min_duration = 5;
pub const max_duration = 1440;
pub const infinite = std.math.maxInt(u32);
const ticks_per_ms = 10_000;

pub const Mode = enum(u32) { indefinite = 0, duration = 1, until_time = 2, _ };

pub fn localNow() SystemTime {
    var result: SystemTime = .{};
    GetLocalTime(&result);
    return result;
}

fn fileTimeValue(ft: FileTime) u64 {
    return (@as(u64, ft.high) << 32) | ft.low;
}

pub fn utcNow() u64 {
    var ft: FileTime = undefined;
    GetSystemTimeAsFileTime(&ft);
    return fileTimeValue(ft);
}

extern "kernel32" fn FileTimeToSystemTime(*const FileTime, *SystemTime) callconv(.c) i32;
extern "kernel32" fn SystemTimeToTzSpecificLocalTime(?*const anyopaque, *const SystemTime, *SystemTime) callconv(.c) i32;

pub fn localFromFileTimeMs(ms: u64) ?SystemTime {
    if (ms == 0 or ms > @as(u64, std.math.maxInt(i64)) / ticks_per_ms) return null;
    const value = ms * ticks_per_ms;
    const ft: FileTime = .{ .low = @truncate(value), .high = @intCast(value >> 32) };
    var utc: SystemTime = .{};
    var local: SystemTime = .{};
    if (FileTimeToSystemTime(&ft, &utc) == 0 or SystemTimeToTzSpecificLocalTime(null, &utc, &local) == 0) return null;
    return local;
}

pub fn tickNow() u64 {
    return GetTickCount64();
}

fn localToUtc(local: SystemTime) ?SystemTime {
    var utc: SystemTime = .{};
    if (TzSpecificLocalTimeToSystemTime(null, &local, &utc) == 0) return null;
    return utc;
}

fn utcFileTime(utc: SystemTime) u64 {
    var ft: FileTime = undefined;
    if (SystemTimeToFileTime(&utc, &ft) == 0) return 0;
    return fileTimeValue(ft);
}

fn daysInMonth(year: u16, month: u16) u16 {
    return switch (month) {
        2 => if (year % 400 == 0 or (year % 4 == 0 and year % 100 != 0)) 29 else 28,
        4, 6, 9, 11 => 30,
        else => 31,
    };
}

fn nextDay(date: *SystemTime) bool {
    if (date.day < daysInMonth(date.year, date.month)) {
        date.day += 1;
    } else {
        date.day = 1;
        if (date.month < 12) {
            date.month += 1;
        } else {
            if (date.year == std.math.maxInt(u16)) return false;
            date.month = 1;
            date.year += 1;
        }
    }
    return true;
}

fn nextMinute(date: *SystemTime) bool {
    if (date.minute < 59) {
        date.minute += 1;
    } else {
        date.minute = 0;
        if (date.hour < 23) {
            date.hour += 1;
        } else {
            date.hour = 0;
            return nextDay(date);
        }
    }
    return true;
}

pub fn untilTomorrow(now: SystemTime, until: SystemTime) bool {
    if (until.hour != now.hour) return until.hour < now.hour;
    if (until.minute != now.minute) return until.minute < now.minute;
    return now.second != 0 or now.milliseconds != 0;
}

fn nextUntilUtc(now: SystemTime, until: SystemTime, convert: *const fn (SystemTime) ?SystemTime) u64 {
    if (until.hour >= 24 or until.minute >= 60) return 0;
    var target = now;
    target.hour = until.hour;
    target.minute = until.minute;
    target.second = 0;
    target.milliseconds = 0;
    if (untilTomorrow(now, until) and !nextDay(&target)) return 0;
    // Match the legacy gap recovery: probe at most 180 additional local minutes.
    for (0..181) |i| {
        if (convert(target)) |utc| return utcFileTime(utc);
        if (i == 180 or !nextMinute(&target)) break;
    }
    return 0;
}

pub fn validDeadline(target: u64) bool {
    return target != 0 and target <= std.math.maxInt(i64);
}

fn remainingUtc(target: u64, now: u64) u32 {
    if (!validDeadline(target) or target <= now) return 0;
    const diff = target - now;
    const ms = diff / ticks_per_ms + @as(u64, @intFromBool(diff % ticks_per_ms != 0));
    return @intCast(@min(ms, infinite));
}

pub const Timer = struct {
    mode: Mode = .indefinite,
    duration_minutes: u32 = 60,
    until_time: SystemTime = .{},
    end_utc: u64 = 0,
    monotonic_deadline_ms: u64 = 0,

    pub fn valid(self: Timer) bool {
        return switch (self.mode) {
            .indefinite => true,
            .duration => self.duration_minutes >= min_duration and self.duration_minutes <= max_duration,
            .until_time => self.until_time.hour < 24 and self.until_time.minute < 60,
            else => false,
        };
    }

    pub fn clearDeadline(self: *Timer) void {
        self.end_utc = 0;
        self.monotonic_deadline_ms = 0;
    }

    pub fn start(self: *Timer) void {
        self.clearDeadline();
        if (!self.valid() or self.mode == .indefinite) return;
        if (self.mode == .duration) {
            const ms = @as(u64, self.duration_minutes) * 60_000;
            self.end_utc = utcNow() +| (ms * ticks_per_ms);
            self.monotonic_deadline_ms = tickNow() +| ms;
        } else {
            self.end_utc = nextUntilUtc(localNow(), self.until_time, localToUtc);
        }
    }

    pub fn restoreDeadline(self: *Timer) void {
        self.restoreDeadlineAt(utcNow(), tickNow());
    }

    fn restoreDeadlineAt(self: *Timer, now: u64, tick: u64) void {
        if (self.mode != .duration or !self.valid() or self.monotonic_deadline_ms != 0) return;
        const remaining = remainingUtc(self.end_utc, now);
        const maximum = self.duration_minutes * 60_000;
        const ms = @min(remaining, maximum);
        if (remaining > maximum) self.end_utc = now +| (@as(u64, ms) * ticks_per_ms);
        if (ms != 0) self.monotonic_deadline_ms = tick +| ms;
    }

    pub fn reconcileUtc(self: *Timer, now: u64, tick: u64) bool {
        if (self.mode != .duration or self.monotonic_deadline_ms == 0) return false;
        const remaining = self.monotonic_deadline_ms -| tick;
        const end = if (remaining == 0) 0 else now +| (remaining *| ticks_per_ms);
        if (end == self.end_utc) return false;
        self.end_utc = end;
        return true;
    }

    pub fn remainingMs(self: Timer) u32 {
        if (self.mode == .indefinite) return infinite;
        if (self.mode == .duration and self.monotonic_deadline_ms != 0) {
            return @intCast(@min(self.monotonic_deadline_ms -| tickNow(), infinite));
        }
        const now = utcNow();
        return remainingUtc(self.end_utc, now);
    }

    pub fn remainingSeconds(self: Timer) u32 {
        const ms = self.remainingMs();
        if (ms == infinite) return infinite;
        return @intCast((@as(u64, ms) + 999) / 1000);
    }

    pub fn expired(self: Timer) bool {
        return self.mode != .indefinite and self.remainingMs() == 0;
    }
};

fn identity(value: SystemTime) ?SystemTime {
    return value;
}

fn gap(value: SystemTime) ?SystemTime {
    return if (value.hour == 2) null else value;
}

fn reject(_: SystemTime) ?SystemTime {
    return null;
}

test "SYSTEMTIME ABI and timer mode registry values" {
    try std.testing.expectEqual(@as(usize, 16), @sizeOf(SystemTime));
    try std.testing.expectEqual(@as(u32, 2), @backingInt(Mode.until_time));
    try std.testing.expect((Timer{}).valid());
    try std.testing.expect(!(Timer{ .mode = @fromBackingInt(@intCast(99)) }).valid());
    try std.testing.expect(!(Timer{ .mode = .duration, .duration_minutes = 4 }).valid());
    try std.testing.expect((Timer{ .mode = .duration, .duration_minutes = 5 }).valid());
    try std.testing.expect((Timer{ .mode = .duration, .duration_minutes = 1440 }).valid());
    try std.testing.expect(!(Timer{ .mode = .duration, .duration_minutes = 1441 }).valid());
    try std.testing.expect(!(Timer{ .mode = .until_time, .until_time = .{ .hour = 24 } }).valid());
    try std.testing.expect(!(Timer{ .mode = .until_time, .until_time = .{ .minute = 60 } }).valid());
    try std.testing.expectEqual(infinite, (Timer{}).remainingSeconds());
    try std.testing.expect(!(Timer{}).expired());
}

test "active durations prefer monotonic time and restore from UTC" {
    var timer: Timer = .{ .mode = .duration, .duration_minutes = 5 };
    timer.start();
    try std.testing.expect(timer.end_utc > 0 and timer.monotonic_deadline_ms > 0);
    const remaining = timer.remainingMs();
    try std.testing.expect(remaining > 240_000 and remaining <= 300_000);
    var restored = timer;
    restored.monotonic_deadline_ms = 0;
    restored.restoreDeadline();
    try std.testing.expect(restored.monotonic_deadline_ms > 0);
    try std.testing.expect(restored.remainingMs() > 0);
    timer.end_utc = 1;
    try std.testing.expect(timer.remainingMs() > 0);
    timer.monotonic_deadline_ms = 0;
    try std.testing.expect(timer.expired());
    timer.restoreDeadline();
    try std.testing.expectEqual(@as(u64, 0), timer.monotonic_deadline_ms);
}

test "local minute boundary, year rollover, leap day and DST gap" {
    const now: SystemTime = .{ .year = 2026, .month = 8, .day = 26, .hour = 20, .minute = 30, .second = 15 };
    try std.testing.expect(untilTomorrow(now, .{ .hour = 20, .minute = 29 }));
    try std.testing.expect(untilTomorrow(now, .{ .hour = 20, .minute = 30 }));
    try std.testing.expect(!untilTomorrow(now, .{ .hour = 20, .minute = 31 }));
    try std.testing.expect(!untilTomorrow(.{ .hour = 20, .minute = 30 }, .{ .hour = 20, .minute = 30 }));
    const end: SystemTime = .{ .year = 2026, .month = 12, .day = 31, .hour = 23, .minute = 59 };
    try std.testing.expectEqual(utcFileTime(.{ .year = 2027, .month = 1, .day = 1 }), nextUntilUtc(end, .{}, identity));
    const leap: SystemTime = .{ .year = 2028, .month = 2, .day = 28, .hour = 23 };
    try std.testing.expectEqual(utcFileTime(.{ .year = 2028, .month = 2, .day = 29 }), nextUntilUtc(leap, .{}, identity));
    const spring: SystemTime = .{ .year = 2026, .month = 3, .day = 29, .hour = 1, .minute = 30 };
    const until: SystemTime = .{ .hour = 2, .minute = 30 };
    try std.testing.expectEqual(utcFileTime(.{ .year = 2026, .month = 3, .day = 29, .hour = 3 }), nextUntilUtc(spring, until, gap));
    try std.testing.expectEqual(@as(u64, 0), nextUntilUtc(spring, until, reject));
    const fall: SystemTime = .{ .year = 2026, .month = 10, .day = 25, .hour = 0, .minute = 30 };
    try std.testing.expectEqual(utcFileTime(.{ .year = 2026, .month = 10, .day = 25, .hour = 1, .minute = 30 }), nextUntilUtc(fall, .{ .hour = 1, .minute = 30 }, identity));
}

test "invalid FILETIME deadlines expire without overflow or monotonic restoration" {
    try std.testing.expect(!validDeadline(0));
    try std.testing.expect(!validDeadline(0x8000000000000000));
    try std.testing.expect(validDeadline(std.math.maxInt(i64)));
    try std.testing.expectEqual(infinite, remainingUtc(std.math.maxInt(i64), 0));
    try std.testing.expectEqual(@as(u32, 0), remainingUtc(std.math.maxInt(u64), 0));
    for ([_]Mode{ .duration, .until_time }) |mode| {
        var missing: Timer = .{ .mode = mode };
        missing.restoreDeadline();
        try std.testing.expect(missing.expired());
    }
    for ([_]Mode{ .duration, .until_time }) |mode| {
        var corrupted: Timer = .{ .mode = mode, .end_utc = 0x8000000000000000 };
        corrupted.restoreDeadline();
        try std.testing.expectEqual(@as(u64, 0), corrupted.monotonic_deadline_ms);
        try std.testing.expect(corrupted.expired());
    }
    try std.testing.expectEqual(@as(u32, 1), remainingUtc(10001, 10000));
    try std.testing.expectEqual(@as(u32, 0), remainingUtc(1, 2));
}

test "duration clock changes preserve monotonic remainder and cap restored duration" {
    const initial: u64 = 10_000_000_000;
    const tick: u64 = 100_000;
    var timer: Timer = .{ .mode = .duration, .duration_minutes = 5, .end_utc = initial + 300_000 * ticks_per_ms, .monotonic_deadline_ms = tick + 300_000 };
    for ([_]u64{ initial + 9_000_000_000, initial - 9_000_000_000 }) |changed| {
        try std.testing.expect(timer.reconcileUtc(changed, tick + 60_000));
        try std.testing.expectEqual(changed + 240_000 * ticks_per_ms, timer.end_utc);
        var restarted = timer;
        restarted.monotonic_deadline_ms = 0;
        restarted.restoreDeadlineAt(changed, tick + 60_000);
        try std.testing.expectEqual(timer.monotonic_deadline_ms, restarted.monotonic_deadline_ms);
    }
    var stale: Timer = .{ .mode = .duration, .duration_minutes = 5, .end_utc = initial + 900_000 * ticks_per_ms };
    stale.restoreDeadlineAt(initial, tick);
    try std.testing.expectEqual(tick + 300_000, stale.monotonic_deadline_ms);
    try std.testing.expectEqual(initial + 300_000 * ticks_per_ms, stale.end_utc);
    try std.testing.expect(timer.reconcileUtc(initial, tick + 300_000));
    try std.testing.expectEqual(@as(u64, 0), timer.end_utc);
    var until: Timer = .{ .mode = .until_time, .end_utc = initial };
    try std.testing.expect(!until.reconcileUtc(initial + 1000, tick));
    try std.testing.expectEqual(initial, until.end_utc);
}

test "update timestamps use the Windows file time epoch" {
    const utc = SystemTime{ .year = 2026, .month = 12, .day = 17, .hour = 8, .minute = 44, .second = 38, .milliseconds = 238 };
    const ms = utcFileTime(utc) / ticks_per_ms;
    try std.testing.expectEqual(@as(u64, 13441970678238), ms);
    var expected: SystemTime = .{};
    try std.testing.expect(SystemTimeToTzSpecificLocalTime(null, &utc, &expected) != 0);
    const local = localFromFileTimeMs(ms) orelse return error.InvalidTime;
    try std.testing.expectEqual(expected, local);
    try std.testing.expect(localFromFileTimeMs(0) == null);
    try std.testing.expect(localFromFileTimeMs(std.math.maxInt(u64)) == null);
}
