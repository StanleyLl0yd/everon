#import "UpdateStage.h"
#import "UpdateCheck.h"
#import "UpdateManifest.h"
#import <Security/Security.h>
#include <archive.h>
#include <archive_entry.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/machine.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

static const char * const directories[] = {
    "Everon.app", "Everon.app/Contents", "Everon.app/Contents/MacOS",
    "Everon.app/Contents/Resources", "Everon.app/Contents/_CodeSignature",
    "Everon.app/Contents/Resources/en.lproj", "Everon.app/Contents/Resources/ru.lproj",
    "Everon.app/Contents/Resources/de.lproj", "Everon.app/Contents/Resources/fr.lproj",
    "Everon.app/Contents/Resources/it.lproj", "Everon.app/Contents/Resources/es.lproj"
};
static const char * const files[] = {
    "Everon.app/Contents/Info.plist", "Everon.app/Contents/MacOS/Everon",
    "Everon.app/Contents/_CodeSignature/CodeResources",
    "Everon.app/Contents/Resources/Everon.icns",
    "Everon.app/Contents/Resources/Everon-menu.png",
    "Everon.app/Contents/Resources/Everon-menu-off.png",
    "Everon.app/Contents/Resources/LICENSE.txt",
    "Everon.app/Contents/Resources/en.lproj/Localizable.strings",
    "Everon.app/Contents/Resources/ru.lproj/Localizable.strings",
    "Everon.app/Contents/Resources/de.lproj/Localizable.strings",
    "Everon.app/Contents/Resources/fr.lproj/Localizable.strings",
    "Everon.app/Contents/Resources/it.lproj/Localizable.strings",
    "Everon.app/Contents/Resources/es.lproj/Localizable.strings",
    "Everon.app/Contents/PkgInfo" // optional CMake packaging metadata
};
enum { directoryCount = sizeof(directories)/sizeof(directories[0]),
       fileCount = sizeof(files)/sizeof(files[0]),
       requiredFiles = fileCount - 1 };

