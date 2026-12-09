const std = @import("std");

pub const Hotkey = struct {
    enabled: bool = false,
    modifiers: u32 = 0,
    vk: u32 = 0,

    pub fn valid(self: Hotkey) bool {
        return self.vk > 0 and self.vk <= 0xff and (self.modifiers & ~@as(u32, 0xf)) == 0 and !(self.modifiers == 8 and self.vk == 0x13);
    }

    pub fn parse(text: []const u16) Hotkey {
        // Registry format: enabled,modifiers,virtual-key; never narrow before validating.
        var ascii: [64]u8 = undefined;
        if (text.len > ascii.len) return .{};
        for (text, 0..) |c, i| {
            if (c > 127) return .{};
            ascii[i] = @intCast(c);
        }
        var parts = std.mem.splitScalar(u8, ascii[0..text.len], ',');
        const enabled = std.fmt.parseInt(i32, parts.next() orelse return .{}, 10) catch return .{};
        const modifiers = std.fmt.parseInt(u32, parts.next() orelse return .{}, 10) catch return .{};
        const vk = std.fmt.parseInt(u32, parts.next() orelse return .{}, 10) catch return .{};
        if (parts.next() != null) return .{};
        return .{ .enabled = enabled != 0, .modifiers = modifiers, .vk = vk };
    }

    pub fn formatRegistry(self: Hotkey, buffer: *[64]u16) [:0]const u16 {
        var ascii: [64]u8 = undefined;
        const written = std.fmt.bufPrint(&ascii, "{d},{d},{d}", .{ @intFromBool(self.enabled), self.modifiers, self.vk }) catch unreachable;
        for (written, 0..) |c, i| buffer[i] = c;
        buffer[written.len] = 0;
        return buffer[0..written.len :0];
    }
};

test "hotkey registry round trip and invalid fields" {
    const w = std.unicode.utf8ToUtf16LeStringLiteral;
    const original: Hotkey = .{ .enabled = true, .modifiers = 6, .vk = 'E' };
    var buffer: [64]u16 = undefined;
    try std.testing.expectEqual(original, Hotkey.parse(original.formatRegistry(&buffer)));
    try std.testing.expect(original.valid());
    try std.testing.expect(!Hotkey.parse(w("1,8,19")).valid());
    try std.testing.expectEqual(Hotkey{}, Hotkey.parse(w("not-a-hotkey")));
    try std.testing.expect(!Hotkey.parse(w("1,2147483648,69")).valid());
    try std.testing.expect(!Hotkey.parse(w("1,6,256")).valid());
    try std.testing.expectEqual(Hotkey{}, Hotkey.parse(w("1,6,4294967296")));
}
