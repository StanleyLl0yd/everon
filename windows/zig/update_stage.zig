const std = @import("std");
const builtin = @import("builtin");
const a = @import("win32.zig");
const update = @import("update_check.zig");
const protocol = @import("update_manifest.zig");
const H = a.Handle;
const w = a.w;
const invalid_handle: H = @ptrFromInt(std.math.maxInt(usize));

const SecurityAttributes = extern struct {
    length: u32 = @sizeOf(SecurityAttributes),
    descriptor: ?*anyopaque,
    inherit: i32 = 0,
};
const FileInfo = extern struct {
    attributes: u32,
    creation: [2]u32,
    access: [2]u32,
    write: [2]u32,
    volume: u32,
    size_high: u32,
    size_low: u32,
    links: u32,
    index_high: u32,
    index_low: u32,
};
const TokenUser = extern struct { sid: ?*anyopaque, attributes: u32 };

extern "kernel32" fn GetCurrentProcess() callconv(.c) H;
extern "advapi32" fn OpenProcessToken(H, u32, *H) callconv(.c) i32;
extern "advapi32" fn GetTokenInformation(H, u32, ?*anyopaque, u32, *u32) callconv(.c) i32;
extern "advapi32" fn ConvertSidToStringSidW(?*anyopaque, *?[*:0]u16) callconv(.c) i32;
extern "advapi32" fn ConvertStringSecurityDescriptorToSecurityDescriptorW(a.Wide, u32, *?*anyopaque, ?*u32) callconv(.c) i32;
extern "kernel32" fn LocalFree(?*anyopaque) callconv(.c) ?*anyopaque;
extern "kernel32" fn CloseHandle(H) callconv(.c) i32;
extern "kernel32" fn GetModuleFileNameW(H, [*]u16, u32) callconv(.c) u32;
extern "kernel32" fn GetFinalPathNameByHandleW(H, [*]u16, u32, u32) callconv(.c) u32;
extern "kernel32" fn CompareStringOrdinal([*]const u16, i32, [*]const u16, i32, i32) callconv(.c) i32;
extern "kernel32" fn GetTempPathW(u32, [*]u16) callconv(.c) u32;
extern "kernel32" fn GetFileInformationByHandle(H, *FileInfo) callconv(.c) i32;
extern "kernel32" fn GetVolumeInformationByHandleW(H, ?[*]u16, u32, ?*u32, ?*u32, *u32, ?[*]u16, u32) callconv(.c) i32;
extern "kernel32" fn CreateDirectoryW(a.Wide, ?*const SecurityAttributes) callconv(.c) i32;
extern "kernel32" fn RemoveDirectoryW(a.Wide) callconv(.c) i32;
extern "kernel32" fn DeleteFileW(a.Wide) callconv(.c) i32;
extern "kernel32" fn CreateFileW(a.Wide, u32, u32, ?*const SecurityAttributes, u32, u32, H) callconv(.c) H;
extern "kernel32" fn WriteFile(H, [*]const u8, u32, *u32, ?*anyopaque) callconv(.c) i32;
extern "kernel32" fn ReadFile(H, [*]u8, u32, *u32, ?*anyopaque) callconv(.c) i32;
extern "kernel32" fn FlushFileBuffers(H) callconv(.c) i32;
extern "kernel32" fn SetFilePointerEx(H, i64, ?*i64, u32) callconv(.c) i32;
extern "kernel32" fn GetFileSizeEx(H, *i64) callconv(.c) i32;
extern "kernel32" fn GetFileAttributesW(a.Wide) callconv(.c) u32;
extern "kernel32" fn GetLastError() callconv(.c) u32;
extern "kernel32" fn ReplaceFileW(a.Wide, a.Wide, a.Wide, u32, ?*anyopaque, ?*anyopaque) callconv(.c) i32;
extern "bcrypt" fn BCryptGenRandom(H, [*]u8, u32, u32) callconv(.c) i32;

