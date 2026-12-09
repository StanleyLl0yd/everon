const std = @import("std");
const a = @import("win32.zig");
const protocol = @import("update_manifest.zig");
const H = a.Handle;
const w = a.w;
const max_response = 512 * 1024;
const Release = struct { tag_name: []const u8, draft: bool, prerelease: bool };

pub fn parseLatest(data: []const u8) !protocol.Version {
    if (data.len == 0 or data.len > max_response) return error.InvalidRelease;
    const parsed = std.json.parseFromSlice(Release, std.heap.page_allocator, data, .{ .ignore_unknown_fields = true }) catch return error.InvalidRelease;
    defer parsed.deinit();
    const r = parsed.value;
    if (r.draft or r.prerelease or r.tag_name.len < 2 or r.tag_name[0] != 'v') return error.InvalidRelease;
    return protocol.parseVersion(r.tag_name[1..]) catch error.InvalidRelease;
}

extern "winhttp" fn WinHttpOpen(a.Wide, u32, ?a.Wide, ?a.Wide, u32) callconv(.c) H;
extern "winhttp" fn WinHttpConnect(H, a.Wide, u16, u32) callconv(.c) H;
extern "winhttp" fn WinHttpOpenRequest(H, a.Wide, a.Wide, ?a.Wide, ?a.Wide, ?*anyopaque, u32) callconv(.c) H;
extern "winhttp" fn WinHttpSetTimeouts(H, i32, i32, i32, i32) callconv(.c) i32;
extern "winhttp" fn WinHttpSetOption(H, u32, *const u32, u32) callconv(.c) i32;
extern "winhttp" fn WinHttpSendRequest(H, ?a.Wide, u32, ?*anyopaque, u32, u32, usize) callconv(.c) i32;
extern "winhttp" fn WinHttpReceiveResponse(H, ?*anyopaque) callconv(.c) i32;
extern "winhttp" fn WinHttpQueryHeaders(H, u32, ?a.Wide, *u32, *u32, ?*u32) callconv(.c) i32;
extern "winhttp" fn WinHttpReadData(H, [*]u8, u32, *u32) callconv(.c) i32;
extern "winhttp" fn WinHttpCloseHandle(H) callconv(.c) i32;
extern "kernel32" fn GetTickCount64() callconv(.c) u64;

// Call only from an explicitly requested worker, never the main UI thread.
// Discovery metadata is not publisher-authenticated; it cannot authorize installation.
pub fn fetchLatest() !protocol.Version {
    const session = WinHttpOpen(w("Everon Update"), 4, null, null, 0) orelse return error.Network;
    defer _ = WinHttpCloseHandle(session);
    if (WinHttpSetTimeouts(session, 5000, 10000, 10000, 10000) == 0) return error.Network;
    const connection = WinHttpConnect(session, w("api.github.com"), 443, 0) orelse return error.Network;
    defer _ = WinHttpCloseHandle(connection);
    const request = WinHttpOpenRequest(connection, w("GET"), w("/repos/StanleyLl0yd/everon/releases/latest"), null, null, null, 0x00800000) orelse return error.Network;
    defer _ = WinHttpCloseHandle(request);
    const no_redirect: u32 = 0;
    if (WinHttpSetOption(request, 88, &no_redirect, 4) == 0) return error.Network;
    const disable_auth_cookies: u32 = 0x00000005;
    if (WinHttpSetOption(request, 63, &disable_auth_cookies, 4) == 0) return error.Network;
    const start = GetTickCount64();
    if (WinHttpSendRequest(request, w("Accept: application/vnd.github+json\r\n"), 0xffffffff, null, 0, 0, 0) == 0 or
        WinHttpReceiveResponse(request, null) == 0) return error.Network;
    var status: u32 = 0;
    var status_size: u32 = 4;
    if (WinHttpQueryHeaders(request, 0x20000013, null, &status, &status_size, null) == 0 or status != 200) return error.Network;
    const buffer = try std.heap.page_allocator.alloc(u8, max_response + 1);
    defer std.heap.page_allocator.free(buffer);
    var total: usize = 0;
    while (total < buffer.len) {
        if (GetTickCount64() -| start > 30000) return error.Network;
        var count: u32 = 0;
        if (WinHttpReadData(request, buffer[total..].ptr, @intCast(@min(buffer.len-total, 16384)), &count) == 0) return error.Network;
        if (count == 0) return parseLatest(buffer[0..total]);
        total += count;
    }
    return error.InvalidRelease;
}

test "stable GitHub release discovery is bounded and ignores supplied URLs" {
    try std.testing.expectEqual(protocol.Version{3,10,0}, try parseLatest("{\"tag_name\":\"v3.10.0\",\"draft\":false,\"prerelease\":false,\"html_url\":\"https://example.invalid\"}"));
    for ([_][]const u8{"{}", "[]", "{\"tag_name\":\"v3.3.1-rc1\",\"draft\":false,\"prerelease\":false}", "{\"tag_name\":\"v3.3.1\",\"draft\":true,\"prerelease\":false}", "{\"tag_name\":\"v3.3.1\",\"draft\":0,\"prerelease\":false}"}) |bad|
        try std.testing.expectError(error.InvalidRelease, parseLatest(bad));
    // Compile the actual network boundary, without live requests in unit tests.
    const fetch = &fetchLatest;
    std.mem.doNotOptimizeAway(fetch);
}
