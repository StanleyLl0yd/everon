const std = @import("std");

pub const day_ms: u64 = 86_400_000;

// Reconcile a persisted wall-clock attempt once, then use monotonic elapsed time.
// Future timestamps are clamped to a single interval, not an indefinite wait.
pub fn initialDelay(last: u64, now: u64) u64 {
    if (last == 0) return 0;
    return day_ms -| (now -| last);
}

pub const Schedule = struct {
    due_tick: u64 = 0,
    running: bool = false,
    manual: bool = false,

    pub fn restore(self: *Schedule, last: u64, now: u64, tick: u64) void {
        self.* = .{ .due_tick = tick +| initialDelay(last, now) };
    }
    pub fn remaining(self: Schedule, tick: u64) u64 {
        return self.due_tick -| tick;
    }
    pub fn start(self: *Schedule, automatic: bool, manual: bool, tick: u64) bool {
        if (self.running) {
            self.manual = self.manual or manual;
            return false;
        }
        if (!manual and (!automatic or self.remaining(tick) != 0)) return false;
        self.running = true;
        self.manual = manual;
        self.due_tick = tick +| day_ms;
        return true;
    }
    pub fn complete(self: *Schedule, tick: u64) bool {
        if (!self.running) return false;
        const show_result = self.manual;
        self.running = false;
        self.manual = false;
        self.due_tick = tick +| day_ms;
        return show_result;
    }
    // Do not immediately reopen a review dismissed after its original deadline.
    pub fn deferOverdueReview(self: *Schedule, tick: u64) bool {
        if (self.running or self.remaining(tick) != 0) return false;
        self.due_tick = tick +| day_ms;
        return true;
    }
    // When the wall clock changes, persist the equivalent last-attempt time.
    // The in-process deadline is unaffected.
    pub fn reconciledAttempt(self: Schedule, now: u64, tick: u64) u64 {
        return now -| (day_ms - @min(day_ms, self.remaining(tick)));
    }
};

test "daily schedule persists across restarts and reconciles clocks" {
    const now: u64 = day_ms * 100;
    try std.testing.expectEqual(@as(u64, 0), initialDelay(0, now));
    try std.testing.expectEqual(@as(u64, 0), initialDelay(now - day_ms, now));
    try std.testing.expectEqual(day_ms - 100, initialDelay(now - 100, now));
    try std.testing.expectEqual(day_ms, initialDelay(now + day_ms * 10, now));
    var schedule: Schedule = .{};
    schedule.restore(now - 100, now, 500);
    try std.testing.expectEqual(day_ms - 100, schedule.remaining(500));
    try std.testing.expect(!schedule.start(true, false, 500));
    try std.testing.expect(!schedule.start(false, false, 500 + day_ms));
    try std.testing.expect(schedule.start(true, false, 500 + day_ms));
    try std.testing.expect(!schedule.start(true, true, 500 + day_ms + 1));
    try std.testing.expect(schedule.complete(500 + day_ms + 20));
    try std.testing.expectEqual(day_ms, schedule.remaining(500 + day_ms + 20));
    try std.testing.expectEqual(now - 1000, schedule.reconciledAttempt(now, 500 + day_ms + 1020));
    try std.testing.expect(schedule.start(false, true, 500 + day_ms + 2000));
    try std.testing.expect(schedule.complete(500 + day_ms + 2001));
    try std.testing.expectEqual(day_ms, schedule.remaining(500 + day_ms + 2001));
}

test "daily automatic checks repeat after completion but not before" {
    var state: Schedule = .{};
    const now = day_ms * 100;
    state.restore(0, now, 0);
    try std.testing.expect(state.start(true, false, 0));
    try std.testing.expect(!state.complete(10));
    try std.testing.expect(!state.start(true, false, day_ms + 9));
    try std.testing.expect(state.start(true, false, day_ms + 10));
    try std.testing.expect(!state.complete(day_ms + 20));
    state.restore(now + day_ms + 20, now + day_ms + 21, 0);
    try std.testing.expect(!state.start(true, false, 0));
}

test "automatic reminders are bounded across sleep clock changes and manual checks" {
    const now = day_ms * 100;
    var state: Schedule = .{};
    state.restore(now, now, 0);
    try std.testing.expect(!state.start(true, false, day_ms - 1));
    try std.testing.expect(state.start(true, false, day_ms));
    try std.testing.expect(!state.complete(day_ms));
    const later = now + 10 * day_ms;
    const persisted = state.reconciledAttempt(later, day_ms + 100);
    state.restore(persisted, later, 0);
    try std.testing.expect(!state.start(true, false, day_ms - 101));
    try std.testing.expect(!state.start(false, false, day_ms));
    try std.testing.expect(state.start(false, true, day_ms));
    try std.testing.expect(state.complete(day_ms));
    try std.testing.expect(!state.start(true, false, day_ms + 1));
    try std.testing.expect(state.start(true, false, day_ms * 3));
    try std.testing.expect(!state.complete(day_ms * 3));
}

test "long open review defers only an overdue reminder" {
    var state: Schedule = .{};
    try std.testing.expect(state.start(true, false, 1));
    try std.testing.expect(!state.deferOverdueReview(day_ms + 1));
    try std.testing.expect(!state.complete(10));
    try std.testing.expect(!state.deferOverdueReview(day_ms + 9));
    try std.testing.expect(state.deferOverdueReview(day_ms + 10));
    try std.testing.expect(!state.start(true, false, day_ms + 11));
    try std.testing.expect(state.start(true, false, day_ms * 2 + 10));
}