static int indexOfPath(const char *path, const char * const *allowed, size_t count, BOOL directory) {
    if (!path) return -1;
    size_t length = strnlen(path, 256);
    if (!length || length == 256) return -1;
    if (directory && path[length-1] == '/') length--;
    for (size_t i = 0; i < count; i++)
        if (strlen(allowed[i]) == length && !memcmp(allowed[i], path, length)) return (int)i;
    return -1;
}
static BOOL writeAll(int fd, const unsigned char *data, size_t length) {
    while (length) {
        ssize_t written = write(fd, data, length);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) return NO;
        data += written;
        length -= (size_t)written;
    }
    return YES;
}
static BOOL extractFile(struct archive *reader, int root, int index, uint64_t expected) {
    // All intermediate directories were created under the owned 0700 root.
    // Only canonical literal paths are passed to openat, never archive names.
    int fd = openat(root, files[index], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return NO;
    unsigned char buffer[32768];
    uint64_t received = 0;
    BOOL ok = YES;
    for (;;) {
        la_ssize_t n = archive_read_data(reader, buffer, sizeof(buffer));
        if (n == 0) break;
        if (n < 0 || (uint64_t)n > expected-received || !writeAll(fd, buffer, (size_t)n)) { ok = NO; break; }
        received += (uint64_t)n;
    }
    ok = ok && received == expected && fchmod(fd, index == 1 ? 0755 : 0644) == 0 && fsync(fd) == 0;
    if (close(fd) != 0) ok = NO;
    return ok;
}
static uint32_t be32(const unsigned char *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}
static uint64_t be64(const unsigned char *p) { return ((uint64_t)be32(p) << 32) | be32(p+4); }
static uint32_t le32(const unsigned char *p) {
    return ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | p[0];
}
static BOOL universalBinary(NSData *data) {
    const unsigned char *p = data.bytes;
    if (data.length < 8) return NO;
    uint32_t magic = be32(p);
    BOOL wide = magic == 0xcafebabf;
    if ((!wide && magic != 0xcafebabe) || be32(p+4) != 2) return NO;
    size_t record = wide ? 32 : 20;
    size_t header = 8 + record*2;
    if (data.length < header) return NO;
    BOOL x64 = NO, arm64 = NO;
    uint64_t starts[2], ends[2];
    for (size_t i = 0; i < 2; i++) {
        const unsigned char *entry = p+8+i*record;
        uint32_t cpu = be32(entry);
        uint64_t offset = wide ? be64(entry+8) : be32(entry+8);
        uint64_t length = wide ? be64(entry+16) : be32(entry+12);
        if (offset < header || offset > data.length || length < 32 || length > data.length-offset) return NO;
        const unsigned char *slice = p+(size_t)offset;
        if (le32(slice) != MH_MAGIC_64 || le32(slice+4) != cpu || le32(slice+12) != MH_EXECUTE) return NO;
        if (cpu == CPU_TYPE_X86_64 && !x64) x64 = YES;
        else if (cpu == CPU_TYPE_ARM64 && !arm64) arm64 = YES;
        else return NO;
        starts[i] = offset; ends[i] = offset+length;
    }
    return x64 && arm64 && (ends[0] <= starts[1] || ends[1] <= starts[0]);
}
static BOOL validateBundle(NSURL *root, NSString *version) {
    NSURL *bundle = [root URLByAppendingPathComponent:@"Everon.app" isDirectory:YES];
    NSURL *plist = [bundle URLByAppendingPathComponent:@"Contents/Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:plist];
    if (![info[@"CFBundleIdentifier"] isEqual:@"io.github.stanleyll0yd.everon"] ||
        ![info[@"CFBundleExecutable"] isEqual:@"Everon"] ||
        ![info[@"CFBundlePackageType"] isEqual:@"APPL"] ||
        ![info[@"CFBundleShortVersionString"] isEqual:version] ||
        ![info[@"CFBundleVersion"] isEqual:version]) return NO;
    NSData *binary = [NSData dataWithContentsOfURL:[bundle URLByAppendingPathComponent:@"Contents/MacOS/Everon"]
                                        options:NSDataReadingMappedIfSafe error:NULL];
    if (!universalBinary(binary)) return NO;
    SecStaticCodeRef code = NULL;
    SecRequirementRef requirement = NULL;
    BOOL ok = SecStaticCodeCreateWithPath((__bridge CFURLRef)bundle, kSecCSDefaultFlags, &code) == errSecSuccess;
    if (ok) ok = SecRequirementCreateWithString(CFSTR("identifier \"io.github.stanleyll0yd.everon\""), kSecCSDefaultFlags, &requirement) == errSecSuccess;
    if (ok) ok = SecStaticCodeCheckValidity(code, kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode, requirement) == errSecSuccess;
    if (requirement) CFRelease(requirement);
    if (code) CFRelease(code);
    return ok;
}
BOOL EveronExtractUpdateBundle(NSData *data, NSString *version, NSURL *privateRoot) {
    if (!privateRoot.isFileURL || !data.length || data.length > 32*1024*1024 ||
        !EveronVersionNewer(version, @"0.0.0")) return NO;
    int root = open(privateRoot.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (root < 0) return NO;
    struct stat status;
    BOOL ok = fstat(root, &status) == 0 && S_ISDIR(status.st_mode) && status.st_uid == geteuid() && !(status.st_mode & 077);
    if (ok) {
        for (size_t i = 0; i < directoryCount; i++)
            if (mkdirat(root, directories[i], 0700) != 0) { ok = NO; break; }
    }
    struct archive *reader = ok ? archive_read_new() : NULL;
    if (!reader) ok = NO;
    if (ok) ok = archive_read_support_filter_none(reader) == ARCHIVE_OK &&
                 archive_read_support_format_zip(reader) == ARCHIVE_OK &&
                 archive_read_open_memory(reader, data.bytes, data.length) == ARCHIVE_OK;
    BOOL seenFiles[fileCount] = {NO}, seenDirs[directoryCount] = {NO};
    uint64_t total = 0;
    unsigned int entries = 0;
    while (ok) {
        struct archive_entry *entry = NULL;
        int result = archive_read_next_header(reader, &entry);
        if (result == ARCHIVE_EOF) break;
        if (result != ARCHIVE_OK || !entry || ++entries > directoryCount+fileCount ||
            archive_entry_symlink(entry) || archive_entry_hardlink(entry) || archive_entry_is_encrypted(entry) != 0) { ok = NO; break; }
        const char *path = archive_entry_pathname(entry);
        mode_t kind = archive_entry_filetype(entry);
        if (kind == AE_IFDIR) {
            int index = indexOfPath(path, directories, directoryCount, YES);
            if (index < 0 || seenDirs[index] || archive_entry_size(entry) != 0 ||
                archive_read_data_skip(reader) != ARCHIVE_OK) { ok = NO; break; }
            seenDirs[index] = YES;
        } else if (kind == AE_IFREG) {
            int index = indexOfPath(path, files, fileCount, NO);
            int64_t size = archive_entry_size(entry);
            if (index < 0 || seenFiles[index] || !archive_entry_size_is_set(entry) ||
                size <= 0 || size > 32*1024*1024 || (uint64_t)size > 64*1024*1024-total) { ok = NO; break; }
            if (!extractFile(reader, root, index, (uint64_t)size)) { ok = NO; break; }
            total += (uint64_t)size;
            seenFiles[index] = YES;
        } else { ok = NO; break; }
    }
    if (reader && archive_read_free(reader) != ARCHIVE_OK) ok = NO;
    for (size_t i = 0; i < requiredFiles; i++) if (!seenFiles[i]) ok = NO;
    if (ok) {
        for (size_t i = directoryCount; i > 0; i--) {
            int dir = openat(root, directories[i-1], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
            if (dir < 0) { ok = NO; break; }
            BOOL changed = fchmod(dir, 0755) == 0 && fsync(dir) == 0;
            close(dir);
            if (!changed) { ok = NO; break; }
        }
    }
    if (ok) ok = fsync(root) == 0;
    close(root);
    return ok && validateBundle(privateRoot, version);
}

static BOOL preserveQuarantine(NSURL *original, NSURL *candidate) {
    const char *name = "com.apple.quarantine";
    ssize_t size = getxattr(original.fileSystemRepresentation, name, NULL, 0, 0, XATTR_NOFOLLOW);
    if (size < 0) return errno == ENOATTR;
    if (size > 4096) return NO;
    unsigned char buffer[4096];
    ssize_t readSize = getxattr(original.fileSystemRepresentation, name, buffer, (size_t)size, 0, XATTR_NOFOLLOW);
    return readSize == size && setxattr(candidate.fileSystemRepresentation, name, buffer, (size_t)size, 0, XATTR_NOFOLLOW) == 0;
}
NSURL *EveronStageUpdate(NSDictionary<NSString *, id> *offer, NSData *data, NSString *currentVersion) {
    id manifest = offer[@"manifestBytes"], signature = offer[@"signatureBytes"];
    if (![manifest isKindOfClass:NSData.class] || ![signature isKindOfClass:NSData.class]) return nil;
    NSDictionary *verified = EveronAuthenticatePinnedManifest(manifest, signature, currentVersion);
    if (!verified) return nil;
    NSDictionary *asset = verified[@"assets"][@"macos-universal"];
    if (!EveronMatchesUpdateAsset(data, [asset[@"size"] unsignedIntegerValue], asset[@"sha256"])) return nil;
    NSURL *original = NSBundle.mainBundle.bundleURL;
    if (!original.isFileURL || ![original.pathExtension isEqualToString:@"app"] ||
        ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"io.github.stanleyll0yd.everon"] ||
        ![[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:currentVersion] ||
        [original.path containsString:@"/AppTranslocation/"] || geteuid() == 0) return nil;
    const char *path = original.fileSystemRepresentation;
    char *canonical = realpath(path, NULL);
    BOOL same = canonical && !strcmp(path, canonical);
    free(canonical);
    struct stat originalStat;
    if (!same || lstat(path, &originalStat) != 0 || !S_ISDIR(originalStat.st_mode) || originalStat.st_uid != geteuid()) return nil;
    NSURL *parent = [original URLByDeletingLastPathComponent];
    NSString *pattern = [parent.path stringByAppendingPathComponent:@".everon-update-XXXXXX"];
    char *storage = strdup(pattern.fileSystemRepresentation);
    if (!storage) return nil;
    if (!mkdtemp(storage)) { free(storage); return nil; }
    NSURL *root = [NSURL fileURLWithFileSystemRepresentation:storage isDirectory:YES relativeToURL:nil];
    free(storage);
    struct stat stageStat;
    BOOL ok = lstat(root.fileSystemRepresentation, &stageStat) == 0 && stageStat.st_dev == originalStat.st_dev &&
        EveronExtractUpdateBundle(data, verified[@"version"], root) &&
        preserveQuarantine(original, [root URLByAppendingPathComponent:@"Everon.app" isDirectory:YES]);
    if (!ok) { [NSFileManager.defaultManager removeItemAtURL:root error:NULL]; return nil; }
    return root;
}
