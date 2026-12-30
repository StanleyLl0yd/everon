const std = @import("std");
const a = @import("win32.zig");
const H = a.Handle;
const w = a.w;

pub const Version = [3]u16;
pub const max_asset_bytes: u32 = 32 * 1024 * 1024;
pub const Platform = enum { windows_x64, windows_arm64, macos_universal };
pub const native_platform: ?Platform = switch (@import("builtin").cpu.arch) {
    .x86_64 => .windows_x64,
    .aarch64 => .windows_arm64,
    else => null,
};
pub const Asset = struct { size: u32, sha256: [32]u8 };
pub const Manifest = struct { version: Version, commit: [40]u8, assets: [3]Asset };

fn decimal(text: []const u8, limit: u32) !u32 {
    if (text.len == 0 or (text.len > 1 and text[0] == '0')) return error.InvalidManifest;
    var n: u32 = 0;
    for (text) |c| {
        if (c < '0' or c > '9') return error.InvalidManifest;
        const digit: u32 = c - '0';
        if (digit > limit or n > (limit - digit) / 10) return error.InvalidManifest;
        n = n * 10 + digit;
    }
    return n;
}
pub fn parseVersion(text: []const u8) !Version {
    var parts = std.mem.splitScalar(u8, text, '.');
    var result: Version = undefined;
    for (&result) |*part| part.* = @intCast(try decimal(parts.next() orelse return error.InvalidManifest, 65535));
    if (parts.next() != null) return error.InvalidManifest;
    return result;
}
pub fn newer(candidate: Version, current: Version) bool {
    for (candidate, current) |c, v| {
        if (c != v) return c > v;
    }
    return false;
}
fn lowerHex(c: u8) bool {
    return (c >= '0' and c <= '9') or (c >= 'a' and c <= 'f');
}
fn readHex(comptime n: usize, text: []const u8) ![n]u8 {
    if (text.len != n * 2) return error.InvalidManifest;
    for (text) |c| if (!lowerHex(c)) return error.InvalidManifest;
    var bytes: [n]u8 = undefined;
    _ = try std.fmt.hexToBytes(&bytes, text);
    return bytes;
}
fn field(lines: *std.mem.SplitIterator(u8, .scalar), prefix: []const u8) ![]const u8 {
    const line = lines.next() orelse return error.InvalidManifest;
    if (!std.mem.startsWith(u8, line, prefix)) return error.InvalidManifest;
    return line[prefix.len..];
}
pub fn parse(data: []const u8) !Manifest {
    if (data.len > 1024) return error.InvalidManifest;
    var lines = std.mem.splitScalar(u8, data, '\n');
    if (!std.mem.eql(u8, lines.next() orelse return error.InvalidManifest, "everon-update-v1")) return error.InvalidManifest;
    const version = try parseVersion(try field(&lines, "version="));
    const commit = try field(&lines, "commit=");
    if (commit.len != 40) return error.InvalidManifest;
    for (commit) |c| if (!lowerHex(c)) return error.InvalidManifest;
    var result: Manifest = .{ .version = version, .commit = commit[0..40].*, .assets = undefined };
    for ([_][]const u8{ "windows-x64=", "windows-arm64=", "macos-universal=" }, &result.assets) |prefix, *asset| {
        const value = try field(&lines, prefix);
        const sep = std.mem.indexOfScalar(u8, value, ':') orelse return error.InvalidManifest;
        const size = try decimal(value[0..sep], max_asset_bytes);
        if (size == 0) return error.InvalidManifest;
        asset.* = .{ .size = size, .sha256 = try readHex(32, value[sep + 1 ..]) };
    }
    if (!std.mem.eql(u8, lines.next() orelse return error.InvalidManifest, "") or lines.next() != null) return error.InvalidManifest;
    return result;
}