pub const Path = struct {
    data: [4096]u16 = @splat(0),
    len: usize = 0,
    fn add(self: *Path, text: []const u16) !void {
        if (text.len >= self.data.len - self.len) return error.PathTooLong;
        @memcpy(self.data[self.len..][0..text.len], text);
        self.len += text.len;
        self.data[self.len] = 0;
    }
    pub fn slice(self: *const Path) [:0]const u16 {
        return self.data[0..self.len :0];
    }
    pub fn child(self: *const Path, name: []const u16) !Path {
        var path = self.*;
        try path.add(w("\\"));
        try path.add(name);
        return path;
    }
};
fn equalPath(a_path: []const u16, b_path: []const u16) bool {
    return CompareStringOrdinal(a_path.ptr, @intCast(a_path.len), b_path.ptr, @intCast(b_path.len), 1) == 2;
}
fn information(handle: H) !FileInfo {
    var info: FileInfo = undefined;
    if (GetFileInformationByHandle(handle, &info) == 0) return error.FileIdentity;
    if (info.attributes & 0x400 != 0) return error.ReparsePoint;
    return info;
}
fn canonicalHandlePath(handle: H) !Path {
    var path: Path = .{};
    const n = GetFinalPathNameByHandleW(handle, &path.data, path.data.len, 0);
    if (n == 0 or n >= path.data.len) return error.InvalidPath;
    path.len = n;
    return path;
}
fn extendedLocalPath(raw: []const u16) !Path {
    const prefix = w("\\\\?\\");
    const plain = if (std.mem.startsWith(u16, raw, prefix)) raw[prefix.len..] else raw;
    if (plain.len < 4 or !((plain[0] >= 'A' and plain[0] <= 'Z') or (plain[0] >= 'a' and plain[0] <= 'z')) or plain[1] != ':' or plain[2] != '\\')
        return error.InvalidPath;
    // Refuse UNC/device/alternate-stream paths and ambiguous parent components.
    var pieces = std.mem.splitScalar(u16, plain[3..], '\\');
    while (pieces.next()) |piece| {
        if (piece.len == 0 or std.mem.eql(u16, piece, w(".")) or std.mem.eql(u16, piece, w("..")) or
            std.mem.indexOfScalar(u16, piece, ':') != null or piece[piece.len - 1] == '.' or piece[piece.len - 1] == ' ')
            return error.InvalidPath;
    }
    var path: Path = .{};
    try path.add(prefix);
    try path.add(plain);
    return path;
}
fn currentExecutable() !struct { path: Path, handle: H, info: FileInfo } {
    var raw: Path = .{};
    const n = GetModuleFileNameW(null, &raw.data, raw.data.len);
    if (n == 0 or n >= raw.data.len) return error.InvalidPath;
    const path = try extendedLocalPath(raw.data[0..n]);
    const handle = CreateFileW(path.slice().ptr, 0x80, 5, null, 3, 0x00200000, null);
    if (handle == invalid_handle or handle == null) return error.InvalidPath;
    errdefer _ = CloseHandle(handle);
    const info = try information(handle);
    if (info.attributes & (0x10 | 1) != 0 or info.links != 1) return error.InvalidPath;
    const final = try canonicalHandlePath(handle);
    if (!equalPath(path.slice(), final.slice())) return error.InvalidPath;
    var fs_flags: u32 = 0;
    if (GetVolumeInformationByHandleW(handle, null, 0, null, null, &fs_flags, null, 0) == 0 or fs_flags & 8 == 0)
        return error.InsecureVolume;
    return .{ .path = path, .handle = handle, .info = info };
}
fn currentToken() !H {
    var token: H = null;
    if (OpenProcessToken(GetCurrentProcess(), 8, &token) == 0) return error.Security;
    return token;
}
fn refuseElevation(token: H) !void {
    var elevated: u32 = 0;
    var size: u32 = 0;
    if (GetTokenInformation(token, 20, &elevated, @sizeOf(u32), &size) == 0 or size != @sizeOf(u32) or elevated != 0)
        return error.Elevated;
}
fn privateDescriptor(token: H, directory: bool) !*anyopaque {
    var storage: [512]u8 align(@alignOf(TokenUser)) = undefined;
    var size: u32 = 0;
    if (GetTokenInformation(token, 1, &storage, storage.len, &size) == 0 or size < @sizeOf(TokenUser)) return error.Security;
    const user: *const TokenUser = @ptrCast(&storage);
    var sid: ?[*:0]u16 = null;
    if (ConvertSidToStringSidW(user.sid, &sid) == 0) return error.Security;
    const text = sid orelse return error.Security;
    defer _ = LocalFree(@ptrCast(text));
    var sddl: a.Text = .{};
    sddl.add(if (directory) w("D:P(A;OICI;FA;;;") else w("D:P(A;;GA;;;"));
    sddl.add(std.mem.span(text));
    sddl.add(if (directory) w(")(A;OICI;FA;;;SY)") else w(")(A;;GA;;;SY)"));
    var descriptor: ?*anyopaque = null;
    if (ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.slice().ptr, 1, &descriptor, null) == 0)
        return error.Security;
    return descriptor orelse error.Security;
}
fn createPrivateRoot(parent: *const Path, token: H) !struct { path: Path, handle: H, info: FileInfo } {
    const descriptor = try privateDescriptor(token, true);
    defer _ = LocalFree(descriptor);
    const attributes: SecurityAttributes = .{ .descriptor = descriptor };
    var bytes: [16]u8 = undefined;
    if (BCryptGenRandom(null, &bytes, bytes.len, 2) != 0) return error.Security;
    const hex = "0123456789abcdef";
    var name: a.Text = .{};
    name.add(w(".everon-update-"));
    for (bytes) |value| {
        const pair = [2]u16{ hex[value >> 4], hex[value & 15] };
        name.add(&pair);
    }
    const root = try parent.child(name.slice());
    if (CreateDirectoryW(root.slice().ptr, &attributes) == 0) return error.CreateStage;
    errdefer _ = RemoveDirectoryW(root.slice().ptr);
    // Keep a handle without FILE_SHARE_DELETE so the staging directory cannot
    // be renamed or substituted during preparation.
    const handle = CreateFileW(root.slice().ptr, 0x20080, 3, null, 3, 0x02200000, null);
    if (handle == invalid_handle or handle == null) return error.CreateStage;
    errdefer _ = CloseHandle(handle);
    const info = try information(handle);
    if (info.attributes & 0x10 == 0) return error.CreateStage;
    const final = try canonicalHandlePath(handle);
    if (!equalPath(root.slice(), final.slice())) return error.CreateStage;
    return .{ .path = root, .handle = handle, .info = info };
}
fn digest(data: []const u8) [32]u8 {
    var result: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &result, .{});
    return result;
}
fn writeExclusive(path: *const Path, data: []const u8, expected: [32]u8) !void {
    // No overwrite, no reparse traversal at the file, no writes/deletes by
    // other opens during write and independent readback.
    const file = CreateFileW(path.slice().ptr, 0xc0000000, 1, null, 1, 0x00200080, null);
    if (file == invalid_handle or file == null) return error.CreateStage;
    var success = false;
    defer {
        _ = CloseHandle(file);
        if (!success) _ = DeleteFileW(path.slice().ptr);
    }
    const info = try information(file);
    if (info.attributes & 0x10 != 0 or info.links != 1) return error.FileIdentity;
    var written: usize = 0;
    while (written < data.len) {
        const size: u32 = @intCast(@min(data.len - written, 65536));
        var n: u32 = 0;
        if (WriteFile(file, data[written..].ptr, size, &n, null) == 0 or n == 0 or n > size) return error.WriteStage;
        written += n;
    }
    if (FlushFileBuffers(file) == 0 or SetFilePointerEx(file, 0, null, 0) == 0) return error.WriteStage;
    var file_size: i64 = 0;
    if (GetFileSizeEx(file, &file_size) == 0 or file_size < 0 or @as(u64, @intCast(file_size)) != data.len) return error.WriteStage;
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var buffer: [32768]u8 = undefined;
    var count: usize = 0;
    while (true) {
        var n: u32 = 0;
        if (ReadFile(file, &buffer, buffer.len, &n, null) == 0) return error.ReadStage;
        if (n == 0) break;
        if (n > buffer.len or n > data.len - count) return error.ReadStage;
        hash.update(buffer[0..n]);
        count += n;
    }
    var actual: [32]u8 = undefined;
    hash.final(&actual);
    if (count != data.len or !std.mem.eql(u8, &actual, &expected)) return error.InvalidPayload;
    success = true;
}

