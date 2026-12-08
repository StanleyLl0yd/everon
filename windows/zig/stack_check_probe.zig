extern "kernel32" fn GetEnvironmentVariableW([*:0]const u16, [*]u16, u32) callconv(.c) u32;
const std = @import("std");

noinline fn largeFrame() u8 {
    var buffer: [16384]u16 = undefined;
    const length = GetEnvironmentVariableW(std.unicode.utf8ToUtf16LeStringLiteral("SystemRoot"), &buffer, buffer.len);
    return if (length > 0 and length < buffer.len and buffer[0] != 0) 0 else 1;
}

pub fn main() u8 {
    return largeFrame();
}