pub fn matchesAsset(data: []const u8, asset: Asset) bool {
    if (asset.size == 0 or asset.size > max_asset_bytes or data.len != asset.size) return false;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.mem.eql(u8, &digest, &asset.sha256);
}

// Validate the executable kind and machine before any staging/replacement.
// The signed digest remains the authority for the exact bytes.
pub fn validWindowsPayload(data: []const u8, platform: Platform) bool {
    const machine: u16 = switch (platform) {
        .windows_x64 => 0x8664,
        .windows_arm64 => 0xaa64,
        else => return false,
    };
    if (data.len < 64 or !std.mem.eql(u8, data[0..2], "MZ")) return false;
    const offset: usize = std.mem.readInt(u32, data[60..64], .little);
    if (offset < 64 or offset > data.len - 24) return false;
    const header = data[offset..];
    if (!std.mem.eql(u8, header[0..4], "PE\x00\x00") or std.mem.readInt(u16, header[4..6], .little) != machine) return false;
    const sections = std.mem.readInt(u16, header[6..8], .little);
    const optional: usize = std.mem.readInt(u16, header[20..22], .little);
    const flags = std.mem.readInt(u16, header[22..24], .little);
    if (sections == 0 or sections > 96 or flags & 2 == 0 or flags & 0x2000 != 0 or
        optional < 112 or optional > header.len - 24) return false;
    if (header.len - 24 - optional < @as(usize, sections) * 40) return false;
    return std.mem.readInt(u16, header[24..26], .little) == 0x20b and std.mem.readInt(u16, header[92..94], .little) == 2;
}

test "payload size hash and PE target must all agree" {
    var bytes: [256]u8 = @splat(0);
    bytes[0..2].* = "MZ".*;
    std.mem.writeInt(u32, bytes[60..64], 64, .little);
    bytes[64..68].* = "PE\x00\x00".*;
    std.mem.writeInt(u16, bytes[68..70], 0x8664, .little);
    std.mem.writeInt(u16, bytes[70..72], 1, .little);
    std.mem.writeInt(u16, bytes[84..86], 112, .little);
    std.mem.writeInt(u16, bytes[86..88], 2, .little);
    std.mem.writeInt(u16, bytes[88..90], 0x20b, .little);
    std.mem.writeInt(u16, bytes[156..158], 2, .little);
    var asset: Asset = .{ .size = bytes.len, .sha256 = undefined };
    std.crypto.hash.sha2.Sha256.hash(&bytes, &asset.sha256, .{});
    try std.testing.expect(matchesAsset(&bytes, asset));
    try std.testing.expect(validWindowsPayload(&bytes, .windows_x64));
    try std.testing.expect(!validWindowsPayload(&bytes, .windows_arm64));
    try std.testing.expect(!validWindowsPayload(&bytes, .macos_universal));
    try std.testing.expect(!matchesAsset(bytes[0..255], asset));
    bytes[255] = 1;
    try std.testing.expect(!matchesAsset(&bytes, asset));
    std.mem.writeInt(u32, bytes[60..64], 0xffffffff, .little);
    try std.testing.expect(!validWindowsPayload(&bytes, .windows_x64));
}

const PaddingInfo = extern struct { algorithm: a.Wide };
extern "bcrypt" fn BCryptOpenAlgorithmProvider(*H, a.Wide, ?a.Wide, u32) callconv(.c) i32;
extern "bcrypt" fn BCryptCloseAlgorithmProvider(H, u32) callconv(.c) i32;
extern "bcrypt" fn BCryptImportKeyPair(H, H, a.Wide, *H, [*]const u8, u32, u32) callconv(.c) i32;
extern "bcrypt" fn BCryptDestroyKey(H) callconv(.c) i32;
extern "bcrypt" fn BCryptVerifySignature(H, *const PaddingInfo, [*]const u8, u32, [*]const u8, u32, u32) callconv(.c) i32;

