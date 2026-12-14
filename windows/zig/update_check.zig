const std = @import("std");
const a = @import("win32.zig");
const protocol = @import("update_manifest.zig");
const builtin = @import("builtin");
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
extern "winhttp" fn WinHttpQueryHeaders(H, u32, ?a.Wide, ?*anyopaque, *u32, ?*u32) callconv(.c) i32;
extern "winhttp" fn WinHttpReadData(H, [*]u8, u32, *u32) callconv(.c) i32;
extern "winhttp" fn WinHttpCloseHandle(H) callconv(.c) i32;
extern "kernel32" fn GetTickCount64() callconv(.c) u64;

const Redirect = struct { host: a.Wide, path: [:0]const u16 };
fn assetRedirect(location: [:0]const u16) ?Redirect {
    // No ambient credentials, user-info, alternate ports, fragments or arbitrary hosts.
    for (location) |c| if (c < 33 or c > 126 or c == '#' or c == '\\') return null;
    const hosts = [_][:0]const u16{ w("release-assets.githubusercontent.com"), w("objects.githubusercontent.com"), w("github-releases.githubusercontent.com") };
    const prefixes = [_][:0]const u16{ w("https://release-assets.githubusercontent.com/"), w("https://objects.githubusercontent.com/"), w("https://github-releases.githubusercontent.com/") };
    for (hosts, prefixes) |host, prefix| {
        if (std.mem.startsWith(u16, location, prefix) and location.len > prefix.len)
            return .{ .host = host.ptr, .path = location[prefix.len - 1 ..] };
    }
    return null;
}
fn receive(host: a.Wide, path: a.Wide, buffer: []u8, allow_redirect: bool, json: bool) !usize {
    return receiveCancellable(host, path, buffer, allow_redirect, json, null);
}
fn cancelled(flag: ?*const std.atomic.Value(bool)) bool {
    return if (flag) |value| value.load(.acquire) else false;
}
fn receiveCancellable(host: a.Wide, path: a.Wide, buffer: []u8, allow_redirect: bool, json: bool, cancel: ?*const std.atomic.Value(bool)) !usize {
    if (cancelled(cancel)) return error.Cancelled;
    const session = WinHttpOpen(w("Everon Update"), 4, null, null, 0) orelse return error.Network;
    defer _ = WinHttpCloseHandle(session);
    if (WinHttpSetTimeouts(session, 5000, 10000, 10000, 10000) == 0) return error.Network;
    return receiveOnSession(session, host, path, buffer, allow_redirect, json, GetTickCount64(), cancel);
}
fn receiveOnSession(session: H, host: a.Wide, path: a.Wide, buffer: []u8, allow_redirect: bool, json: bool, start: u64, cancel: ?*const std.atomic.Value(bool)) error{ Network, ResponseTooLarge, Cancelled }!usize {
    if (cancelled(cancel)) return error.Cancelled;
    if (GetTickCount64() -| start > 30000) return error.Network;
    const connection = WinHttpConnect(session, host, 443, 0) orelse return error.Network;
    defer _ = WinHttpCloseHandle(connection);
    const request = WinHttpOpenRequest(connection, w("GET"), path, null, null, null, 0x00800000) orelse return error.Network;
    defer _ = WinHttpCloseHandle(request);
    const no_redirect: u32 = 0;
    if (WinHttpSetOption(request, 88, &no_redirect, 4) == 0) return error.Network;
    const disable_auth_cookies: u32 = 0x00000005;
    if (WinHttpSetOption(request, 63, &disable_auth_cookies, 4) == 0) return error.Network;
    const accept: a.Wide = if (json) w("Accept: application/vnd.github+json\r\n") else w("Accept: application/octet-stream\r\n");
    if (WinHttpSendRequest(request, accept, 0xffffffff, null, 0, 0, 0) == 0 or
        WinHttpReceiveResponse(request, null) == 0) return error.Network;
    var status: u32 = 0;
    var status_size: u32 = 4;
    if (WinHttpQueryHeaders(request, 0x20000013, null, &status, &status_size, null) == 0) return error.Network;
    if (status == 301 or status == 302 or status == 303 or status == 307 or status == 308) {
        if (!allow_redirect) return error.Network;
        var location: [8192]u16 = @splat(0);
        var bytes: u32 = @sizeOf(@TypeOf(location));
        if (WinHttpQueryHeaders(request, 33, null, &location, &bytes, null) == 0 or bytes % 2 != 0 or bytes >= @sizeOf(@TypeOf(location))) return error.Network;
        const length = bytes / 2;
        if (location[length] != 0 or std.mem.indexOfScalar(u16, location[0..length], 0) != null) return error.Network;
        const redirect = assetRedirect(location[0..length :0]) orelse return error.Network;
        return receiveOnSession(session, redirect.host, redirect.path.ptr, buffer, false, false, start, cancel);
    }
    if (status != 200 or buffer.len == 0) return error.Network;
    var total: usize = 0;
    while (total < buffer.len) {
        if (cancelled(cancel)) return error.Cancelled;
        if (GetTickCount64() -| start > 30000) return error.Network;
        var count: u32 = 0;
        if (WinHttpReadData(request, buffer[total..].ptr, @intCast(@min(buffer.len - total, 16384)), &count) == 0) return error.Network;
        if (count == 0) return total;
        total += count;
    }
    return error.ResponseTooLarge;
}

