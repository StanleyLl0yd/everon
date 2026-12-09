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
extern "advapi32" fn OpenProcessToken(H,u32,*H) callconv(.c) i32;
extern "advapi32" fn GetTokenInformation(H,u32,?*anyopaque,u32,*u32) callconv(.c) i32;
extern "advapi32" fn ConvertSidToStringSidW(?*anyopaque,*?[*:0]u16) callconv(.c) i32;
extern "advapi32" fn ConvertStringSecurityDescriptorToSecurityDescriptorW(a.Wide,u32,*?*anyopaque,?*u32) callconv(.c) i32;
extern "kernel32" fn LocalFree(?*anyopaque) callconv(.c) ?*anyopaque;
extern "kernel32" fn CloseHandle(H) callconv(.c) i32;
extern "kernel32" fn GetModuleFileNameW(H,[*]u16,u32) callconv(.c) u32;
extern "kernel32" fn GetFinalPathNameByHandleW(H,[*]u16,u32,u32) callconv(.c) u32;
extern "kernel32" fn CompareStringOrdinal([*]const u16,i32,[*]const u16,i32,i32) callconv(.c) i32;
extern "kernel32" fn GetTempPathW(u32,[*]u16) callconv(.c) u32;
extern "kernel32" fn GetFileInformationByHandle(H,*FileInfo) callconv(.c) i32;
extern "kernel32" fn GetVolumeInformationByHandleW(H,?[*]u16,u32,?*u32,?*u32,*u32,?[*]u16,u32) callconv(.c) i32;
extern "kernel32" fn CreateDirectoryW(a.Wide,?*const SecurityAttributes) callconv(.c) i32;
extern "kernel32" fn RemoveDirectoryW(a.Wide) callconv(.c) i32;
extern "kernel32" fn DeleteFileW(a.Wide) callconv(.c) i32;
extern "kernel32" fn CreateFileW(a.Wide,u32,u32,?*const SecurityAttributes,u32,u32,H) callconv(.c) H;
extern "kernel32" fn WriteFile(H,[*]const u8,u32,*u32,?*anyopaque) callconv(.c) i32;
extern "kernel32" fn ReadFile(H,[*]u8,u32,*u32,?*anyopaque) callconv(.c) i32;
extern "kernel32" fn FlushFileBuffers(H) callconv(.c) i32;
extern "kernel32" fn SetFilePointerEx(H,i64,?*i64,u32) callconv(.c) i32;
extern "kernel32" fn GetFileSizeEx(H,*i64) callconv(.c) i32;
extern "kernel32" fn GetFileAttributesW(a.Wide) callconv(.c) u32;
extern "kernel32" fn GetLastError() callconv(.c) u32;
extern "kernel32" fn ReplaceFileW(a.Wide,a.Wide,a.Wide,u32,?*anyopaque,?*anyopaque) callconv(.c) i32;
extern "bcrypt" fn BCryptGenRandom(H,[*]u8,u32,u32) callconv(.c) i32;