fn sameFile(left: FileInfo, right: FileInfo) bool {
    return left.volume == right.volume and left.index_high == right.index_high and left.index_low == right.index_low;
}
const BoundBytes = struct {
    bytes: []u8,
    info: FileInfo,
    fn deinit(self: BoundBytes) void {
        std.heap.page_allocator.free(self.bytes);
    }
};
fn readBound(path: *const Path, volume: u32, limit: usize) !BoundBytes {
    const file = CreateFileW(path.slice().ptr, 0x80000000, 1, null, 3, 0x00200000, null);
    if (file == invalid_handle or file == null) return error.ReadStage;
    defer _ = CloseHandle(file);
    const info = try information(file);
    if (info.attributes & 0x10 != 0 or info.links != 1 or info.volume != volume) return error.FileIdentity;
    const final = try canonicalHandlePath(file);
    if (!equalPath(path.slice(), final.slice())) return error.FileIdentity;
    var size: i64 = 0;
    if (GetFileSizeEx(file, &size) == 0 or size <= 0 or @as(u64, @intCast(size)) > limit) return error.InvalidPayload;
    const bytes = try std.heap.page_allocator.alloc(u8, @intCast(size));
    errdefer std.heap.page_allocator.free(bytes);
    var offset: usize = 0;
    while (offset < bytes.len) {
        const requested: u32 = @intCast(@min(bytes.len - offset, 65536));
        var n: u32 = 0;
        if (ReadFile(file, bytes[offset..].ptr, requested, &n, null) == 0 or n == 0 or n > requested) return error.ReadStage;
        offset += n;
    }
    var extra: [1]u8 = undefined;
    var count: u32 = 0;
    if (ReadFile(file, &extra, 1, &count, null) == 0 or count != 0) return error.InvalidPayload;
    return .{ .bytes = bytes, .info = info };
}
const FileSnapshot = struct {
    info: FileInfo,
    size: usize,
    sha256: [32]u8,
};
fn snapshot(path: *const Path, volume: u32) !FileSnapshot {
    const stored = try readBound(path, volume, protocol.max_asset_bytes);
    defer stored.deinit();
    return .{ .info = stored.info, .size = stored.bytes.len, .sha256 = digest(stored.bytes) };
}
fn matchesSnapshot(actual: FileSnapshot, expected: FileSnapshot) bool {
    return actual.size == expected.size and std.mem.eql(u8, &actual.sha256, &expected.sha256);
}
fn unchangedFile(path: *const Path, expected: FileSnapshot) !void {
    const actual = try snapshot(path, expected.info.volume);
    if (!sameFile(actual.info, expected.info) or !matchesSnapshot(actual, expected)) return error.FileIdentity;
}
// Called only within an owned transaction. No recovery files are removed on
// failure: ReplaceFileW may leave a partially changed namespace.
fn replaceWithBackup(original: *const Path, candidate: *const Path, backup: *const Path, old: FileSnapshot, next: FileSnapshot) !void {
    if (old.info.volume != next.info.volume or sameFile(old.info, next.info)) return error.FileIdentity;
    try unchangedFile(original, old);
    try unchangedFile(candidate, next);
    if (GetFileAttributesW(backup.slice().ptr) != 0xffffffff or GetLastError() != 2) return error.BackupExists;
    if (ReplaceFileW(original.slice().ptr, candidate.slice().ptr, backup.slice().ptr, 0, null, null) == 0) return error.ReplaceFailed;
    const installed = try snapshot(original, old.info.volume);
    const retained = try snapshot(backup, old.info.volume);
    if (!matchesSnapshot(installed, next) or !matchesSnapshot(retained, old)) return error.RecoveryRequired;
}
pub const Stage = struct {
    original: Path,
    original_handle: H,
    original_info: FileInfo,
    root: Path,
    root_handle: H,
    // Reopen the exact signed envelope from the protected stage. No caller
    // supplied key or target path may authorize the candidate.
    pub fn reauthenticate(self: *const Stage, current: protocol.Version) !protocol.Manifest {
        const root = try information(self.root_handle);
        const root_path = try canonicalHandlePath(self.root_handle);
        if (root.attributes & 0x10 == 0 or root.volume != self.original_info.volume or
            !equalPath(root_path.slice(), self.root.slice())) return error.FileIdentity;
        const original = try information(self.original_handle);
        const original_path = try canonicalHandlePath(self.original_handle);
        if (!sameFile(original, self.original_info) or original.links != 1 or
            !equalPath(original_path.slice(), self.original.slice())) return error.FileIdentity;
        const metadata_path = try self.root.child(w("manifest.txt"));
        const signature_path = try self.root.child(w("manifest.sig"));
        const candidate_path = try self.root.child(w("candidate.exe"));
        const metadata = try readBound(&metadata_path, root.volume, 1024);
        defer metadata.deinit();
        const signature = try readBound(&signature_path, root.volume, 384);
        defer signature.deinit();
        const verified = try protocol.authenticatePinned(metadata.bytes, signature.bytes, current);
        const platform: protocol.Platform = switch (builtin.cpu.arch) {
            .x86_64 => .windows_x64,
            .aarch64 => .windows_arm64,
            else => return error.UnsupportedArchitecture,
        };
        const asset = verified.assets[@backingInt(platform)];
        const candidate = try readBound(&candidate_path, root.volume, asset.size);
        defer candidate.deinit();
        if (!protocol.matchesAsset(candidate.bytes, asset) or !protocol.validWindowsPayload(candidate.bytes, platform)) return error.InvalidPayload;
        return verified;
    }
    pub fn discard(self: *Stage) void {
        // Only these known created names, never recursive arbitrary deletion.
        for ([_][:0]const u16{ w("candidate.exe"), w("manifest.txt"), w("manifest.sig"), w("helper.exe") }) |name| {
            const file = self.root.child(name) catch continue;
            _ = DeleteFileW(file.slice().ptr);
        }
        if (self.root_handle != null) {
            _ = CloseHandle(self.root_handle);
            self.root_handle = null;
        }
        _ = RemoveDirectoryW(self.root.slice().ptr);
        if (self.original_handle != null) {
            _ = CloseHandle(self.original_handle);
            self.original_handle = null;
        }
    }
};

// The only production staging entry: target comes from this running module,
// and payload/metadata must independently authenticate against the pinned key.
pub fn prepare(offer: *const update.Offer, current: protocol.Version, payload: []const u8) !Stage {
    const verified = try offer.authenticate(current);
    const platform: protocol.Platform = switch (builtin.cpu.arch) {
        .x86_64 => .windows_x64,
        .aarch64 => .windows_arm64,
        else => return error.UnsupportedArchitecture,
    };
    const asset = verified.assets[@backingInt(platform)];
    if (!protocol.matchesAsset(payload, asset) or !protocol.validWindowsPayload(payload, platform)) return error.InvalidPayload;
    const token = try currentToken();
    defer _ = CloseHandle(token);
    try refuseElevation(token);
    const original = try currentExecutable();
    errdefer _ = CloseHandle(original.handle);
    var parent = original.path;
    parent.len = std.mem.lastIndexOfScalar(u16, parent.slice(), '\\') orelse return error.InvalidPath;
    parent.data[parent.len] = 0;
    const root = try createPrivateRoot(&parent, token);
    var stage: Stage = .{ .original = original.path, .original_handle = original.handle, .original_info = original.info, .root = root.path, .root_handle = root.handle };
    // Stage owns the handles from here. Avoid closing the original twice.
    const result = prepareFiles(&stage, offer, payload, asset, root.info.volume);
    if (result) |_| {
        _ = stage.reauthenticate(current) catch |err| {
            stage.original_handle = null;
            stage.discard();
            return err;
        };
        return stage;
    } else |err| {
        stage.original_handle = null;
        stage.discard();
        return err;
    }
}
fn prepareFiles(stage: *Stage, offer: *const update.Offer, payload: []const u8, asset: protocol.Asset, volume: u32) !void {
    if (volume != stage.original_info.volume) return error.WrongVolume;
    const candidate = try stage.root.child(w("candidate.exe"));
    const metadata = try stage.root.child(w("manifest.txt"));
    const signature = try stage.root.child(w("manifest.sig"));
    const bytes = offer.manifest_bytes[0..offer.manifest_size];
    try writeExclusive(&candidate, payload, asset.sha256);
    try writeExclusive(&metadata, bytes, digest(bytes));
    try writeExclusive(&signature, &offer.signature, digest(&offer.signature));
}

