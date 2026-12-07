const std = @import("std");
pub const panic = std.debug.simple_panic;
extern "kernel32" fn GetEnvironmentVariableW([*:0]const u16, [*]u16, u32) callconv(.c) u32;
extern "kernel32" fn SetErrorMode(u32) callconv(.c) u32;

pub fn main() u8 {
    // Suppress OS error dialogs in the disposable test subprocess.
    _ = SetErrorMode(0x0003);
    var buffer: [16]u16 = undefined;
    const length = GetEnvironmentVariableW(std.unicode.utf8ToUtf16LeStringLiteral("EVERON_SAFETY_PROBE"), &buffer, buffer.len);
    if (length == 0 or length >= buffer.len) return 2;
    const value = buffer[0..length];
    if (std.mem.eql(u16,value,std.unicode.utf8ToUtf16LeStringLiteral("ok"))) return 0;
    if (std.mem.eql(u16,value,std.unicode.utf8ToUtf16LeStringLiteral("panic"))) @panic("explicit control");
    if (std.mem.eql(u16,value,std.unicode.utf8ToUtf16LeStringLiteral("bounds"))) {
        const values = [_]u8{0};
        return values[length];
    }
    if (std.mem.eql(u16,value,std.unicode.utf8ToUtf16LeStringLiteral("overflow"))) {
        const n: u8 = @intCast(length);
        return n + 255;
    }
    return 2;
}