pub const Path = struct {
    data: [4096]u16 = @splat(0),
    len: usize = 0,
    fn add(self: *Path, text: []const u16) !void {
        if (text.len >= self.data.len-self.len) return error.PathTooLong;
        @memcpy(self.data[self.len..][0..text.len],text);
        self.len += text.len;
        self.data[self.len] = 0;
    }
    pub fn slice(self: *const Path) [:0]const u16 { return self.data[0..self.len :0]; }
    pub fn child(self: *const Path, name: []const u16) !Path {
        var path = self.*;
        try path.add(w("\\"));
        try path.add(name);
        return path;
    }
};
fn equalPath(a_path: []const u16,b_path: []const u16) bool {
    return CompareStringOrdinal(a_path.ptr,@intCast(a_path.len),b_path.ptr,@intCast(b_path.len),1)==2;
}
fn information(handle: H) !FileInfo {
    var info: FileInfo = undefined;
    if (GetFileInformationByHandle(handle,&info)==0) return error.FileIdentity;
    if (info.attributes & 0x400 != 0) return error.ReparsePoint;
    return info;
}
fn canonicalHandlePath(handle: H) !Path {
    var path: Path = .{};
    const n = GetFinalPathNameByHandleW(handle,&path.data,path.data.len,0);
    if (n == 0 or n >= path.data.len) return error.InvalidPath;
    path.len = n;
    return path;
}
fn extendedLocalPath(raw: []const u16) !Path {
    const prefix = w("\\\\?\\");
    const plain = if (std.mem.startsWith(u16,raw,prefix)) raw[prefix.len..] else raw;
    if (plain.len < 4 or !((plain[0] >= 'A' and plain[0] <= 'Z') or (plain[0] >= 'a' and plain[0] <= 'z')) or plain[1] != ':' or plain[2] != '\\')
        return error.InvalidPath;
    // Refuse UNC/device/alternate-stream paths and ambiguous parent components.
    var pieces = std.mem.splitScalar(u16,plain[3..],'\\');
    while (pieces.next()) |piece| {
        if (piece.len == 0 or std.mem.eql(u16,piece,w(".")) or std.mem.eql(u16,piece,w("..")) or
            std.mem.indexOfScalar(u16,piece,':') != null or piece[piece.len-1] == '.' or piece[piece.len-1] == ' ')
            return error.InvalidPath;
    }
    var path: Path = .{};
    try path.add(prefix);
    try path.add(plain);
    return path;
}
fn currentExecutable() !struct { path: Path, handle: H, info: FileInfo } {
    var raw: Path = .{};
    const n = GetModuleFileNameW(null,&raw.data,raw.data.len);
    if (n == 0 or n >= raw.data.len) return error.InvalidPath;
    const path = try extendedLocalPath(raw.data[0..n]);
    const handle = CreateFileW(path.slice().ptr,0x80,5,null,3,0x00200000,null);
    if (handle == invalid_handle or handle == null) return error.InvalidPath;
    errdefer _ = CloseHandle(handle);
    const info = try information(handle);
    if (info.attributes & (0x10|1) != 0 or info.links != 1) return error.InvalidPath;
    const final = try canonicalHandlePath(handle);
    if (!equalPath(path.slice(),final.slice())) return error.InvalidPath;
    var fs_flags: u32 = 0;
    if (GetVolumeInformationByHandleW(handle,null,0,null,null,&fs_flags,null,0)==0 or fs_flags & 8 == 0)
        return error.InsecureVolume;
    return .{.path=path,.handle=handle,.info=info};
}
fn currentToken() !H {
    var token: H = null;
    if (OpenProcessToken(GetCurrentProcess(),8,&token)==0) return error.Security;
    return token;
}
fn refuseElevation(token: H) !void {
    var elevated: u32 = 0;
    var size: u32 = 0;
    if (GetTokenInformation(token,20,&elevated,@sizeOf(u32),&size)==0 or size != @sizeOf(u32) or elevated != 0)
        return error.Elevated;
}
fn privateDescriptor(token: H) !*anyopaque {
    var storage: [512]u8 align(@alignOf(TokenUser)) = undefined;
    var size: u32 = 0;
    if (GetTokenInformation(token,1,&storage,storage.len,&size)==0 or size < @sizeOf(TokenUser)) return error.Security;
    const user: *const TokenUser = @ptrCast(&storage);
    var sid: ?[*:0]u16 = null;
    if (ConvertSidToStringSidW(user.sid,&sid)==0) return error.Security;
    const text = sid orelse return error.Security;
    defer _ = LocalFree(@ptrCast(text));
    var sddl: a.Text = .{};
    sddl.add(w("D:P(A;OICI;FA;;;"));
    sddl.add(std.mem.span(text));
    sddl.add(w(")(A;OICI;FA;;;SY)"));
    var descriptor: ?*anyopaque = null;
    if (ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.slice().ptr,1,&descriptor,null)==0)
        return error.Security;
    return descriptor orelse error.Security;
}
fn createPrivateRoot(parent: *const Path, token: H) !struct { path: Path, handle: H, info: FileInfo } {
    const descriptor = try privateDescriptor(token);
    defer _ = LocalFree(descriptor);
    const attributes: SecurityAttributes = .{.descriptor=descriptor};
    var bytes: [16]u8 = undefined;
    if (BCryptGenRandom(null,&bytes,bytes.len,2)!=0) return error.Security;
    const hex = "0123456789abcdef";
    var name: a.Text = .{};
    name.add(w(".everon-update-"));
    for (bytes) |value| {
        const pair = [2]u16{hex[value>>4],hex[value&15]};
        name.add(&pair);
    }
    const root = try parent.child(name.slice());
    if (CreateDirectoryW(root.slice().ptr,&attributes)==0) return error.CreateStage;
    errdefer _ = RemoveDirectoryW(root.slice().ptr);
    // Keep a handle without FILE_SHARE_DELETE so the staging directory cannot
    // be renamed or substituted during preparation.
    const handle = CreateFileW(root.slice().ptr,0x80,3,null,3,0x02200000,null);
    if (handle == invalid_handle or handle == null) return error.CreateStage;
    errdefer _ = CloseHandle(handle);
    const info = try information(handle);
    if (info.attributes & 0x10 == 0) return error.CreateStage;
    const final = try canonicalHandlePath(handle);
    if (!equalPath(root.slice(),final.slice())) return error.CreateStage;
    return .{.path=root,.handle=handle,.info=info};
}
fn digest(data: []const u8) [32]u8 {
    var result: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data,&result,.{});
    return result;
}
fn writeExclusive(path: *const Path,data: []const u8,expected: [32]u8) !void {
    // No overwrite, no reparse traversal at the file, no writes/deletes by
    // other opens during write and independent readback.
    const file = CreateFileW(path.slice().ptr,0xc0000000,1,null,1,0x00200080,null);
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
        const size: u32 = @intCast(@min(data.len-written,65536));
        var n: u32 = 0;
        if (WriteFile(file,data[written..].ptr,size,&n,null)==0 or n==0 or n>size) return error.WriteStage;
        written += n;
    }
    if (FlushFileBuffers(file)==0 or SetFilePointerEx(file,0,null,0)==0) return error.WriteStage;
    var file_size: i64 = 0;
    if (GetFileSizeEx(file,&file_size)==0 or file_size<0 or @as(u64,@intCast(file_size))!=data.len) return error.WriteStage;
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var buffer: [32768]u8 = undefined;
    var count: usize = 0;
    while (true) {
        var n: u32 = 0;
        if (ReadFile(file,&buffer,buffer.len,&n,null)==0) return error.ReadStage;
        if (n==0) break;
        if (n>buffer.len or n>data.len-count) return error.ReadStage;
        hash.update(buffer[0..n]);
        count += n;
    }
    var actual: [32]u8 = undefined;
    hash.final(&actual);
    if (count!=data.len or !std.mem.eql(u8,&actual,&expected)) return error.InvalidPayload;
    success = true;
}