// RSA-3072 with fixed public exponent 65537, PKCS#1 v1.5 / SHA-256.
// Windows CNG imports the documented BCRYPT_RSAPUBLIC_BLOB; no custom crypto.
pub fn verify(data: []const u8, signature: []const u8, modulus: [384]u8) bool {
    if (data.len == 0 or data.len > 1024 or signature.len != 384 or modulus[0] < 128 or modulus[383] & 1 == 0) return false;
    var algorithm: H = null;
    if (BCryptOpenAlgorithmProvider(&algorithm, w("RSA"), null, 0) != 0) return false;
    defer _ = BCryptCloseAlgorithmProvider(algorithm, 0);
    var blob: [24 + 3 + 384]u8 = @splat(0);
    for ([_]u32{ 0x31415352, 3072, 3, 384, 0, 0 }, 0..) |value, i| {
        std.mem.writeInt(u32, blob[i * 4 ..][0..4], value, .little);
    }
    blob[24..27].* = .{ 1, 0, 1 };
    blob[27..].* = modulus;
    var key: H = null;
    if (BCryptImportKeyPair(algorithm, null, w("RSAPUBLICBLOB"), &key, &blob, blob.len, 0) != 0) return false;
    defer _ = BCryptDestroyKey(key);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    const padding: PaddingInfo = .{ .algorithm = w("SHA256") };
    return BCryptVerifySignature(key, &padding, &digest, digest.len, signature.ptr, @intCast(signature.len), 2) == 0;
}
pub fn authenticated(data: []const u8, signature: []const u8, modulus: [384]u8, current: Version) !Manifest {
    if (!verify(data, signature, modulus)) return error.InvalidSignature;
    const result = try parse(data);
    if (!newer(result.version, current)) return error.NotNewer;
    return result;
}

// Single public source key, shared with the macOS build and release signer.
// An unprovisioned checkout can test the protocol but cannot authenticate production updates.
const pinned_key_text = @embedFile("update_public_key.hex");
fn pinnedModulus() ![384]u8 {
    if (pinned_key_text.len != 769 or pinned_key_text[pinned_key_text.len - 1] != '\n') return error.SigningKeyUnavailable;
    return readHex(384, pinned_key_text[0 .. pinned_key_text.len - 1]) catch error.SigningKeyUnavailable;
}
pub fn authenticatePinned(data: []const u8, signature: []const u8, current: Version) !Manifest {
    const modulus = try pinnedModulus();
    return authenticated(data, signature, modulus, current);
}

test "embedded publisher key is canonical or explicitly unconfigured" {
    if (std.mem.eql(u8, pinned_key_text, "UNCONFIGURED\n")) {
        try std.testing.expectError(error.SigningKeyUnavailable, pinnedModulus());
        return;
    }
    const modulus = try pinnedModulus();
    try std.testing.expect(modulus[0] >= 128);
    try std.testing.expect(modulus[383] & 1 == 1);
}