test "private stage exclusive files verify readback and reject overwrite" {
    const token = try currentToken();
    defer _ = CloseHandle(token);
    var temp: Path = .{};
    const n = GetTempPathW(temp.data.len, &temp.data);
    if (n == 0 or n >= temp.data.len) return error.InvalidPath;
    temp.len = n;
    if (temp.data[temp.len - 1] == '\\') {
        temp.len -= 1;
        temp.data[temp.len] = 0;
    }
    // Normalize the fixture parent using the same final-path API as staging.
    const handle = CreateFileW(temp.slice().ptr, 0x80, 7, null, 3, 0x02000000, null);
    if (handle == invalid_handle or handle == null) return error.InvalidPath;
    defer _ = CloseHandle(handle);
    const parent = try canonicalHandlePath(handle);
    const root = try createPrivateRoot(&parent, token);
    var stage: Stage = .{ .original = .{}, .original_handle = null, .original_info = undefined, .root = root.path, .root_handle = root.handle };
    defer stage.discard();
    const candidate = try stage.root.child(w("candidate.exe"));
    try writeExclusive(&candidate, "abc", digest("abc"));
    try std.testing.expectError(error.CreateStage, writeExclusive(&candidate, "other", digest("other")));
    const metadata = try stage.root.child(w("manifest.txt"));
    try std.testing.expectError(error.InvalidPayload, writeExclusive(&metadata, "abc", digest("abd")));
    try writeExclusive(&metadata, "abc", digest("abc"));
    const stored = try readBound(&metadata, root.info.volume, 3);
    defer stored.deinit();
    try std.testing.expectEqualStrings("abc", stored.bytes);
    try std.testing.expectError(error.InvalidPayload, readBound(&metadata, root.info.volume, 2));
    try std.testing.expectError(error.FileIdentity, readBound(&metadata, root.info.volume ^ 1, 3));
    try std.testing.expectError(error.InvalidPath, extendedLocalPath(w("C:\\folder\\..\\Everon.exe")));
    try std.testing.expectError(error.InvalidPath, extendedLocalPath(w("\\\\server\\share\\Everon.exe")));
    const production = &prepare;
    std.mem.doNotOptimizeAway(production);
}

test "native replacement keeps backup and rollback restores exact original bytes" {
    const token = try currentToken();
    defer _ = CloseHandle(token);
    var temp: Path = .{};
    const n = GetTempPathW(temp.data.len, &temp.data);
    if (n == 0 or n >= temp.data.len) return error.InvalidPath;
    temp.len = n;
    if (temp.data[temp.len - 1] == '\\') {
        temp.len -= 1;
        temp.data[temp.len] = 0;
    }
    const handle = CreateFileW(temp.slice().ptr, 0x80, 7, null, 3, 0x02000000, null);
    if (handle == invalid_handle or handle == null) return error.InvalidPath;
    defer _ = CloseHandle(handle);
    const parent = try canonicalHandlePath(handle);
    const root = try createPrivateRoot(&parent, token);
    const original = try root.path.child(w("original file.exe"));
    const candidate = try root.path.child(w("candidate.exe"));
    const backup = try root.path.child(w("backup.exe"));
    const rejected = try root.path.child(w("rejected.exe"));
    defer {
        for ([_]*const Path{ &original, &candidate, &backup, &rejected }) |path| _ = DeleteFileW(path.slice().ptr);
        _ = CloseHandle(root.handle);
        _ = RemoveDirectoryW(root.path.slice().ptr);
    }
    try writeExclusive(&original, "old binary", digest("old binary"));
    try writeExclusive(&candidate, "new binary", digest("new binary"));
    const old = try snapshot(&original, root.info.volume);
    const next = try snapshot(&candidate, root.info.volume);
    // A changed identity/digest or pre-existing backup must never be replaced.
    var wrong = next;
    wrong.sha256[0] ^= 1;
    try std.testing.expectError(error.FileIdentity, replaceWithBackup(&original, &candidate, &backup, old, wrong));
    try writeExclusive(&backup, "retain", digest("retain"));
    try std.testing.expectError(error.BackupExists, replaceWithBackup(&original, &candidate, &backup, old, next));
    try std.testing.expect(DeleteFileW(backup.slice().ptr) != 0);
    {
        const locked = CreateFileW(original.slice().ptr, 0x80000000, 1, null, 3, 0x00200000, null);
        if (locked == invalid_handle or locked == null) return error.InvalidPath;
        defer _ = CloseHandle(locked);
        try std.testing.expectError(error.ReplaceFailed, replaceWithBackup(&original, &candidate, &backup, old, next));
    }
    try unchangedFile(&original, old);
    try unchangedFile(&candidate, next);
    try replaceWithBackup(&original, &candidate, &backup, old, next);
    const installed = try snapshot(&original, root.info.volume);
    const retained = try snapshot(&backup, root.info.volume);
    try std.testing.expect(matchesSnapshot(installed, next));
    try std.testing.expect(matchesSnapshot(retained, old));
    try std.testing.expect(recoverOriginal(&original, &backup, &rejected, old, next));
    try std.testing.expect(matchesSnapshot(try snapshot(&original, root.info.volume), old));
    try std.testing.expect(matchesSnapshot(try snapshot(&rejected, root.info.volume), next));
    // Model an interrupted replacement with the original name absent.
    try std.testing.expect(MoveFileExW(original.slice().ptr, backup.slice().ptr, 0) != 0);
    try std.testing.expect(recoverOriginal(&original, &backup, &rejected, old, next));
    try std.testing.expect(matchesSnapshot(try snapshot(&original, root.info.volume), old));
    try std.testing.expect(GetFileAttributesW(backup.slice().ptr) == 0xffffffff);
    // An ambiguous target must not be overwritten even with a valid backup.
    try std.testing.expect(MoveFileExW(original.slice().ptr, backup.slice().ptr, 0) != 0);
    try writeExclusive(&original, "unrelated", digest("unrelated"));
    const unrelated = try snapshot(&original, root.info.volume);
    try std.testing.expect(!recoverOriginal(&original, &backup, &rejected, old, next));
    try unchangedFile(&original, unrelated);
    try std.testing.expect(matchesSnapshot(try snapshot(&backup, root.info.volume), old));
    try std.testing.expect(matchesSnapshot(try snapshot(&rejected, root.info.volume), next));
}