fn sameFile(left: FileInfo,right: FileInfo) bool {
    return left.volume==right.volume and left.index_high==right.index_high and left.index_low==right.index_low;
}
const BoundBytes = struct {
    bytes: []u8,
    info: FileInfo,
    fn deinit(self: BoundBytes) void { std.heap.page_allocator.free(self.bytes); }
};
fn readBound(path: *const Path,volume: u32,limit: usize) !BoundBytes {
    const file = CreateFileW(path.slice().ptr,0x80000000,1,null,3,0x00200000,null);
    if (file==invalid_handle or file==null) return error.ReadStage;
    defer _ = CloseHandle(file);
    const info = try information(file);
    if (info.attributes & 0x10 != 0 or info.links!=1 or info.volume!=volume) return error.FileIdentity;
    const final = try canonicalHandlePath(file);
    if (!equalPath(path.slice(),final.slice())) return error.FileIdentity;
    var size: i64 = 0;
    if (GetFileSizeEx(file,&size)==0 or size<=0 or @as(u64,@intCast(size))>limit) return error.InvalidPayload;
    const bytes = try std.heap.page_allocator.alloc(u8,@intCast(size));
    errdefer std.heap.page_allocator.free(bytes);
    var offset: usize = 0;
    while (offset<bytes.len) {
        const requested: u32 = @intCast(@min(bytes.len-offset,65536));
        var n: u32 = 0;
        if (ReadFile(file,bytes[offset..].ptr,requested,&n,null)==0 or n==0 or n>requested) return error.ReadStage;
        offset+=n;
    }
    var extra: [1]u8 = undefined;
    var count: u32 = 0;
    if (ReadFile(file,&extra,1,&count,null)==0 or count!=0) return error.InvalidPayload;
    return .{.bytes=bytes,.info=info};
}
const FileSnapshot = struct {
    info: FileInfo,
    size: usize,
    sha256: [32]u8,
};
fn snapshot(path: *const Path,volume: u32) !FileSnapshot {
    const stored = try readBound(path,volume,protocol.max_asset_bytes);
    defer stored.deinit();
    return .{.info=stored.info,.size=stored.bytes.len,.sha256=digest(stored.bytes)};
}
fn matchesSnapshot(actual: FileSnapshot,expected: FileSnapshot) bool {
    return actual.size==expected.size and std.mem.eql(u8,&actual.sha256,&expected.sha256);
}
fn unchangedFile(path: *const Path,expected: FileSnapshot) !void {
    const actual = try snapshot(path,expected.info.volume);
    if (!sameFile(actual.info,expected.info) or !matchesSnapshot(actual,expected)) return error.FileIdentity;
}
// Called only within an owned transaction. No recovery files are removed on
// failure: ReplaceFileW may leave a partially changed namespace.
fn replaceWithBackup(original: *const Path,candidate: *const Path,backup: *const Path,old: FileSnapshot,next: FileSnapshot) !void {
    if (old.info.volume!=next.info.volume or sameFile(old.info,next.info)) return error.FileIdentity;
    try unchangedFile(original,old);
    try unchangedFile(candidate,next);
    if (GetFileAttributesW(backup.slice().ptr)!=0xffffffff or GetLastError()!=2) return error.BackupExists;
    if (ReplaceFileW(original.slice().ptr,candidate.slice().ptr,backup.slice().ptr,0,null,null)==0) return error.ReplaceFailed;
    const installed = try snapshot(original,old.info.volume);
    const retained = try snapshot(backup,old.info.volume);
    if (!matchesSnapshot(installed,next) or !matchesSnapshot(retained,old)) return error.RecoveryRequired;
}
pub const Stage = struct {
    original: Path,
    original_handle: H,
    original_info: FileInfo,
    root: Path,
    root_handle: H,
    // Reopen the exact signed envelope from the protected stage. No caller
    // supplied key or target path may authorize the candidate.
    pub fn reauthenticate(self: *const Stage,current: protocol.Version) !protocol.Manifest {
        const root = try information(self.root_handle);
        const root_path = try canonicalHandlePath(self.root_handle);
        if (root.attributes & 0x10==0 or root.volume!=self.original_info.volume or
            !equalPath(root_path.slice(),self.root.slice())) return error.FileIdentity;
        const original = try information(self.original_handle);
        const original_path = try canonicalHandlePath(self.original_handle);
        if (!sameFile(original,self.original_info) or original.links!=1 or
            !equalPath(original_path.slice(),self.original.slice())) return error.FileIdentity;
        const metadata_path = try self.root.child(w("manifest.txt"));
        const signature_path = try self.root.child(w("manifest.sig"));
        const candidate_path = try self.root.child(w("candidate.exe"));
        const metadata = try readBound(&metadata_path,root.volume,1024);
        defer metadata.deinit();
        const signature = try readBound(&signature_path,root.volume,384);
        defer signature.deinit();
        const verified = try protocol.authenticatePinned(metadata.bytes,signature.bytes,current);
        const platform: protocol.Platform = switch (builtin.cpu.arch) { .x86_64=>.windows_x64,.aarch64=>.windows_arm64,else=>return error.UnsupportedArchitecture };
        const asset = verified.assets[@intFromEnum(platform)];
        const candidate = try readBound(&candidate_path,root.volume,asset.size);
        defer candidate.deinit();
        if (!protocol.matchesAsset(candidate.bytes,asset) or !protocol.validWindowsPayload(candidate.bytes,platform)) return error.InvalidPayload;
        return verified;
    }
    pub fn discard(self: *Stage) void {
        // Only these known created names, never recursive arbitrary deletion.
        for ([_][:0]const u16{w("candidate.exe"),w("manifest.txt"),w("manifest.sig")}) |name| {
            const file = self.root.child(name) catch continue;
            _ = DeleteFileW(file.slice().ptr);
        }
        if (self.root_handle != null) { _ = CloseHandle(self.root_handle); self.root_handle = null; }
        _ = RemoveDirectoryW(self.root.slice().ptr);
        if (self.original_handle != null) { _ = CloseHandle(self.original_handle); self.original_handle = null; }
    }
};