// Call only from a worker, never the main UI thread. Unauthenticated discovery alone cannot authorize installation.
pub fn fetchLatest() !protocol.Version {
    const buffer = try std.heap.page_allocator.alloc(u8, max_response + 1);
    defer std.heap.page_allocator.free(buffer);
    const length = try receive(w("api.github.com"), w("/repos/StanleyLl0yd/everon/releases/latest"), buffer, false, true);
    return parseLatest(buffer[0..length]);
}
fn assetPath(version: protocol.Version, name: [:0]const u16) a.Text {
    var path: a.Text = .{};
    path.add(w("/StanleyLl0yd/everon/releases/download/v"));
    for (version, 0..) |part, i| {
        if (i != 0) path.add(w("."));
        path.number(part, 1);
    }
    path.add(w("/"));
    path.add(name);
    return path;
}
// Carry the exact signed envelope, not just parsed metadata. The replacement
// boundary must authenticate the same bytes again, independently of discovery.
pub const Offer = struct {
    manifest_bytes: [1024]u8 = @splat(0),
    manifest_size: u16 = 0,
    signature: [384]u8 = @splat(0),
    pub fn authenticate(self: *const Offer, current: protocol.Version) !protocol.Manifest {
        if (self.manifest_size == 0 or self.manifest_size > self.manifest_bytes.len) return error.InvalidRelease;
        return protocol.authenticatePinned(self.manifest_bytes[0..self.manifest_size], &self.signature, current);
    }
};
pub fn fetchVerified(current: protocol.Version) !?Offer {
    const latest = try fetchLatest();
    if (!protocol.newer(latest, current)) return null;
    const manifest_path = assetPath(latest, w("everon-update-v1.txt"));
    const signature_path = assetPath(latest, w("everon-update-v1.sig"));
    var manifest: [1025]u8 = undefined;
    var signature: [385]u8 = undefined;
    const manifest_size = try receive(w("github.com"), manifest_path.slice().ptr, &manifest, true, false);
    const signature_size = try receive(w("github.com"), signature_path.slice().ptr, &signature, true, false);
    if (manifest_size > 1024 or signature_size != 384) return error.InvalidRelease;
    var offer: Offer = .{ .manifest_size = @intCast(manifest_size), .signature = signature[0..384].* };
    @memcpy(offer.manifest_bytes[0..manifest_size], manifest[0..manifest_size]);
    const result = try offer.authenticate(current);
    if (!std.mem.eql(u16, &result.version, &latest)) return error.InvalidRelease;
    return offer;
}

pub const Payload = struct {
    storage: []u8,
    size: usize,
    pub fn bytes(self: Payload) []const u8 {
        return self.storage[0..self.size];
    }
    pub fn deinit(self: Payload) void {
        std.heap.page_allocator.free(self.storage);
    }
};

// Worker-only; caller must use an offer from fetchVerified. The installer
// must independently reauthenticate the signed metadata and staged file.
pub fn fetchPayload(offer: *const Offer, current: protocol.Version, cancel: *const std.atomic.Value(bool)) !Payload {
    const verified = try offer.authenticate(current);
    const platform: protocol.Platform = switch (builtin.cpu.arch) {
        .x86_64 => .windows_x64,
        .aarch64 => .windows_arm64,
        else => return error.UnsupportedArchitecture,
    };
    const asset = verified.assets[@backingInt(platform)];
    if (asset.size == 0 or asset.size > protocol.max_asset_bytes) return error.InvalidRelease;
    const name: [:0]const u16 = if (platform == .windows_arm64) w("Everon-arm64.exe") else w("Everon.exe");
    const path = assetPath(verified.version, name);
    const storage = try std.heap.page_allocator.alloc(u8, @as(usize, asset.size) + 1);
    errdefer std.heap.page_allocator.free(storage);
    const size = try receiveCancellable(w("github.com"), path.slice().ptr, storage, true, false, cancel);
    if (cancelled(cancel)) return error.Cancelled;
    if (!protocol.matchesAsset(storage[0..size], asset) or !protocol.validWindowsPayload(storage[0..size], platform))
        return error.InvalidPayload;
    return .{ .storage = storage, .size = size };
}

