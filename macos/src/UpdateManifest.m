#import "UpdateManifest.h"
#import <Security/Security.h>

static BOOL parseDecimal(NSString *text, NSUInteger limit, NSUInteger *out) {
    if (text.length == 0 || (text.length > 1 && [text characterAtIndex:0] == '0')) return NO;
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < '0' || c > '9') return NO;
        NSUInteger digit = c - '0';
        if (digit > limit || n > (limit - digit) / 10) return NO;
        n = n * 10 + digit;
    }
    *out = n;
    return YES;
}
static NSArray<NSNumber *> *versionParts(NSString *text) {
    NSArray<NSString *> *parts = [text componentsSeparatedByString:@"."];
    if (parts.count != 3) return nil;
    NSMutableArray<NSNumber *> *result = [NSMutableArray arrayWithCapacity:3];
    for (NSString *part in parts) {
        NSUInteger n;
        if (!parseDecimal(part, 65535, &n)) return nil;
        [result addObject:@(n)];
    }
    return result;
}
BOOL EveronVersionNewer(NSString *candidate, NSString *current) {
    NSArray<NSNumber *> *a = versionParts(candidate), *b = versionParts(current);
    if (!a || !b) return NO;
    for (NSUInteger i = 0; i < 3; i++) {
        NSComparisonResult r = [a[i] compare:b[i]];
        if (r != NSOrderedSame) return r == NSOrderedDescending;
    }
    return NO;
}
static BOOL lowerHex(NSString *text, NSUInteger length) {
    if (text.length != length) return NO;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [text characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return NO;
    }
    return YES;
}
static NSString *field(NSString *line, NSString *prefix) {
    return [line hasPrefix:prefix] ? [line substringFromIndex:prefix.length] : nil;
}
NSDictionary<NSString *, id> *EveronParseUpdateManifest(NSData *data) {
    if (data.length == 0 || data.length > 1024) return nil;
    const unsigned char *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) if (bytes[i] != '\n' && (bytes[i] < 32 || bytes[i] > 126)) return nil;
    NSString *text = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    if (lines.count != 7 || ![lines[0] isEqualToString:@"everon-update-v1"] || lines[6].length != 0) return nil;
    NSString *version = field(lines[1], @"version="), *commit = field(lines[2], @"commit=");
    if (!versionParts(version) || !lowerHex(commit, 40)) return nil;
    NSArray<NSString *> *names = @[@"windows-x64", @"windows-arm64", @"macos-universal"];
    NSMutableDictionary *assets = [NSMutableDictionary dictionaryWithCapacity:3];
    for (NSUInteger i = 0; i < names.count; i++) {
        NSString *value = field(lines[i+3], [names[i] stringByAppendingString:@"="]);
        NSArray<NSString *> *parts = [value componentsSeparatedByString:@":"];
        NSUInteger size;
        if (parts.count != 2 || !parseDecimal(parts[0], 32 * 1024 * 1024, &size) || size == 0 || !lowerHex(parts[1], 64)) return nil;
        assets[names[i]] = @{@"size": @(size), @"sha256": parts[1]};
    }
    return @{@"version": version, @"commit": commit, @"assets": [assets copy]};
}

BOOL EveronVerifyUpdateSignature(NSData *data, NSData *signature, NSData *modulus) {
    if (data.length == 0 || data.length > 1024 || signature.length != 384 || modulus.length != 384) return NO;
    const unsigned char *bytes = modulus.bytes;
    if (bytes[0] < 128 || (bytes[383] & 1) == 0) return NO;
    // Fixed canonical DER RSAPublicKey: 3072-bit positive modulus and exponent 65537.
    const unsigned char prefix[] = {0x30,0x82,0x01,0x8a,0x02,0x82,0x01,0x81,0x00};
    const unsigned char exponent[] = {0x02,0x03,0x01,0x00,0x01};
    NSMutableData *der = [NSMutableData dataWithBytes:prefix length:sizeof(prefix)];
    [der appendData:modulus];
    [der appendBytes:exponent length:sizeof(exponent)];
    NSDictionary *attributes = @{(__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA,
                                  (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPublic,
                                  (__bridge id)kSecAttrKeySizeInBits: @3072};
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)der, (__bridge CFDictionaryRef)attributes, NULL);
    if (!key) return NO;
    BOOL valid = SecKeyVerifySignature(key, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256,
                                        (__bridge CFDataRef)data, (__bridge CFDataRef)signature, NULL);
    CFRelease(key);
    return valid;
}
NSDictionary<NSString *, id> *EveronAuthenticateUpdateManifest(NSData *data, NSData *signature, NSData *modulus, NSString *currentVersion) {
    if (!EveronVerifyUpdateSignature(data, signature, modulus)) return nil;
    NSDictionary *manifest = EveronParseUpdateManifest(data);
    if (!manifest || !EveronVersionNewer(manifest[@"version"], currentVersion)) return nil;
    return manifest;
}

#ifndef EVERON_UPDATE_PUBLIC_MODULUS
#error "Update public key must come from the shared source file"
#endif

NSDictionary<NSString *, id> *EveronAuthenticatePinnedManifest(NSData *data, NSData *signature, NSString *currentVersion) {
    NSString *hex = @EVERON_UPDATE_PUBLIC_MODULUS;
    if (!lowerHex(hex, 768)) return nil;
    NSMutableData *modulus = [NSMutableData dataWithLength:384];
    unsigned char *bytes = modulus.mutableBytes;
    for (NSUInteger i = 0; i < modulus.length; i++) {
        unichar a = [hex characterAtIndex:2*i], b = [hex characterAtIndex:2*i+1];
        unsigned int high = a <= '9' ? a - '0' : a - 'a' + 10;
        unsigned int low = b <= '9' ? b - '0' : b - 'a' + 10;
        bytes[i] = (unsigned char)((high << 4) | low);
    }
    return EveronAuthenticateUpdateManifest(data, signature, modulus, currentVersion);
}

NSString *EveronParseLatestRelease(NSData *data) {
    if (data.length == 0 || data.length > 512 * 1024) return nil;
    id raw = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![raw isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *release = raw;
    id draft = release[@"draft"], prerelease = release[@"prerelease"], tag = release[@"tag_name"];
    if (![draft isKindOfClass:NSNumber.class] || ![prerelease isKindOfClass:NSNumber.class] ||
        CFGetTypeID((__bridge CFTypeRef)draft) != CFBooleanGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)prerelease) != CFBooleanGetTypeID() ||
        [draft boolValue] || [prerelease boolValue] || ![tag isKindOfClass:NSString.class] ||
        ![tag hasPrefix:@"v"]) return nil;
    NSString *version = [tag substringFromIndex:1];
    return versionParts(version) ? version : nil;
}