const gate_name = w("Local\\Everon_UpdateInProgress");
const helper_flag = w("--everon-update-helper-v1");
const ready_flag = w("--everon-update-ready-v1");
const StartupInfo = extern struct {
    cb: u32,
    reserved: ?[*:0]u16 = null,
    desktop: ?[*:0]u16 = null,
    title: ?[*:0]u16 = null,
    x: u32 = 0,
    y: u32 = 0,
    x_size: u32 = 0,
    y_size: u32 = 0,
    x_chars: u32 = 0,
    y_chars: u32 = 0,
    fill: u32 = 0,
    flags: u32 = 0,
    show: u16 = 0,
    reserved_size: u16 = 0,
    reserved_bytes: ?[*]u8 = null,
    input: H = null,
    output: H = null,
    err: H = null,
};
const StartupInfoEx = extern struct { startup: StartupInfo, attributes: ?*anyopaque = null };
const ProcessInfo = extern struct { process: H, thread: H, pid: u32, tid: u32 };
const ProcessEntry = extern struct {
    size: u32 = @sizeOf(ProcessEntry),
    usage: u32 = 0,
    pid: u32 = 0,
    heap: usize = 0,
    module: u32 = 0,
    threads: u32 = 0,
    parent: u32 = 0,
    priority: i32 = 0,
    flags: u32 = 0,
    executable: [260]u16 = @splat(0),
};
const Acl = extern struct { revision: u8, unused: u8, size: u16, count: u16, reserved: u16 };
const Ace = extern struct { kind: u8, flags: u8, size: u16, mask: u32 };
extern "kernel32" fn GetCommandLineW() callconv(.c) a.Wide;
extern "shell32" fn CommandLineToArgvW(a.Wide, *i32) callconv(.c) ?[*]a.Wide;
extern "kernel32" fn GetCurrentProcessId() callconv(.c) u32;
extern "kernel32" fn GetProcessId(H) callconv(.c) u32;
extern "kernel32" fn QueryFullProcessImageNameW(H, u32, [*]u16, *u32) callconv(.c) i32;
extern "kernel32" fn CreateToolhelp32Snapshot(u32, u32) callconv(.c) H;
extern "kernel32" fn Process32FirstW(H, *ProcessEntry) callconv(.c) i32;
extern "kernel32" fn Process32NextW(H, *ProcessEntry) callconv(.c) i32;
extern "kernel32" fn DuplicateHandle(H, H, H, *H, u32, i32, u32) callconv(.c) i32;
extern "kernel32" fn InitializeProcThreadAttributeList(?*anyopaque, u32, u32, *usize) callconv(.c) i32;
extern "kernel32" fn UpdateProcThreadAttribute(?*anyopaque, u32, usize, ?*const anyopaque, usize, ?*anyopaque, ?*usize) callconv(.c) i32;
extern "kernel32" fn DeleteProcThreadAttributeList(?*anyopaque) callconv(.c) void;
extern "kernel32" fn CreateProcessW(a.Wide, [*:0]u16, ?*anyopaque, ?*anyopaque, i32, u32, ?*anyopaque, ?a.Wide, *StartupInfo, *ProcessInfo) callconv(.c) i32;
extern "kernel32" fn CreateEventW(?*const SecurityAttributes, i32, i32, ?a.Wide) callconv(.c) H;
extern "kernel32" fn OpenEventW(u32, i32, a.Wide) callconv(.c) H;
extern "kernel32" fn SetEvent(H) callconv(.c) i32;
extern "kernel32" fn WaitForSingleObject(H, u32) callconv(.c) u32;
extern "kernel32" fn WaitForMultipleObjects(u32, [*]const H, i32, u32) callconv(.c) u32;
extern "kernel32" fn TerminateProcess(H, u32) callconv(.c) i32;
extern "kernel32" fn CreateThread(?*anyopaque, usize, *const fn (?*anyopaque) callconv(.c) u32, ?*anyopaque, u32, ?*u32) callconv(.c) H;
extern "kernel32" fn MoveFileExW(a.Wide, a.Wide, u32) callconv(.c) i32;
extern "advapi32" fn GetSecurityInfo(H, u32, u32, *?*anyopaque, ?*?*anyopaque, *?*Acl, ?*?*Acl, *?*anyopaque) callconv(.c) u32;
extern "advapi32" fn GetSecurityDescriptorControl(?*anyopaque, *u16, *u32) callconv(.c) i32;
extern "advapi32" fn GetAce(*Acl, u32, *?*Ace) callconv(.c) i32;
extern "advapi32" fn EqualSid(?*anyopaque, ?*anyopaque) callconv(.c) i32;
extern "advapi32" fn CreateWellKnownSid(u32, ?*anyopaque, *anyopaque, *u32) callconv(.c) i32;

