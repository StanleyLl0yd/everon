const std = @import("std");

pub const Context = struct {
    known: bool = true, // AC power source is known.
    on_battery: bool = false,
    battery_saver: bool = false,
};

pub const Decision = struct {
    prevent_sleep: bool = false,
    keep_display: bool = false,
    paused: bool = false,
};

pub fn evaluate(enabled: bool, keep_display: bool, respect_saver: bool, allow_display_on_battery: bool, context: Context) Decision {
    if (!enabled) return .{};
    if (respect_saver and context.battery_saver) return .{ .paused = true };
    return .{
        .prevent_sleep = true,
        .keep_display = keep_display and ((context.known and !context.on_battery) or allow_display_on_battery),
    };
}

const Status = extern struct {
    ac_line: u8,
    battery_flag: u8,
    battery_percent: u8,
    system_status: u8,
    battery_life: u32,
    battery_full_life: u32,
};

extern "kernel32" fn GetSystemPowerStatus(*Status) callconv(.c) i32;
extern "kernel32" fn SetThreadExecutionState(u32) callconv(.c) u32;

fn contextFromStatus(ac_line: u8, system_status: u8) Context {
    return .{
        .known = ac_line == 0 or ac_line == 1,
        .on_battery = ac_line == 0,
        .battery_saver = system_status == 1,
    };
}

pub fn query() Context {
    var status: Status = undefined;
    if (GetSystemPowerStatus(&status) == 0) return .{ .known = false };
    return contextFromStatus(status.ac_line, status.system_status);
}

const continuous: u32 = 0x80000000;
const system_required: u32 = 1;
const display_required: u32 = 2;

// Owned by the GUI thread: SetThreadExecutionState is a per-thread request.
pub const Power = struct {
    active: bool = false,
    display: bool = false,

    pub fn keyAllowed(self: Power, enabled: bool, paused: bool, failed: bool, vk: u16) bool {
        return enabled and !paused and !failed and self.active and vk != 0 and validKey(vk);
    }

    pub fn apply(self: *Power, decision: Decision) bool {
        return self.applyWith(decision, SetThreadExecutionState);
    }

    fn applyWith(self: *Power, decision: Decision, set_state: *const fn (u32) callconv(.c) u32) bool {
        const display = decision.prevent_sleep and decision.keep_display;
        if (self.active == decision.prevent_sleep and self.display == display) return true;
        var flags = continuous;
        if (decision.prevent_sleep) flags |= system_required;
        if (display) flags |= display_required;
        if (set_state(flags) == 0) return false;
        self.active = decision.prevent_sleep;
        self.display = display;
        return true;
    }
};

const KeyInput = extern struct {
    vk: u16,
    scan: u16,
    flags: u32,
    time: u32,
    extra_info: usize,
};
const MouseInput = extern struct {
    dx: i32,
    dy: i32,
    mouse_data: u32,
    flags: u32,
    time: u32,
    extra_info: usize,
};
const Input = extern struct {
    kind: u32,
    data: extern union { keyboard: KeyInput, mouse: MouseInput },
};
extern "user32" fn SendInput(u32, [*]const Input, i32) callconv(.c) u32;

pub fn validKey(vk: u32) bool {
    return vk == 0 or (vk >= 0x7e and vk <= 0x80);
}

pub fn sendKey(vk: u16) bool {
    return sendKeyWith(vk, SendInput);
}

fn sendKeyWith(vk: u16, send: *const fn (u32, [*]const Input, i32) callconv(.c) u32) bool {
    if (vk == 0) return true;
    if (!validKey(vk)) return false;
    var inputs = [_]Input{ std.mem.zeroes(Input), std.mem.zeroes(Input) };
    inputs[0].kind = 1;
    inputs[0].data.keyboard.vk = vk;
    inputs[1].kind = 1;
    inputs[1].data.keyboard.vk = vk;
    inputs[1].data.keyboard.flags = 2;
    const sent = send(2, &inputs, @sizeOf(Input));
    if (sent == 1) {
        // A partial insertion may leave the synthetic key down.
        _ = send(1, inputs[1..].ptr, @sizeOf(Input));
    }
    return sent == 2;
}

test "power policy across AC, battery, saver and unknown status" {
    try std.testing.expectEqual(Decision{ .prevent_sleep = true, .keep_display = true }, evaluate(true, true, false, true, .{}));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true }, evaluate(true, true, false, false, .{ .on_battery = true }));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true, .keep_display = true }, evaluate(true, true, false, true, .{ .on_battery = true }));
    try std.testing.expectEqual(Decision{ .paused = true }, evaluate(true, true, true, true, .{ .on_battery = true, .battery_saver = true }));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true, .keep_display = true }, evaluate(true, true, false, true, .{ .battery_saver = true }));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true }, evaluate(true, true, true, false, .{ .known = false }));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true, .keep_display = true }, evaluate(true, true, true, true, .{ .known = false }));
    try std.testing.expectEqual(Decision{ .paused = true }, evaluate(true, true, true, false, contextFromStatus(255, 1)));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true }, evaluate(true, true, false, false, contextFromStatus(255, 1)));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true, .keep_display = true }, evaluate(true, true, false, false, contextFromStatus(1, 0)));
    try std.testing.expectEqual(Decision{ .prevent_sleep = true }, evaluate(true, true, false, false, contextFromStatus(2, 0)));
    try std.testing.expectEqual(Decision{}, evaluate(false, true, true, true, .{ .battery_saver = true }));
}