const fixture = "everon-update-v1\nversion=3.3.1\ncommit=0123456789abcdef0123456789abcdef01234567\nwindows-x64=967168:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\nwindows-arm64=851456:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\nmacos-universal=1170588:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc\n";
test "signed manifest fixture and rejection of changed bytes, signatures, key, version" {
    const modulus = try readHex(384, "96ceb7d8c5a9293e2012ef7b019391722bc858d3b96c36a8b35006a56655cc53dcb2ca1540457aaa6b1ab0b14926b2df27b6f48abb94d23f49d9f5d9e1a7d083c561d8e4bdf434952ffb9a815659f25013684e88c5c4ce032125462dc2c1fc9b55f5b9dbbe4ed79d21e7174301018b24b64d7bca91cdd79ae28989dd42213095dde6e67ab10941e405a9daf789eebd0f78be7d5d47595401664ef06ee179d3392c9fbfe4ca91684625c96571020b9eb361b7af83cbc61eef898a4b78434d3f10d97c48cb440121da022bdb9dc2986b849d8f6771d5aa690e2457ab03585a6228244387897dbfaefd39c5641981e3769c0bf79f7a63476e40fde57b3e2182a51e161fe04d1dab6a9a27cfd71a46009af4e6db8decd11fcc8d343a878ab93a68928d8461e32d693678375bc4b50bb73935517468d2303a2b065651a4e4f863c81eb70183a28cbb362c7561520e8883ff2057cf7e69c1023ea797368df3d0c019bc7356239aaa951a458f733cd2953c4713c862f944c863b1423f301f1d366d5779");
    const signature = try readHex(384, "358005d962d66620b8ce5a526537fea2cf8aa5682dfe88c58ab4bfd936e922ff55e84b2e64e57ba716eb45cb997efd3088da6a7a4fa8e1162a0b4def959e6f7a84bc03489aedb8bb77d4ce8d60c1e6708969152e7404d23ceeb418d99f6d9ddd952f1ac6a9cc070879abb31736cc495d4d4ada9488078163e6c49149f6270093c7386115546bbd0caafc2085d0188d427debb16e94760a6a5d8452f0652f58d0560ea601ef5c02b244bdebab48d298e8c2ecbf8ba3b6904853aa6a0a3b3c41439ab92aaa2f1af889d72cccb9f19f96cc957bbf0f9e9541674ae8f5a0c336e0962a823e91abbd344e75cbaa4aebd64bc08a8ea1c6568e10dffe8f7abb0bdc62f1a7ff71777e2afecaf89277c126e660a76bf3aa58ddaef967a54f5b485e24415205347c95b4b01256915031eba3517ca2a400a3fec32f821fafc26865543762dffb1ebc693489017ad3fb505cd025ebe8c2703e0e7a6722e650a0ecbc0bd34946e9ff8da691ce39bea21dd26b179084ed28494c808c1abaa216903ddbdfd2ec4c");
    const result = try authenticated(fixture, &signature, modulus, .{ 3, 3, 0 });
    try std.testing.expectEqual(Version{ 3, 3, 1 }, result.version);
    // A public fixture must never be accepted as a production update.
    if (authenticatePinned(fixture, &signature, .{ 3, 3, 0 })) |_| return error.TestKeyTrusted else |_| {}
    try std.testing.expectEqual(@as(u32, 851456), result.assets[1].size);
    try std.testing.expectError(error.NotNewer, authenticated(fixture, &signature, modulus, .{ 3, 3, 1 }));
    try std.testing.expectError(error.NotNewer, authenticated(fixture, &signature, modulus, .{ 3, 4, 0 }));
    var changed = fixture[0..fixture.len].*;
    changed[0] = 'x';
    try std.testing.expect(!verify(&changed, &signature, modulus));
    var bad_signature = signature;
    bad_signature[0] ^= 1;
    try std.testing.expect(!verify(fixture, &bad_signature, modulus));
    var bad_key = modulus;
    bad_key[1] ^= 1;
    try std.testing.expect(!verify(fixture, &signature, bad_key));
    try std.testing.expect(!verify(fixture, signature[0..383], modulus));
    try std.testing.expectError(error.InvalidManifest, parse(fixture[0 .. fixture.len - 1]));
    try std.testing.expectError(error.InvalidManifest, parse(fixture ++ "\n"));
}
test "strict numeric stable versions" {
    for ([_][]const u8{ "", "v3.3.1", "3.03.1", "3.3.1-beta", "3.3", "3.3.1.0", "65536.0.0", "1.0.-1", "1.0.+1", "1.0.1 " }) |value|
        try std.testing.expectError(error.InvalidManifest, parseVersion(value));
    try std.testing.expect(newer(try parseVersion("3.10.0"), try parseVersion("3.9.9")));
    try std.testing.expect(!newer(try parseVersion("3.9.9"), try parseVersion("3.10.0")));
}