fn closeHandles(handles: []const H) void {
    for (handles) |handle| if (handle != null) {
        _ = CloseHandle(handle);
    };
}
fn duplicate(handle: H, access: u32, same: bool) !H {
    var result: H = null;
    const process = GetCurrentProcess();
    if (DuplicateHandle(process, handle, process, &result, access, 1, if (same) 2 else 0) == 0 or result == null)
        return error.ProcessBinding;
    return result;
}
fn parentPath(path: *const Path) !Path {
    var result = path.*;
    result.len = std.mem.lastIndexOfScalar(u16, path.slice(), '\\') orelse return error.InvalidPath;
    result.data[result.len] = 0;
    return result;
}
fn validStageName(root: *const Path, original: *const Path) bool {
    const parent = parentPath(root) catch return false;
    const expected = parentPath(original) catch return false;
    if (!equalPath(parent.slice(), expected.slice())) return false;
    const name = root.slice()[parent.len + 1 ..];
    const prefix = w(".everon-update-");
    if (name.len != prefix.len + 32 or !std.mem.startsWith(u16, name, prefix)) return false;
    for (name[prefix.len..]) |c| if (!((c >= '0' and c <= '9') or (c >= 'a' and c <= 'f'))) return false;
    return true;
}
fn safeAcl(handle: H, token: H, private: bool) bool {
    var storage: [512]u8 align(@alignOf(TokenUser)) = undefined;
    var size: u32 = 0;
    if (GetTokenInformation(token, 1, &storage, storage.len, &size) == 0 or size < @sizeOf(TokenUser)) return false;
    const user: *const TokenUser = @ptrCast(&storage);
    var system: [68]u8 align(4) = undefined;
    var admins: [68]u8 align(4) = undefined;
    size = system.len;
    if (CreateWellKnownSid(22, null, &system, &size) == 0) return false;
    size = admins.len;
    if (CreateWellKnownSid(26, null, &admins, &size) == 0) return false;
    var owner: ?*anyopaque = null;
    var dacl: ?*Acl = null;
    var descriptor: ?*anyopaque = null;
    if (GetSecurityInfo(handle, 1, 5, &owner, null, &dacl, null, &descriptor) != 0) return false;
    defer _ = LocalFree(descriptor);
    const acl = dacl orelse return false;
    if (owner == null or user.sid == null) return false;
    const user_owner = EqualSid(owner, user.sid) != 0;
    if (!user_owner and (private or (EqualSid(owner, &system) == 0 and EqualSid(owner, &admins) == 0))) return false;
    var control: u16 = 0;
    var revision: u32 = 0;
    if (GetSecurityDescriptorControl(descriptor, &control, &revision) == 0) return false;
    if (private and (control & 0x1000 == 0 or acl.count != 2)) return false;
    var seen_user = false;
    var seen_system = false;
    for (0..acl.count) |i| {
        var entry: ?*Ace = null;
        if (GetAce(acl, @intCast(i), &entry) == 0) return false;
        const ace = entry orelse return false;
        if (!private and (ace.flags & 8 != 0 or ace.kind == 1)) continue;
        if (ace.kind != 0 or ace.size < 16) return false;
        const sid: *anyopaque = @ptrFromInt(@intFromPtr(ace) + @sizeOf(Ace));
        const is_user = EqualSid(sid, user.sid) != 0;
        const is_system = EqualSid(sid, &system) != 0;
        if (private) {
            if (ace.flags != 3 or ace.mask != 0x1f01ff or (!is_user and !is_system)) return false;
            seen_user = seen_user or is_user;
            seen_system = seen_system or is_system;
        } else if (ace.mask & 0x500d0156 != 0 and !is_user and !is_system and EqualSid(sid, &admins) == 0) return false;
    }
    return !private or (seen_user and seen_system);
}
fn lockParent(original: *const Path, volume: u32, token: H) !H {
    var parent = try parentPath(original);
    if (parent.len == 6) try parent.add(w("\\"));
    const handle = CreateFileW(parent.slice().ptr, 0x20080, 3, null, 3, 0x02200000, null);
    if (handle == null or handle == invalid_handle) return error.InvalidPath;
    errdefer _ = CloseHandle(handle);
    const info = try information(handle);
    const canonical = try canonicalHandlePath(handle);
    if (info.attributes & 0x10 == 0 or info.volume != volume or !equalPath(parent.slice(), canonical.slice()) or !safeAcl(handle, token, false))
        return error.Security;
    return handle;
}
fn processPath(process: H) !Path {
    var raw: Path = .{};
    var n: u32 = raw.data.len;
    if (QueryFullProcessImageNameW(process, 0, &raw.data, &n) == 0 or n == 0 or n >= raw.data.len) return error.ProcessBinding;
    return extendedLocalPath(raw.data[0..n]);
}
fn parentProcessId() u32 {
    const list = CreateToolhelp32Snapshot(2, 0);
    if (list == null or list == invalid_handle) return 0;
    defer _ = CloseHandle(list);
    var entry: ProcessEntry = .{};
    if (Process32FirstW(list, &entry) == 0) return 0;
    while (true) {
        if (entry.pid == GetCurrentProcessId()) return entry.parent;
        if (Process32NextW(list, &entry) == 0) return 0;
    }
}
fn appendHandle(command: *Path, handle: H) !void {
    var value = @intFromPtr(handle orelse return error.ProcessBinding);
    var digits: [20]u16 = undefined;
    var at: usize = digits.len;
    while (true) {
        at -= 1;
        digits[at] = @as(u16, @intCast(value % 10)) + '0';
        value /= 10;
        if (value == 0) break;
    }
    try command.add(w(" "));
    try command.add(digits[at..]);
}
fn parseHandle(text: []const u16) H {
    if (text.len == 0 or text.len > 20) return null;
    var value: usize = 0;
    for (text) |c| {
        if (c < '0' or c > '9') return null;
        const digit: usize = c - '0';
        if (value > (std.math.maxInt(usize) - digit) / 10) return null;
        value = value * 10 + digit;
    }
    if (value == 0 or value == std.math.maxInt(usize)) return null;
    return @ptrFromInt(value);
}
pub const Startup = union(enum) { normal, invalid, helper: [6]H, ready: [4]H };
fn parseHandles(comptime count: usize, args: [*]a.Wide) ?[count]H {
    var result: [count]H = @splat(null);
    for (&result, 0..) |*handle, i| {
        handle.* = parseHandle(std.mem.span(args[i])) orelse return null;
        for (result[0..i]) |earlier| if (earlier == handle.*) return null;
    }
    return result;
}
pub fn startup() Startup {
    var argc: i32 = 0;
    const args = CommandLineToArgvW(GetCommandLineW(), &argc) orelse return .invalid;
    defer _ = LocalFree(@ptrCast(args));
    if (argc < 2) return .normal;
    const flag = std.mem.span(args[1]);
    if (std.mem.eql(u16, flag, helper_flag)) {
        if (argc != 8) return .invalid;
        return .{ .helper = parseHandles(6, args + 2) orelse return .invalid };
    }
    if (std.mem.eql(u16, flag, ready_flag)) {
        if (argc != 6) return .invalid;
        return .{ .ready = parseHandles(4, args + 2) orelse return .invalid };
    }
    return .normal;
}
fn spawnProcess(path: *const Path, flag: []const u16, handles: []const H) !ProcessInfo {
    var command: Path = .{};
    try command.add(w("\""));
    try command.add(path.slice());
    try command.add(w("\""));
    if (flag.len != 0) {
        try command.add(w(" "));
        try command.add(flag);
    }
    for (handles) |handle| try appendHandle(&command, handle);
    var info: ProcessInfo = undefined;
    var setup: StartupInfoEx = .{ .startup = .{ .cb = @sizeOf(StartupInfo) } };
    if (handles.len == 0) {
        if (CreateProcessW(path.slice().ptr, command.data[0..command.len :0].ptr, null, null, 0, 0, null, null, &setup.startup, &info) == 0)
            return error.LaunchFailed;
    } else {
        var size: usize = 0;
        _ = InitializeProcThreadAttributeList(null, 1, 0, &size);
        if (size == 0) return error.ProcessBinding;
        const buffer = try std.heap.page_allocator.alloc(u8, size);
        defer std.heap.page_allocator.free(buffer);
        setup.startup.cb = @sizeOf(StartupInfoEx);
        setup.attributes = @ptrCast(buffer.ptr);
        if (InitializeProcThreadAttributeList(setup.attributes, 1, 0, &size) == 0) return error.ProcessBinding;
        defer DeleteProcThreadAttributeList(setup.attributes);
        if (UpdateProcThreadAttribute(setup.attributes, 0, 0x00020002, @ptrCast(handles.ptr), handles.len * @sizeOf(H), null, null) == 0 or
            CreateProcessW(path.slice().ptr, command.data[0..command.len :0].ptr, null, null, 1, 0x80000, null, null, &setup.startup, &info) == 0)
            return error.LaunchFailed;
    }
    _ = CloseHandle(info.thread);
    info.thread = null;
    return info;
}
pub fn waitForUpdateGate() bool {
    const gate = OpenEventW(0x100000, 0, gate_name) orelse return GetLastError() == 2;
    defer _ = CloseHandle(gate);
    return WaitForSingleObject(gate, 60000) == 0;
}
fn createGate(token: H) !H {
    const descriptor = try privateDescriptor(token, false);
    defer _ = LocalFree(descriptor);
    const attributes: SecurityAttributes = .{ .descriptor = descriptor };
    const gate = CreateEventW(&attributes, 1, 0, gate_name) orelse return error.ProcessBinding;
    if (GetLastError() == 183) {
        _ = CloseHandle(gate);
        return error.UpdateBusy;
    }
    return gate;
}
fn event() !H {
    return CreateEventW(null, 1, 0, null) orelse error.ProcessBinding;
}
fn processStillAt(process: H, path: *const Path) bool {
    if (WaitForSingleObject(process, 0) != 258) return false;
    const actual = processPath(process) catch return false;
    return equalPath(actual.slice(), path.slice());
}
fn nativePlatform() protocol.Platform {
    return switch (builtin.cpu.arch) {
        .x86_64 => .windows_x64,
        .aarch64 => .windows_arm64,
        else => unreachable,
    };
}
fn assetMatchesSnapshot(asset: protocol.Asset, file: FileSnapshot) bool {
    return asset.size == file.size and std.mem.eql(u8, &asset.sha256, &file.sha256);
}
fn boundRoot(root_handle: H, original: *const Path, volume: u32, token: H) !Path {
    const root = try canonicalHandlePath(root_handle);
    const info = try information(root_handle);
    if (info.attributes & 0x10 == 0 or info.volume != volume or !validStageName(&root, original) or !safeAcl(root_handle, token, true))
        return error.Security;
    return root;
}