test "release redirects only reach the exact official HTTPS asset hosts" {
    @setEvalBranchQuota(10000);
    const redirect = assetRedirect(w("https://release-assets.githubusercontent.com/example?key=abc")) orelse return error.InvalidRedirect;
    try std.testing.expectEqualSlices(u16, w("/example?key=abc"), redirect.path);
    for ([_][:0]const u16{ w("http://release-assets.githubusercontent.com/x"), w("https://release-assets.githubusercontent.com.evil.example/x"), w("https://release-assets.githubusercontent.com@evil.example/x"), w("https://release-assets.githubusercontent.com:443/x"), w("https://release-assets.githubusercontent.com/x#fragment"), w("https://release-assets.githubusercontent.com/x\\y"), w("https://github.com/x") }) |bad|
        try std.testing.expect(assetRedirect(bad) == null);
    const path = assetPath(.{ 3, 10, 1 }, w("everon-update-v1.txt"));
    try std.testing.expectEqualSlices(u16, w("/StanleyLl0yd/everon/releases/download/v3.10.1/everon-update-v1.txt"), path.slice());
}

test "stable GitHub release discovery is bounded and ignores supplied URLs" {
    try std.testing.expectEqual(protocol.Version{ 3, 10, 0 }, try parseLatest("{\"tag_name\":\"v3.10.0\",\"draft\":false,\"prerelease\":false,\"html_url\":\"https://example.invalid\"}"));
    for ([_][]const u8{ "{}", "[]", "{\"tag_name\":\"v3.3.1-rc1\",\"draft\":false,\"prerelease\":false}", "{\"tag_name\":\"v3.3.1\",\"draft\":true,\"prerelease\":false}", "{\"tag_name\":\"v3.3.1\",\"draft\":0,\"prerelease\":false}" }) |bad|
        try std.testing.expectError(error.InvalidRelease, parseLatest(bad));
    // Compile the actual network boundary, without live requests in unit tests.
    const fetch = &fetchVerified;
    std.mem.doNotOptimizeAway(fetch);
    const payload = &fetchPayload;
    std.mem.doNotOptimizeAway(payload);
}

test "cancelled download does not start a network session" {
    const cancel = std.atomic.Value(bool).init(true);
    var buffer: [8]u8 = @splat(0xa5);
    try std.testing.expectError(error.Cancelled, receiveCancellable(w("invalid.invalid"), w("/"), &buffer, false, false, &cancel));
    try std.testing.expectEqualSlices(u8, &@as([8]u8, @splat(0xa5)), &buffer);
}

test "diagnostic only: published 3.3.1 signed discovery" {
    const embedded_key = @embedFile("update_public_key.hex");
    std.debug.print("LIVE_DISCOVERY embedded key bytes: {d}; LF: {}; CR: {}\n", .{ embedded_key.len, embedded_key[embedded_key.len - 1] == '\n', std.mem.indexOfScalar(u8, embedded_key, '\r') != null });
    const current: protocol.Version = .{ 3, 3, 0 };
    const latest = fetchLatest() catch |err| {
        std.debug.print("LIVE_DISCOVERY api failed: {s}\n", .{@errorName(err)});
        return err;
    };
    try std.testing.expectEqual(protocol.Version{ 3, 3, 1 }, latest);
    std.debug.print("LIVE_DISCOVERY api PASS\n", .{});
    const manifest_path = assetPath(latest, w("everon-update-v1.txt"));
    const signature_path = assetPath(latest, w("everon-update-v1.sig"));
    var manifest: [1025]u8 = undefined;
    var signature: [385]u8 = undefined;
    const manifest_size = receive(w("github.com"), manifest_path.slice().ptr, &manifest, true, false) catch |err| {
        std.debug.print("LIVE_DISCOVERY manifest transport failed: {s}\n", .{@errorName(err)});
        return err;
    };
    std.debug.print("LIVE_DISCOVERY manifest bytes: {d}\n", .{manifest_size});
    const signature_size = receive(w("github.com"), signature_path.slice().ptr, &signature, true, false) catch |err| {
        std.debug.print("LIVE_DISCOVERY signature transport failed: {s}\n", .{@errorName(err)});
        return err;
    };
    std.debug.print("LIVE_DISCOVERY signature bytes: {d}\n", .{signature_size});
    try std.testing.expectEqual(@as(usize, 339), manifest_size);
    try std.testing.expectEqual(@as(usize, 384), signature_size);
    const authenticated = protocol.authenticatePinned(manifest[0..manifest_size], signature[0..signature_size], current) catch |err| {
        std.debug.print("LIVE_DISCOVERY pinned authentication failed: {s}\n", .{@errorName(err)});
        return err;
    };
    try std.testing.expectEqual(latest, authenticated.version);
    std.debug.print("LIVE_DISCOVERY pinned authentication PASS\n", .{});
    const offer = (fetchVerified(current) catch |err| {
        std.debug.print("LIVE_DISCOVERY full fetchVerified failed: {s}\n", .{@errorName(err)});
        return err;
    }) orelse return error.NoUpdate;
    const verified = try offer.authenticate(current);
    try std.testing.expectEqual(latest, verified.version);
    std.debug.print("LIVE_DISCOVERY full fetchVerified PASS\n", .{});
}