// The only production staging entry: target comes from this running module,
// and payload/metadata must independently authenticate against the pinned key.
pub fn prepare(offer: *const update.Offer,current: protocol.Version,payload: []const u8) !Stage {
    const verified = try offer.authenticate(current);
    const platform: protocol.Platform = switch (builtin.cpu.arch) { .x86_64=>.windows_x64,.aarch64=>.windows_arm64,else=>return error.UnsupportedArchitecture };
    const asset = verified.assets[@intFromEnum(platform)];
    if (!protocol.matchesAsset(payload,asset) or !protocol.validWindowsPayload(payload,platform)) return error.InvalidPayload;
    const token = try currentToken();
    defer _ = CloseHandle(token);
    try refuseElevation(token);
    const original = try currentExecutable();
    errdefer _ = CloseHandle(original.handle);
    var parent = original.path;
    parent.len = std.mem.lastIndexOfScalar(u16,parent.slice(),'\\') orelse return error.InvalidPath;
    parent.data[parent.len] = 0;
    const root = try createPrivateRoot(&parent,token);
    var stage: Stage = .{.original=original.path,.original_handle=original.handle,.original_info=original.info,.root=root.path,.root_handle=root.handle};
    // Stage owns the handles from here. Avoid closing the original twice.
    const result = prepareFiles(&stage,offer,payload,asset,root.info.volume);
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
fn prepareFiles(stage: *Stage,offer: *const update.Offer,payload: []const u8,asset: protocol.Asset,volume: u32) !void {
    if (volume != stage.original_info.volume) return error.WrongVolume;
    const candidate = try stage.root.child(w("candidate.exe"));
    const metadata = try stage.root.child(w("manifest.txt"));
    const signature = try stage.root.child(w("manifest.sig"));
    const bytes = offer.manifest_bytes[0..offer.manifest_size];
    try writeExclusive(&candidate,payload,asset.sha256);
    try writeExclusive(&metadata,bytes,digest(bytes));
    try writeExclusive(&signature,&offer.signature,digest(&offer.signature));
}

test "private stage exclusive files verify readback and reject overwrite" {
    const token = try currentToken();
    defer _ = CloseHandle(token);
    var temp: Path = .{};
    const n = GetTempPathW(temp.data.len,&temp.data);
    if (n==0 or n>=temp.data.len) return error.InvalidPath;
    temp.len = n;
    if (temp.data[temp.len-1]=='\\') { temp.len-=1; temp.data[temp.len]=0; }
    // Normalize the fixture parent using the same final-path API as staging.
    const handle = CreateFileW(temp.slice().ptr,0x80,7,null,3,0x02000000,null);
    if (handle==invalid_handle or handle==null) return error.InvalidPath;
    defer _ = CloseHandle(handle);
    const parent = try canonicalHandlePath(handle);
    const root = try createPrivateRoot(&parent,token);
    var stage: Stage = .{.original=.{},.original_handle=null,.original_info=undefined,.root=root.path,.root_handle=root.handle};
    defer stage.discard();
    const candidate = try stage.root.child(w("candidate.exe"));
    try writeExclusive(&candidate,"abc",digest("abc"));
    try std.testing.expectError(error.CreateStage,writeExclusive(&candidate,"other",digest("other")));
    const metadata = try stage.root.child(w("manifest.txt"));
    try std.testing.expectError(error.InvalidPayload,writeExclusive(&metadata,"abc",digest("abd")));
    try writeExclusive(&metadata,"abc",digest("abc"));
    const stored = try readBound(&metadata,root.info.volume,3);
    defer stored.deinit();
    try std.testing.expectEqualStrings("abc",stored.bytes);
    try std.testing.expectError(error.InvalidPayload,readBound(&metadata,root.info.volume,2));
    try std.testing.expectError(error.FileIdentity,readBound(&metadata,root.info.volume^1,3));
    try std.testing.expectError(error.InvalidPath,extendedLocalPath(w("C:\\folder\\..\\Everon.exe")));
    try std.testing.expectError(error.InvalidPath,extendedLocalPath(w("\\\\server\\share\\Everon.exe")));
    const production = &prepare;
    std.mem.doNotOptimizeAway(production);
}

test "native replacement keeps backup and rollback restores exact original bytes" {
    const token = try currentToken();
    defer _ = CloseHandle(token);
    var temp: Path = .{};
    const n = GetTempPathW(temp.data.len,&temp.data);
    if (n==0 or n>=temp.data.len) return error.InvalidPath;
    temp.len = n;
    if (temp.data[temp.len-1]=='\\') { temp.len-=1; temp.data[temp.len]=0; }
    const handle = CreateFileW(temp.slice().ptr,0x80,7,null,3,0x02000000,null);
    if (handle==invalid_handle or handle==null) return error.InvalidPath;
    defer _ = CloseHandle(handle);
    const parent = try canonicalHandlePath(handle);
    const root = try createPrivateRoot(&parent,token);
    const original = try root.path.child(w("original file.exe"));
    const candidate = try root.path.child(w("candidate.exe"));
    const backup = try root.path.child(w("backup.exe"));
    const rejected = try root.path.child(w("rejected.exe"));
    defer {
        for ([_]*const Path{&original,&candidate,&backup,&rejected}) |path| _ = DeleteFileW(path.slice().ptr);
        _ = CloseHandle(root.handle);
        _ = RemoveDirectoryW(root.path.slice().ptr);
    }
    try writeExclusive(&original,"old binary",digest("old binary"));
    try writeExclusive(&candidate,"new binary",digest("new binary"));
    const old = try snapshot(&original,root.info.volume);
    const next = try snapshot(&candidate,root.info.volume);
    // A changed identity/digest or pre-existing backup must never be replaced.
    var wrong = next;
    wrong.sha256[0]^=1;
    try std.testing.expectError(error.FileIdentity,replaceWithBackup(&original,&candidate,&backup,old,wrong));
    try writeExclusive(&backup,"retain",digest("retain"));
    try std.testing.expectError(error.BackupExists,replaceWithBackup(&original,&candidate,&backup,old,next));
    try std.testing.expect(DeleteFileW(backup.slice().ptr)!=0);
    {
        const locked = CreateFileW(original.slice().ptr,0x80000000,1,null,3,0x00200000,null);
        if (locked==invalid_handle or locked==null) return error.InvalidPath;
        defer _ = CloseHandle(locked);
        try std.testing.expectError(error.ReplaceFailed,replaceWithBackup(&original,&candidate,&backup,old,next));
    }
    try unchangedFile(&original,old);
    try unchangedFile(&candidate,next);
    try replaceWithBackup(&original,&candidate,&backup,old,next);
    const installed = try snapshot(&original,root.info.volume);
    const retained = try snapshot(&backup,root.info.volume);
    try std.testing.expect(matchesSnapshot(installed,next));
    try std.testing.expect(matchesSnapshot(retained,old));
    // The same native operation restores the old bytes while retaining the
    // rejected candidate for diagnosis; never delete the only known backup.
    try replaceWithBackup(&original,&backup,&rejected,installed,retained);
    try std.testing.expect(matchesSnapshot(try snapshot(&original,root.info.volume),old));
    try std.testing.expect(matchesSnapshot(try snapshot(&rejected,root.info.volume),next));
}