// Worker-only after explicit install approval. The stage must remain intact
// and the original app must exit normally only after this succeeds.
pub fn startHelper(stage: *const Stage, current: protocol.Version) !void {
    const token = try currentToken();
    defer _ = CloseHandle(token);
    try refuseElevation(token);
    _ = try stage.reauthenticate(current);
    _ = try boundRoot(stage.root_handle, &stage.original, stage.original_info.volume, token);
    const parent = try lockParent(&stage.original, stage.original_info.volume, token);
    defer _ = CloseHandle(parent);
    const gate = try createGate(token);
    defer _ = CloseHandle(gate);
    var authorized = false;
    defer if (!authorized) {
        _ = SetEvent(gate);
    };
    const old = try readBound(&stage.original, stage.original_info.volume, protocol.max_asset_bytes);
    defer old.deinit();
    if (!sameFile(old.info, stage.original_info) or !protocol.validWindowsPayload(old.bytes, nativePlatform())) return error.FileIdentity;
    const helper = try stage.root.child(w("helper.exe"));
    try writeExclusive(&helper, old.bytes, digest(old.bytes));
    defer if (!authorized) {
        _ = DeleteFileW(helper.slice().ptr);
    };
    const ready = try event();
    defer _ = CloseHandle(ready);
    const commit = try event();
    defer _ = CloseHandle(commit);
    var inherited: [6]H = @splat(null);
    defer closeHandles(&inherited);
    inherited[0] = try duplicate(GetCurrentProcess(), 0x101000, false);
    inherited[1] = try duplicate(stage.original_handle, 0, true);
    inherited[2] = try duplicate(stage.root_handle, 0, true);
    inherited[3] = try duplicate(ready, 0, true);
    inherited[4] = try duplicate(commit, 0, true);
    inherited[5] = try duplicate(gate, 0, true);
    const child = try spawnProcess(&helper, helper_flag, &inherited);
    defer _ = CloseHandle(child.process);
    const waiting = [_]H{ ready, child.process };
    if (WaitForMultipleObjects(waiting.len, &waiting, 0, 15000) != 0 or !processStillAt(child.process, &helper) or SetEvent(commit) == 0) {
        _ = WaitForSingleObject(child.process, 6000);
        return error.ProcessBinding;
    }
    authorized = true;
}
fn recoverOriginal(original: *const Path, backup: *const Path, rejected: *const Path, old: FileSnapshot, next: FileSnapshot) bool {
    if (snapshot(original, old.info.volume)) |actual| {
        if (matchesSnapshot(actual, old)) return true;
        if (!matchesSnapshot(actual, next)) return false;
        const retained = snapshot(backup, old.info.volume) catch return false;
        if (!matchesSnapshot(retained, old)) return false;
        replaceWithBackup(original, backup, rejected, actual, retained) catch return false;
    } else |_| {
        if (GetFileAttributesW(original.slice().ptr) != 0xffffffff or GetLastError() != 2) return false;
        const retained = snapshot(backup, old.info.volume) catch return false;
        if (!matchesSnapshot(retained, old) or MoveFileExW(backup.slice().ptr, original.slice().ptr, 0) == 0) return false;
    }
    const restored = snapshot(original, old.info.volume) catch return false;
    return matchesSnapshot(restored, old);
}
fn restartOriginal(original: *const Path) void {
    const child = spawnProcess(original, &.{}, &.{}) catch return;
    _ = CloseHandle(child.process);
}
const LaunchResult = enum { ready, failed_stopped, uncertain };
fn launchNew(stage: *const Stage, next: FileSnapshot) LaunchResult {
    const ready = event() catch return .failed_stopped;
    defer _ = CloseHandle(ready);
    const cleanup = event() catch return .failed_stopped;
    defer _ = CloseHandle(cleanup);
    var inherited: [4]H = @splat(null);
    defer closeHandles(&inherited);
    inherited[0] = duplicate(ready, 0, true) catch return .failed_stopped;
    inherited[1] = duplicate(cleanup, 0, true) catch return .failed_stopped;
    inherited[2] = duplicate(GetCurrentProcess(), 0x101000, false) catch return .failed_stopped;
    inherited[3] = duplicate(stage.root_handle, 0, true) catch return .failed_stopped;
    const child = spawnProcess(&stage.original, ready_flag, &inherited) catch return .failed_stopped;
    defer _ = CloseHandle(child.process);
    const waiting = [_]H{ ready, child.process };
    if (WaitForMultipleObjects(waiting.len, &waiting, 0, 30000) == 0 and processStillAt(child.process, &stage.original)) {
        const installed = snapshot(&stage.original, next.info.volume) catch return .uncertain;
        if (!matchesSnapshot(installed, next) or SetEvent(cleanup) == 0) return .uncertain;
        return .ready;
    }
    if (WaitForSingleObject(child.process, 0) == 0) return .failed_stopped;
    // Only the process created by this transaction may be stopped.
    if (!processStillAt(child.process, &stage.original) or TerminateProcess(child.process, 1) == 0 or
        WaitForSingleObject(child.process, 10000) != 0) return .uncertain;
    return .failed_stopped;
}
pub fn runHelper(input: [6]H, current: protocol.Version) bool {
    var handles = input;
    defer closeHandles(&handles);
    const token = currentToken() catch return false;
    defer _ = CloseHandle(token);
    refuseElevation(token) catch return false;
    const parent_process = handles[0];
    const parent_pid = GetProcessId(parent_process);
    if (parent_pid == 0 or parent_pid != parentProcessId()) return false;
    const original_path = canonicalHandlePath(handles[1]) catch return false;
    const original_info = information(handles[1]) catch return false;
    if (!processStillAt(parent_process, &original_path) or original_info.links != 1 or original_info.attributes & (0x10 | 1) != 0) return false;
    const root = boundRoot(handles[2], &original_path, original_info.volume, token) catch return false;
    var stage: Stage = .{ .original = original_path, .original_handle = handles[1], .original_info = original_info, .root = root, .root_handle = handles[2] };
    const parent = lockParent(&stage.original, original_info.volume, token) catch return false;
    defer _ = CloseHandle(parent);
    const helper_path = stage.root.child(w("helper.exe")) catch return false;
    const own = currentExecutable() catch return false;
    defer _ = CloseHandle(own.handle);
    if (!equalPath(own.path.slice(), helper_path.slice())) return false;
    const old = snapshot(&stage.original, original_info.volume) catch return false;
    const helper = snapshot(&helper_path, original_info.volume) catch return false;
    if (!sameFile(old.info, original_info) or !matchesSnapshot(old, helper) or !sameFile(helper.info, own.info)) return false;
    const verified = stage.reauthenticate(current) catch return false;
    const candidate = stage.root.child(w("candidate.exe")) catch return false;
    const backup = stage.root.child(w("backup.exe")) catch return false;
    const rejected = stage.root.child(w("rejected.exe")) catch return false;
    const next = snapshot(&candidate, original_info.volume) catch return false;
    if (!assetMatchesSnapshot(verified.assets[@backingInt(nativePlatform())], next)) return false;
    if (WaitForSingleObject(handles[3], 0) != 258 or WaitForSingleObject(handles[4], 0) != 258 or
        WaitForSingleObject(handles[5], 0) != 258) return false;
    defer _ = SetEvent(handles[5]);
    if (SetEvent(handles[3]) == 0 or WaitForSingleObject(handles[4], 5000) != 0 or WaitForSingleObject(parent_process, 30000) != 0) return false;
    // Reauthenticate the actual disk bytes after confirmed original-process exit.
    var may_recover = true;
    var installed = false;
    defer if (!installed and may_recover and recoverOriginal(&stage.original, &backup, &rejected, old, next)) restartOriginal(&stage.original);
    const again = stage.reauthenticate(current) catch return false;
    if (!std.mem.eql(u16, &again.version, &verified.version) or !std.mem.eql(u8, &again.commit, &verified.commit) or
        !assetMatchesSnapshot(again.assets[@backingInt(nativePlatform())], next)) return false;
    unchangedFile(&stage.original, old) catch return false;
    unchangedFile(&candidate, next) catch return false;
    _ = CloseHandle(handles[1]);
    handles[1] = null;
    stage.original_handle = null;
    replaceWithBackup(&stage.original, &candidate, &backup, old, next) catch return false;
    switch (launchNew(&stage, next)) {
        .ready => {
            installed = true;
            return true;
        },
        .failed_stopped => return false,
        .uncertain => {
            may_recover = false;
            return false;
        },
    }
}
fn verifiedInstalled(root: *const Path, original: *const Path, volume: u32, current: protocol.Version) bool {
    const metadata_path = root.child(w("manifest.txt")) catch return false;
    const signature_path = root.child(w("manifest.sig")) catch return false;
    const metadata = readBound(&metadata_path, volume, 1024) catch return false;
    defer metadata.deinit();
    const signature = readBound(&signature_path, volume, 384) catch return false;
    defer signature.deinit();
    const verified = protocol.authenticatePinned(metadata.bytes, signature.bytes, .{ 0, 0, 0 }) catch return false;
    if (!std.mem.eql(u16, &verified.version, &current)) return false;
    const asset = verified.assets[@backingInt(nativePlatform())];
    const installed = readBound(original, volume, asset.size) catch return false;
    defer installed.deinit();
    return protocol.matchesAsset(installed.bytes, asset) and protocol.validWindowsPayload(installed.bytes, nativePlatform());
}
pub fn validateReady(input: [4]H, current: protocol.Version) bool {
    const token = currentToken() catch return false;
    defer _ = CloseHandle(token);
    refuseElevation(token) catch return false;
    const original = currentExecutable() catch return false;
    defer _ = CloseHandle(original.handle);
    const root = boundRoot(input[3], &original.path, original.info.volume, token) catch return false;
    const helper = root.child(w("helper.exe")) catch return false;
    return GetProcessId(input[2]) != 0 and GetProcessId(input[2]) == parentProcessId() and
        processStillAt(input[2], &helper) and WaitForSingleObject(input[0], 0) == 258 and
        WaitForSingleObject(input[1], 0) == 258 and verifiedInstalled(&root, &original.path, original.info.volume, current);
}
const ReadyContext = struct { handles: [4]H, current: protocol.Version };
fn cleanupWorker(raw: ?*anyopaque) callconv(.c) u32 {
    const context: *ReadyContext = @ptrCast(@alignCast(raw orelse return 1));
    var handles = context.handles;
    const current = context.current;
    std.heap.page_allocator.destroy(context);
    defer closeHandles(&handles);
    if (WaitForSingleObject(handles[1], 60000) != 0 or WaitForSingleObject(handles[2], 30000) != 0) return 1;
    const token = currentToken() catch return 1;
    defer _ = CloseHandle(token);
    refuseElevation(token) catch return 1;
    const original = currentExecutable() catch return 1;
    defer _ = CloseHandle(original.handle);
    const root = boundRoot(handles[3], &original.path, original.info.volume, token) catch return 1;
    const parent = lockParent(&original.path, original.info.volume, token) catch return 1;
    defer _ = CloseHandle(parent);
    if (!verifiedInstalled(&root, &original.path, original.info.volume, current)) return 1;
    for ([_][:0]const u16{ w("helper.exe"), w("backup.exe"), w("candidate.exe"), w("manifest.txt"), w("manifest.sig") }) |name| {
        const file = root.child(name) catch return 1;
        if (DeleteFileW(file.slice().ptr) == 0 and GetLastError() != 2) return 1;
    }
    _ = CloseHandle(handles[3]);
    handles[3] = null;
    return if (RemoveDirectoryW(root.slice().ptr) != 0) 0 else 1;
}
pub fn acknowledgeReady(input: [4]H, current: protocol.Version) bool {
    const context = std.heap.page_allocator.create(ReadyContext) catch return false;
    context.* = .{ .handles = input, .current = current };
    const thread = CreateThread(null, 0, cleanupWorker, context, 0, null) orelse {
        std.heap.page_allocator.destroy(context);
        return false;
    };
    _ = CloseHandle(thread);
    return SetEvent(input[0]) != 0;
}
test "internal updater handles and stage names are strictly bounded" {
    @setEvalBranchQuota(10000);
    try std.testing.expect(parseHandle(w("0")) == null);
    try std.testing.expect(parseHandle(w("18446744073709551616")) == null);
    try std.testing.expect(parseHandle(w("1x")) == null);
    try std.testing.expectEqual(@as(usize, 42), @intFromPtr(parseHandle(w("42")).?));
    const original = try extendedLocalPath(w("C:\\Users\\Test\\Renamed Everon.exe"));
    const root = try extendedLocalPath(w("C:\\Users\\Test\\.everon-update-0123456789abcdef0123456789abcdef"));
    const foreign = try extendedLocalPath(w("C:\\Users\\Other\\.everon-update-0123456789abcdef0123456789abcdef"));
    try std.testing.expect(validStageName(&root, &original));
    try std.testing.expect(!validStageName(&foreign, &original));
    const launch = &startHelper;
    std.mem.doNotOptimizeAway(launch);
}