var observed_flags: u32 = 0;
var calls: u32 = 0;
fn succeed(flags: u32) callconv(.c) u32 {
    observed_flags = flags;
    calls += 1;
    return 1;
}
fn fail(_: u32) callconv(.c) u32 {
    return 0;
}

test "execution-state ownership and retry do not change state on failure" {
    var power: Power = .{};
    calls = 0;
    try std.testing.expect(power.applyWith(.{}, fail));
    try std.testing.expect(!power.applyWith(.{ .prevent_sleep = true }, fail));
    try std.testing.expect(!power.active);
    try std.testing.expect(!power.keyAllowed(true, false, true, 0x7e));
    try std.testing.expect(power.applyWith(.{ .prevent_sleep = true }, succeed));
    try std.testing.expect(power.keyAllowed(true, false, false, 0x7e));
    try std.testing.expect(!power.keyAllowed(true, true, false, 0x7e));
    try std.testing.expectEqual(continuous | system_required, observed_flags);
    try std.testing.expect(power.applyWith(.{ .prevent_sleep = true }, succeed));
    try std.testing.expectEqual(@as(u32, 1), calls);
    try std.testing.expect(power.applyWith(.{ .prevent_sleep = true, .keep_display = true }, succeed));
    try std.testing.expectEqual(continuous | system_required | display_required, observed_flags);
    try std.testing.expect(!power.applyWith(.{}, fail));
    try std.testing.expect(power.active and power.display);
    try std.testing.expect(!power.keyAllowed(false, false, true, 0x7e));
    try std.testing.expect(!power.keyAllowed(true, false, true, 0x7e));
    try std.testing.expect(power.applyWith(.{}, succeed));
    try std.testing.expectEqual(continuous, observed_flags);
    try std.testing.expect(!power.active and !power.display);
}

test "native execution-state round trip" {
    var power: Power = .{};
    defer _ = power.apply(.{});
    try std.testing.expect(power.apply(.{ .prevent_sleep = true }));
    try std.testing.expect(power.apply(.{ .prevent_sleep = true, .keep_display = true }));
    try std.testing.expect(power.apply(.{}));
    try std.testing.expect(!power.active and !power.display);
}

test "Win64 INPUT ABI and supported key presses" {
    try std.testing.expectEqual(@as(usize, 40), @sizeOf(Input));
    try std.testing.expectEqual(@as(usize, 8), @offsetOf(Input, "data"));
    try std.testing.expectEqual(@as(usize, 12), @sizeOf(Status));
    try std.testing.expect(validKey(0) and validKey(0x7e) and validKey(0x7f) and validKey(0x80));
    try std.testing.expect(!validKey(0x7d) and !validKey(0x1007e));
    try std.testing.expect(sendKey(0));
    try std.testing.expect(!sendKey(0x7d));
}

var input_result: u32 = 0;
var input_calls: u32 = 0;
var input_recovery: bool = false;
var input_valid: bool = false;
fn observeInput(count: u32, inputs: [*]const Input, size: i32) callconv(.c) u32 {
    input_calls += 1;
    if (input_calls == 1) {
        input_valid = count == 2 and size == @sizeOf(Input) and
            inputs[0].kind == 1 and inputs[1].kind == 1 and
            inputs[0].data.keyboard.vk == 0x7f and inputs[1].data.keyboard.vk == 0x7f and
            inputs[0].data.keyboard.flags == 0 and inputs[1].data.keyboard.flags == 2;
        return input_result;
    }
    input_recovery = count == 1 and size == @sizeOf(Input) and inputs[0].kind == 1 and
        inputs[0].data.keyboard.vk == 0x7f and inputs[0].data.keyboard.flags == 2;
    return 0;
}

test "partial synthetic input attempts a matching key release and reports failure" {
    for ([_]u32{ 0, 1, 2 }) |count| {
        input_calls = 0;
        input_recovery = false;
        input_valid = false;
        input_result = count;
        try std.testing.expectEqual(count == 2, sendKeyWith(0x7f, observeInput));
        try std.testing.expect(input_valid);
        try std.testing.expectEqual(@as(u32, if (count == 1) 2 else 1), input_calls);
        try std.testing.expectEqual(count == 1, input_recovery);
    }
    input_calls = 0;
    try std.testing.expect(sendKeyWith(0, observeInput));
    try std.testing.expect(!sendKeyWith(0x7d, observeInput));
    try std.testing.expectEqual(@as(u32, 0), input_calls);
}
