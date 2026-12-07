const std = @import("std");
pub const panic = std.debug.simple_panic;
extern "kernel32" fn GetEnvironmentVariableW([*:0]const u16, [*]u16, u32) callconv(.c) u32;
extern "kernel32" fn SetErrorMode(u32) callconv(.c) u32;
pub fn main() u8 {
    _ = SetErrorMode(0x0002);
    var buffer: [8]u16 = undefined;
    const length = GetEnvironmentVariableW(std.unicode.utf8ToUtf16LeStringLiteral("EVERON_SAFETY_PROBE"), &buffer, buffer.len);
    const values = [_]u8{0};
    return values[length];
}
