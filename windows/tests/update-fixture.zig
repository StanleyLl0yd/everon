// Imported only in the temporary old acceptance build, never in production.
const std=@import("std");
const a=@import("win32.zig");
const protocol=@import("update_manifest.zig");
const update=@import("update_check.zig");
const install=@import("update_stage.zig");
const cfg=@import("settings.zig");
const H=a.Handle;
const w=a.w;
const invalid: H=@ptrFromInt(std.math.maxInt(usize));
extern "kernel32" fn GetFileAttributesW(a.Wide) callconv(.c) u32;
extern "kernel32" fn GetLastError() callconv(.c) u32;
extern "kernel32" fn DeleteFileW(a.Wide) callconv(.c) i32;
extern "kernel32" fn CreateFileW(a.Wide,u32,u32,?*anyopaque,u32,u32,H) callconv(.c) H;
extern "kernel32" fn CloseHandle(H) callconv(.c) i32;
extern "kernel32" fn GetFileSizeEx(H,*i64) callconv(.c) i32;
extern "kernel32" fn ReadFile(H,[*]u8,u32,*u32,?*anyopaque) callconv(.c) i32;
extern "kernel32" fn WriteFile(H,[*]const u8,u32,*u32,?*anyopaque) callconv(.c) i32;
extern "kernel32" fn GetCurrentProcessId() callconv(.c) u32;
fn read(name:a.Wide,limit:usize) ![]u8 {
    const file=CreateFileW(name,0x80000000,1,null,3,0x80,null);
    if (file==null or file==invalid) return error.FixtureRead;
    defer _=CloseHandle(file);
    var size:i64=0;
    if (GetFileSizeEx(file,&size)==0 or size<=0 or @as(u64,@intCast(size))>limit) return error.FixtureRead;
    const bytes=try std.heap.page_allocator.alloc(u8,@intCast(size));
    errdefer std.heap.page_allocator.free(bytes);
    var offset:usize=0;
    while (offset<bytes.len) {
        const requested:u32=@intCast(@min(bytes.len-offset,65536));
        var n:u32=0;
        if (ReadFile(file,bytes[offset..].ptr,requested,&n,null)==0 or n==0 or n>requested) return error.FixtureRead;
        offset+=n;
    }
    return bytes;
}
pub fn recordError(err:anyerror) void {
    const file=CreateFileW(w("fixture-error"),0x40000000,1,null,1,0x80,null);
    if (file==null or file==invalid) return;
    defer _=CloseHandle(file);
    const message=@errorName(err);
    var n:u32=0;
    _=WriteFile(file,message.ptr,@intCast(message.len),&n,null);
}
fn recordPid() !void {
    const file=CreateFileW(w("fixture-started"),0x40000000,1,null,1,0x80,null);
    if (file==null or file==invalid) return error.FixtureWrite;
    defer _=CloseHandle(file);
    var bytes:[4]u8=undefined;
    std.mem.writeInt(u32,&bytes,GetCurrentProcessId(),.little);
    var n:u32=0;
    if (WriteFile(file,&bytes,bytes.len,&n,null)==0 or n!=bytes.len) return error.FixtureWrite;
}
pub fn expectedAutoStart() !bool {
    if (GetFileAttributesW(w("fixture-autostart-enabled"))!=0xffffffff) return true;
    if (GetLastError()==2) return false;
    return error.FixtureRead;
}
pub fn run(current:protocol.Version,settings:*cfg.Settings) !bool {
    if (GetFileAttributesW(w("fixture-request"))==0xffffffff) {
        if (GetLastError()==2) return false;
        return error.FixtureRead;
    }
    if (DeleteFileW(w("fixture-request"))==0) return error.FixtureRead;
    try recordPid();
    if (!settings.save(cfg.path)) return error.FixtureState;
    const manifest=try read(w("everon-update-v1.txt"),1024);
    defer std.heap.page_allocator.free(manifest);
    const signature=try read(w("everon-update-v1.sig"),384);
    defer std.heap.page_allocator.free(signature);
    const payload=try read(w("candidate-fixture.exe"),protocol.max_asset_bytes);
    defer std.heap.page_allocator.free(payload);
    if (signature.len!=384) return error.FixtureRead;
    var offer:update.Offer=.{.manifest_size=@intCast(manifest.len),.signature=signature[0..384].*};
    @memcpy(offer.manifest_bytes[0..manifest.len],manifest);
    var stage=try install.prepare(&offer,current,payload);
    errdefer stage.discard();
    try install.startHelper(&stage,current);
    return true;
}
