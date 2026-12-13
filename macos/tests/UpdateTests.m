#import "UpdateManifest.h"
#import "UpdateCheck.h"
#import "UpdateSchedule.h"
#import "UpdateStage.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

static void check(BOOL condition, const char *name) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", name); exit(1); }
    printf("PASS: %s\n", name);
}
static NSData *hex(NSString *text) {
    NSMutableData *data = [NSMutableData dataWithLength:text.length / 2];
    unsigned char *bytes = data.mutableBytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        unsigned int n = 0;
        NSScanner *scanner = [NSScanner scannerWithString:[text substringWithRange:NSMakeRange(i * 2, 2)]];
        if (![scanner scanHexInt:&n]) return nil;
        bytes[i] = (unsigned char)n;
    }
    return data;
}
static NSURL *privateRoot(void) {
    NSString *pattern = [NSTemporaryDirectory() stringByAppendingPathComponent:@"everon-archive-test-XXXXXX"];
    char *buffer = strdup(pattern.fileSystemRepresentation);
    if (!buffer || !mkdtemp(buffer)) { free(buffer); return nil; }
    NSURL *root = [NSURL fileURLWithFileSystemRepresentation:buffer isDirectory:YES relativeToURL:nil];
    free(buffer);
    return root;
}
static void testBundleSwap(void) {
    NSURL *parent = privateRoot();
    check(parent != nil, "private swap fixture");
    NSURL *stage = [parent URLByAppendingPathComponent:@"stage" isDirectory:YES];
    NSURL *original = [parent URLByAppendingPathComponent:@"Renamed Everon.app" isDirectory:YES];
    NSURL *candidate = [stage URLByAppendingPathComponent:@"Everon.app" isDirectory:YES];
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSURL *directory in @[stage, original, candidate])
        check([fm createDirectoryAtURL:directory withIntermediateDirectories:NO
                            attributes:@{NSFilePosixPermissions: @0700} error:NULL], "create swap fixture");
    NSData *old = [@"old" dataUsingEncoding:NSASCIIStringEncoding];
    NSData *next = [@"new" dataUsingEncoding:NSASCIIStringEncoding];
    check([old writeToURL:[original URLByAppendingPathComponent:@"marker"] options:0 error:NULL], "original fixture bytes");
    check([next writeToURL:[candidate URLByAppendingPathComponent:@"marker"] options:0 error:NULL], "candidate fixture bytes");
    int p = open(parent.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int s = open(stage.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int o = open(original.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    int c = open(candidate.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    check(p >= 0 && s >= 0 && o >= 0 && c >= 0, "open bound swap directories");
    check(EveronSwapUpdateBundles(p, "../Renamed Everon.app", s, o, c) == EveronBundleNotSwapped, "reject nonlocal original name");
    check(EveronSwapUpdateBundles(p, "Renamed Everon.app", s, c, o) == EveronBundleNotSwapped, "reject wrong directory identity");
    if (geteuid() != 0) {
        check(fchmod(p, 0500) == 0, "make disposable parent unwritable");
        EveronBundleSwapResult refused = EveronSwapUpdateBundles(p, "Renamed Everon.app", s, o, c);
        check(fchmod(p, 0700) == 0, "restore parent permissions");
        check(refused == EveronBundleNotSwapped, "unwritable parent refuses bundle exchange");
        check([[NSData dataWithContentsOfURL:[original URLByAppendingPathComponent:@"marker"]] isEqual:old] &&
              [[NSData dataWithContentsOfURL:[candidate URLByAppendingPathComponent:@"marker"]] isEqual:next],
              "unwritable parent preserves both bundles");
    }
    check(EveronSwapUpdateBundles(p, "Renamed Everon.app", s, o, c) == EveronBundleSwapped, "atomic native bundle exchange");
    check([[NSData dataWithContentsOfURL:[original URLByAppendingPathComponent:@"marker"]] isEqual:next] &&
          [[NSData dataWithContentsOfURL:[candidate URLByAppendingPathComponent:@"marker"]] isEqual:old], "new bundle installed and original retained");
    check(EveronSwapUpdateBundles(p, "Renamed Everon.app", s, c, o) == EveronBundleSwapped, "atomic native rollback");
    check([[NSData dataWithContentsOfURL:[original URLByAppendingPathComponent:@"marker"]] isEqual:old] &&
          [[NSData dataWithContentsOfURL:[candidate URLByAppendingPathComponent:@"marker"]] isEqual:next], "exact original restored and candidate retained");
    close(c); close(o); close(s); close(p);
    check([fm removeItemAtURL:parent error:NULL], "remove disposable swap fixture");
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 4 && (!strcmp(argv[1],"--verify-archive") || !strcmp(argv[1],"--reject-archive"))) {
            BOOL accept = !strcmp(argv[1],"--verify-archive");
            NSData *archive = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];
            NSURL *root = privateRoot();
            BOOL ok = root && EveronExtractUpdateBundle(archive,[NSString stringWithUTF8String:argv[3]],root);
            if (root) [NSFileManager.defaultManager removeItemAtURL:root error:NULL];
            check(root != nil && archive != nil && ok == accept,accept ? "real packaged Universal 2 archive extracts and validates" : "reject malformed or unexpected ZIP");
            return 0;
        }
        check(argc == 1,"test invocation");
        testBundleSwap();
        NSData *payload = [@"abc" dataUsingEncoding:NSASCIIStringEncoding];
        NSString *digest = @"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        check(EveronMatchesUpdateAsset(payload,3,digest), "exact signed payload bytes");
        check(!EveronMatchesUpdateAsset(payload,4,digest), "wrong payload size");
        check(!EveronMatchesUpdateAsset([@"abd" dataUsingEncoding:NSASCIIStringEncoding],3,digest), "wrong payload digest");
        check(!EveronMatchesUpdateAsset(payload,3,[digest uppercaseString]), "noncanonical digest");
        uint64_t now = EveronUpdateDayMs * 100;
        check(EveronUpdateInitialDelay(0, now) == 0, "first launch due");
        check(EveronUpdateInitialDelay(now - EveronUpdateDayMs, now) == 0, "missed day due");
        check(EveronUpdateInitialDelay(now - 100, now) == EveronUpdateDayMs - 100, "restart preserves interval");
        check(EveronUpdateInitialDelay(now + EveronUpdateDayMs * 10, now) == EveronUpdateDayMs, "future timestamp bounded");
        EveronUpdateSchedule *schedule = [EveronUpdateSchedule new];
        [schedule restoreLast:now-100 now:now tick:500];
        check(![schedule startAutomatic:YES manual:NO tick:500], "not due");
        check(![schedule startAutomatic:NO manual:NO tick:500+EveronUpdateDayMs], "disabled");
        check([schedule startAutomatic:YES manual:NO tick:500+EveronUpdateDayMs], "due after sleep");
        check(![schedule startAutomatic:YES manual:YES tick:501+EveronUpdateDayMs] && schedule.manual, "coalesce manual");
        check([schedule completeAt:520+EveronUpdateDayMs], "manual result");
        check([schedule remainingAt:520+EveronUpdateDayMs] == EveronUpdateDayMs, "complete resets interval");
        check([schedule reconciledAttemptAt:now tick:1520+EveronUpdateDayMs] == now-1000, "clock reconciliation");
        check([schedule startAutomatic:NO manual:YES tick:2520+EveronUpdateDayMs], "manual independent of preference");
        check([schedule completeAt:2521+EveronUpdateDayMs], "manual complete");
        NSData *latest = [@"{\"tag_name\":\"v3.10.0\",\"draft\":false,\"prerelease\":false,\"ignored\":\"https://example.invalid\"}" dataUsingEncoding:NSUTF8StringEncoding];
        check([EveronParseLatestRelease(latest) isEqualToString:@"3.10.0"], "stable release discovery");
        for (NSString *bad in @[@"{}", @"[]", @"{\"tag_name\":\"v3.3.1-rc1\",\"draft\":false,\"prerelease\":false}", @"{\"tag_name\":\"v3.3.1\",\"draft\":true,\"prerelease\":false}", @"{\"tag_name\":\"v3.3.1\",\"draft\":0,\"prerelease\":false}"]) {
            check(!EveronParseLatestRelease([bad dataUsingEncoding:NSUTF8StringEncoding]), "reject invalid release metadata");
        }
        check(EveronAllowedAssetRedirect([NSURL URLWithString:@"https://release-assets.githubusercontent.com/example?key=abc"]), "official asset host");
        for (NSString *bad in @[@"http://release-assets.githubusercontent.com/x", @"https://release-assets.githubusercontent.com.evil.example/x", @"https://release-assets.githubusercontent.com@evil.example/x", @"https://release-assets.githubusercontent.com:443/x", @"https://release-assets.githubusercontent.com/x#fragment", @"https://github.com/x"]) {
            check(!EveronAllowedAssetRedirect([NSURL URLWithString:bad]), "reject asset redirect");
        }
        check(EveronVersionNewer(@"3.10.0", @"3.9.9"), "numeric version order");
        check(!EveronVersionNewer(@"3.9.9", @"3.10.0"), "reject downgrade");
        NSData *manifest = [@"everon-update-v1\nversion=3.3.1\ncommit=0123456789abcdef0123456789abcdef01234567\nwindows-x64=967168:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\nwindows-arm64=851456:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\nmacos-universal=1170588:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc\n" dataUsingEncoding:NSASCIIStringEncoding];
        NSData *modulus = hex(@"96ceb7d8c5a9293e2012ef7b019391722bc858d3b96c36a8b35006a56655cc53dcb2ca1540457aaa6b1ab0b14926b2df27b6f48abb94d23f49d9f5d9e1a7d083c561d8e4bdf434952ffb9a815659f25013684e88c5c4ce032125462dc2c1fc9b55f5b9dbbe4ed79d21e7174301018b24b64d7bca91cdd79ae28989dd42213095dde6e67ab10941e405a9daf789eebd0f78be7d5d47595401664ef06ee179d3392c9fbfe4ca91684625c96571020b9eb361b7af83cbc61eef898a4b78434d3f10d97c48cb440121da022bdb9dc2986b849d8f6771d5aa690e2457ab03585a6228244387897dbfaefd39c5641981e3769c0bf79f7a63476e40fde57b3e2182a51e161fe04d1dab6a9a27cfd71a46009af4e6db8decd11fcc8d343a878ab93a68928d8461e32d693678375bc4b50bb73935517468d2303a2b065651a4e4f863c81eb70183a28cbb362c7561520e8883ff2057cf7e69c1023ea797368df3d0c019bc7356239aaa951a458f733cd2953c4713c862f944c863b1423f301f1d366d5779");
        NSData *signature = hex(@"358005d962d66620b8ce5a526537fea2cf8aa5682dfe88c58ab4bfd936e922ff55e84b2e64e57ba716eb45cb997efd3088da6a7a4fa8e1162a0b4def959e6f7a84bc03489aedb8bb77d4ce8d60c1e6708969152e7404d23ceeb418d99f6d9ddd952f1ac6a9cc070879abb31736cc495d4d4ada9488078163e6c49149f6270093c7386115546bbd0caafc2085d0188d427debb16e94760a6a5d8452f0652f58d0560ea601ef5c02b244bdebab48d298e8c2ecbf8ba3b6904853aa6a0a3b3c41439ab92aaa2f1af889d72cccb9f19f96cc957bbf0f9e9541674ae8f5a0c336e0962a823e91abbd344e75cbaa4aebd64bc08a8ea1c6568e10dffe8f7abb0bdc62f1a7ff71777e2afecaf89277c126e660a76bf3aa58ddaef967a54f5b485e24415205347c95b4b01256915031eba3517ca2a400a3fec32f821fafc26865543762dffb1ebc693489017ad3fb505cd025ebe8c2703e0e7a6722e650a0ecbc0bd34946e9ff8da691ce39bea21dd26b179084ed28494c808c1abaa216903ddbdfd2ec4c");
        NSURL *envelopeRoot = privateRoot();
        check(envelopeRoot != nil, "private envelope fixture");
        check(!EveronWriteUpdateEnvelope(envelopeRoot, manifest, [signature subdataWithRange:NSMakeRange(0,383)], payload), "reject short signature before staging");
        check(EveronWriteUpdateEnvelope(envelopeRoot, manifest, signature, payload), "exclusive bounded envelope write");
        NSDictionary *envelope = EveronReadUpdateEnvelope(envelopeRoot);
        check([envelope[@"manifestBytes"] isEqual:manifest] &&
              [envelope[@"signatureBytes"] isEqual:signature] &&
              [envelope[@"archiveBytes"] isEqual:payload], "read exact staged envelope");
        check(!EveronWriteUpdateEnvelope(envelopeRoot, manifest, signature, payload), "refuse envelope overwrite");
        NSURL *archivePath = [envelopeRoot URLByAppendingPathComponent:@"candidate.zip"];
        check([NSFileManager.defaultManager removeItemAtURL:archivePath error:NULL], "remove fixture archive");
        check([NSFileManager.defaultManager createSymbolicLinkAtURL:archivePath withDestinationURL:[envelopeRoot URLByAppendingPathComponent:@"manifest.txt"] error:NULL], "create symlink fixture");
        check(!EveronReadUpdateEnvelope(envelopeRoot), "refuse linked envelope file");
        check([NSFileManager.defaultManager removeItemAtURL:envelopeRoot error:NULL], "remove envelope fixture");
        NSDictionary *result = EveronAuthenticateUpdateManifest(manifest, signature, modulus, @"3.3.0");
        check([result[@"version"] isEqualToString:@"3.3.1"], "shared signed fixture");
        check(!EveronAuthenticatePinnedManifest(manifest, signature, @"3.3.0"), "test key is not a production trust anchor");
        check([result[@"assets"][@"windows-arm64"][@"size"] unsignedIntegerValue] == 851456, "architecture asset");
        check(!EveronAuthenticateUpdateManifest(manifest, signature, modulus, @"3.3.1"), "same version");
        check(!EveronAuthenticateUpdateManifest(manifest, signature, modulus, @"3.4.0"), "downgrade");
        NSMutableData *changed = [manifest mutableCopy];
        ((unsigned char *)changed.mutableBytes)[0] ^= 1;
        check(!EveronVerifyUpdateSignature(changed, signature, modulus), "modified manifest");
        changed = [signature mutableCopy];
        ((unsigned char *)changed.mutableBytes)[0] ^= 1;
        check(!EveronVerifyUpdateSignature(manifest, changed, modulus), "modified signature");
        changed = [modulus mutableCopy];
        ((unsigned char *)changed.mutableBytes)[1] ^= 1;
        check(!EveronVerifyUpdateSignature(manifest, signature, changed), "wrong public key");
        check(!EveronVerifyUpdateSignature(manifest, [signature subdataWithRange:NSMakeRange(0,383)], modulus), "short signature");
        check(!EveronParseUpdateManifest([manifest subdataWithRange:NSMakeRange(0,manifest.length-1)]), "missing newline");
        NSString *text = [[NSString alloc] initWithData:manifest encoding:NSASCIIStringEncoding];
        for (NSString *bad in @[@"v3.3.1", @"3.03.1", @"3.3.1-beta", @"3.3", @"3.3.1.0", @"65536.0.0", @"1.0.-1", @"1.0.+1", @"1.0.1 "]) {
            NSData *invalid = [[text stringByReplacingOccurrencesOfString:@"version=3.3.1" withString:[@"version=" stringByAppendingString:bad]] dataUsingEncoding:NSASCIIStringEncoding];
            check(!EveronParseUpdateManifest(invalid), "invalid version");
        }
    }
    return 0;
}
