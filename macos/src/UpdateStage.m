#import "UpdateStage.h"
#import "UpdateCheck.h"
#import "UpdateManifest.h"
#import <Security/Security.h>
#include <zlib.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/machine.h>
#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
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

static int fileIndex(const char *path) {
    if (!path) return -1;
    size_t length = strnlen(path, 256);
    if (!length || length == 256) return -1;
    for (size_t i = 0; i < fileCount; i++)
        if (strlen(files[i]) == length && !memcmp(files[i], path, length)) return (int)i;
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
static int openPrivateRoot(NSURL *root) {
    if (!root.isFileURL) return -1;
    int fd = open(root.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return -1;
    struct stat status;
    if (fstat(fd, &status) != 0 || !S_ISDIR(status.st_mode) ||
        status.st_uid != geteuid() || (status.st_mode & 077)) {
        close(fd);
        return -1;
    }
    return fd;
}
static BOOL writeEnvelopeFile(int root, const char *name, NSData *data) {
    int fd = openat(root, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return NO;
    BOOL ok = writeAll(fd, data.bytes, data.length) && fsync(fd) == 0;
    if (close(fd) != 0) ok = NO;
    return ok;
}
static NSData *readEnvelopeFile(int root, const char *name, NSUInteger limit) {
    // O_NONBLOCK prevents a substituted special file from blocking before fstat.
    int fd = openat(root, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return nil;
    struct stat status;
    if (fstat(fd, &status) != 0 || !S_ISREG(status.st_mode) || status.st_nlink != 1 ||
        status.st_uid != geteuid() || (status.st_mode & 077) ||
        status.st_size <= 0 || (uint64_t)status.st_size > limit) {
        close(fd);
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)status.st_size];
    unsigned char *bytes = data.mutableBytes;
    NSUInteger offset = 0;
    while (offset < data.length) {
        ssize_t n = read(fd, bytes + offset, data.length - offset);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { close(fd); return nil; }
        offset += (NSUInteger)n;
    }
    unsigned char extra;
    ssize_t tail;
    do { tail = read(fd, &extra, 1); } while (tail < 0 && errno == EINTR);
    close(fd);
    return tail == 0 ? [data copy] : nil;
}
BOOL EveronWriteUpdateEnvelope(NSURL *privateRoot, NSData *manifest, NSData *signature, NSData *archive) {
    if (!manifest.length || manifest.length > 1024 || signature.length != 384 ||
        !archive.length || archive.length > 32*1024*1024) return NO;
    int root = openPrivateRoot(privateRoot);
    if (root < 0) return NO;
    BOOL ok = writeEnvelopeFile(root, "manifest.txt", manifest) &&
        writeEnvelopeFile(root, "manifest.sig", signature) &&
        writeEnvelopeFile(root, "candidate.zip", archive) && fsync(root) == 0;
    close(root);
    return ok;
}
NSDictionary<NSString *, NSData *> *EveronReadUpdateEnvelope(NSURL *privateRoot) {
    int root = openPrivateRoot(privateRoot);
    if (root < 0) return nil;
    NSData *manifest = readEnvelopeFile(root, "manifest.txt", 1024);
    NSData *signature = readEnvelopeFile(root, "manifest.sig", 384);
    NSData *archive = readEnvelopeFile(root, "candidate.zip", 32*1024*1024);
    close(root);
    if (!manifest || signature.length != 384 || !archive) return nil;
    return @{@"manifestBytes": manifest, @"signatureBytes": signature, @"archiveBytes": archive};
}
// Everon packages a deliberately restricted ZIP32 profile: regular ASCII
// named files, no extra fields, descriptors, encryption, comments or links.
// All offsets and sizes are checked before the payload reaches native zlib.
static uint16_t le16(const unsigned char *p) { return (uint16_t)(p[0] | ((uint16_t)p[1] << 8)); }
static uint32_t le32(const unsigned char *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1]<<8) | ((uint32_t)p[2]<<16) | ((uint32_t)p[3]<<24);
}
static BOOL extractFile(int root, int index, const unsigned char *compressed, uint32_t compressedSize,
                        uint32_t expected, uint16_t method, uint32_t expectedCRC) {
    int fd = openat(root, files[index], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return NO;
    uLong crc = crc32(0L,Z_NULL,0);
    uint64_t received = 0;
    BOOL ok = YES;
    if (method == 0) {
        ok = compressedSize == expected && writeAll(fd,compressed,compressedSize);
        if (ok) { crc = crc32(crc,compressed,compressedSize); received = compressedSize; }
    } else {
        z_stream stream = {0};
        stream.next_in = (Bytef *)compressed;
        stream.avail_in = compressedSize;
        if (inflateInit2(&stream,-MAX_WBITS) != Z_OK) ok = NO;
        else {
            unsigned char buffer[32768];
            for (;;) {
                uInt before = stream.avail_in;
                stream.next_out = buffer;
                stream.avail_out = sizeof(buffer);
                int result = inflate(&stream,Z_NO_FLUSH);
                size_t produced = sizeof(buffer)-stream.avail_out;
                if ((result != Z_OK && result != Z_STREAM_END) || produced > expected-received ||
                    !writeAll(fd,buffer,produced)) { ok = NO; break; }
                crc = crc32(crc,buffer,(uInt)produced);
                received += produced;
                if (result == Z_STREAM_END) { ok = stream.avail_in == 0; break; }
                if (!produced && before == stream.avail_in) { ok = NO; break; }
            }
            if (inflateEnd(&stream) != Z_OK) ok = NO;
        }
    }
    ok = ok && received == expected && (uint32_t)crc == expectedCRC &&
        fchmod(fd,index == 1 ? 0755 : 0644) == 0 && fsync(fd) == 0;
    if (close(fd) != 0) ok = NO;
    return ok;
}
static BOOL extractZip(NSData *data,int root) {
    const unsigned char *p = data.bytes;
    size_t length = data.length;
    if (length < 22) return NO;
    const unsigned char *end = p+length-22;
    if (le32(end) != 0x06054b50 || le16(end+4) || le16(end+6) || le16(end+20)) return NO;
    uint16_t count = le16(end+10);
    if (count < requiredFiles || count > fileCount || le16(end+8) != count) return NO;
    size_t central = le32(end+16), centralSize = le32(end+12), endOffset = length-22;
    if (central > endOffset || centralSize != endOffset-central) return NO;
    size_t local = 0, cursor = central;
    uint64_t expanded = 0;
    BOOL seen[fileCount] = {NO};
    for (uint16_t i = 0; i < count; i++) {
        if (cursor > endOffset || endOffset-cursor < 46) return NO;
        const unsigned char *entry = p+cursor;
        if (le32(entry) != 0x02014b50 || entry[5] != 3 || le16(entry+6) > 20 ||
            le16(entry+30) || le16(entry+32) || le16(entry+34) || le32(entry+42) != local) return NO;
        uint16_t flags = le16(entry+8), method = le16(entry+10), nameSize = le16(entry+28);
        uint32_t crc = le32(entry+16), packed = le32(entry+20), size = le32(entry+24), attributes = le32(entry+38);
        mode_t mode = (mode_t)(attributes>>16);
        if ((flags & ~0x800u) || (method != 0 && method != 8) || !S_ISREG(mode) || (mode & 07000) ||
            (attributes & 0x10) || !nameSize || nameSize >= 256 || nameSize > endOffset-cursor-46 ||
            !size || size > 32*1024*1024 || !packed || size > 64*1024*1024-expanded) return NO;
        char name[256];
        memcpy(name,entry+46,nameSize);
        name[nameSize] = 0;
        if (memchr(name,0,nameSize)) return NO;
        int index = fileIndex(name);
        if (index < 0 || seen[index]) return NO;
        if (local > central || central-local < 30) return NO;
        const unsigned char *head = p+local;
        if (le32(head) != 0x04034b50 || le16(head+4) != le16(entry+6) ||
            le16(head+6) != flags || le16(head+8) != method ||
            le32(head+14) != crc || le32(head+18) != packed || le32(head+22) != size ||
            le16(head+26) != nameSize || le16(head+28) ||
            nameSize > central-local-30 || memcmp(head+30,name,nameSize)) return NO;
        size_t payload = local+30+nameSize;
        if (packed > central-payload) return NO;
        if (!extractFile(root,index,p+payload,packed,size,method,crc)) return NO;
        seen[index] = YES;
        expanded += size;
        local = payload+packed;
        cursor += 46+nameSize;
    }
    if (cursor != endOffset || local != central) return NO;
    for (size_t i = 0; i < requiredFiles; i++) if (!seen[i]) return NO;
    return YES;
}
static uint32_t be32(const unsigned char *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3];
}
static uint64_t be64(const unsigned char *p) { return ((uint64_t)be32(p) << 32) | be32(p+4); }
static BOOL minimumOSAllowed(uint32_t packed) {
    NSOperatingSystemVersion minimum = {packed >> 16, (packed >> 8) & 255, packed & 255};
    return minimum.majorVersion > 0 && [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:minimum];
}
static BOOL declaredMinimumAllowed(id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count < 1 || parts.count > 3) return NO;
    uint32_t fields[3] = {0};
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *part = parts[i];
        if (!part.length || part.length > 5) return NO;
        uint32_t limit = i == 0 ? 65535 : 255;
        for (NSUInteger j = 0; j < part.length; j++) {
            unichar ch = [part characterAtIndex:j];
            if (ch < '0' || ch > '9') return NO;
            fields[i] = fields[i] * 10 + (uint32_t)(ch - '0');
        }
        if (fields[i] > limit) return NO;
    }
    return minimumOSAllowed((fields[0] << 16) | (fields[1] << 8) | fields[2]);
}
static BOOL sliceMinimumAllowed(const unsigned char *slice, uint64_t length) {
    uint32_t count = le32(slice+16), size = le32(slice+20);
    if (size > length-32 || count > size/8) return NO;
    uint32_t cursor = 0, minimum = 0;
    BOOL found = NO;
    for (uint32_t i = 0; i < count; i++) {
        if (cursor > size || size-cursor < 8) return NO;
        const unsigned char *command = slice+32+cursor;
        uint32_t kind = le32(command), bytes = le32(command+4);
        if (bytes < 8 || bytes % 8 || bytes > size-cursor) return NO;
        if (kind == LC_BUILD_VERSION || kind == LC_VERSION_MIN_MACOSX) {
            if (found) return NO;
            if (kind == LC_BUILD_VERSION) {
                if (bytes < 24 || le32(command+8) != PLATFORM_MACOS) return NO;
                minimum = le32(command+12);
            } else {
                if (bytes < 16) return NO;
                minimum = le32(command+8);
            }
            found = YES;
        }
        cursor += bytes;
    }
    return cursor == size && found && minimumOSAllowed(minimum);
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
        if (le32(slice) != MH_MAGIC_64 || le32(slice+4) != cpu || le32(slice+12) != MH_EXECUTE ||
            !sliceMinimumAllowed(slice, length)) return NO;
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
        ![info[@"CFBundleVersion"] isEqual:version] || !declaredMinimumAllowed(info[@"LSMinimumSystemVersion"])) return NO;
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
    int root = openPrivateRoot(privateRoot);
    if (root < 0) return NO;
    BOOL ok = YES;
    {
        for (size_t i = 0; i < directoryCount; i++)
            if (mkdirat(root, directories[i], 0700) != 0) { ok = NO; break; }
    }
    if (ok) ok = extractZip(data,root);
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

BOOL EveronPreserveUpdateQuarantine(NSURL *original, NSURL *candidate) {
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
        EveronWriteUpdateEnvelope(root, manifest, signature, data);
    // Extract the reauthenticated on-disk bytes, not a separately supplied bundle.
    NSDictionary *stored = ok ? EveronReadUpdateEnvelope(root) : nil;
    NSDictionary *storedManifest = stored ? EveronAuthenticatePinnedManifest(stored[@"manifestBytes"], stored[@"signatureBytes"], currentVersion) : nil;
    NSDictionary *storedAsset = storedManifest[@"assets"][@"macos-universal"];
    NSData *storedArchive = stored[@"archiveBytes"];
    ok = storedManifest && [storedManifest isEqual:verified] &&
        EveronMatchesUpdateAsset(storedArchive, [storedAsset[@"size"] unsignedIntegerValue], storedAsset[@"sha256"]) &&
        EveronExtractUpdateBundle(storedArchive, storedManifest[@"version"], root) &&
        EveronPreserveUpdateQuarantine(original, [root URLByAppendingPathComponent:@"Everon.app" isDirectory:YES]);
    if (!ok) { [NSFileManager.defaultManager removeItemAtURL:root error:NULL]; return nil; }
    return root;
}

static BOOL sameDirectory(const struct stat *a, const struct stat *b) {
    return S_ISDIR(a->st_mode) && S_ISDIR(b->st_mode) &&
        a->st_dev == b->st_dev && a->st_ino == b->st_ino;
}
static BOOL directoryAtMatches(int fd, const char *name, const struct stat *expected) {
    struct stat actual;
    return fstatat(fd, name, &actual, AT_SYMLINK_NOFOLLOW) == 0 &&
        sameDirectory(&actual, expected) && actual.st_uid == geteuid();
}
EveronBundleSwapResult EveronSwapUpdateBundles(int parentFD, const char *originalName,
                                             int stageFD, int originalFD, int candidateFD) {
    if (!originalName) return EveronBundleNotSwapped;
    size_t length = strnlen(originalName, 256);
    if (length <= 4 || length == 256 || strchr(originalName, '/') ||
        strcmp(originalName + length - 4, ".app")) return EveronBundleNotSwapped;
    struct stat parent, stage, original, candidate;
    if (fstat(parentFD, &parent) != 0 || fstat(stageFD, &stage) != 0 ||
        fstat(originalFD, &original) != 0 || fstat(candidateFD, &candidate) != 0 ||
        !S_ISDIR(parent.st_mode) || !S_ISDIR(stage.st_mode) ||
        stage.st_uid != geteuid() || (stage.st_mode & 077) ||
        parent.st_dev != stage.st_dev || original.st_dev != parent.st_dev ||
        candidate.st_dev != parent.st_dev ||
        sameDirectory(&parent, &stage) || sameDirectory(&original, &candidate) ||
        !directoryAtMatches(parentFD, originalName, &original) ||
        !directoryAtMatches(stageFD, "Everon.app", &candidate)) return EveronBundleNotSwapped;
    // RENAME_SWAP atomically exchanges existing names on the same filesystem.
    // The old bundle remains at the fixed private stage name, never deleted here.
    if (renameatx_np(parentFD, originalName, stageFD, "Everon.app", RENAME_SWAP) != 0)
        return EveronBundleNotSwapped;
    if (!directoryAtMatches(parentFD, originalName, &candidate) ||
        !directoryAtMatches(stageFD, "Everon.app", &original) ||
        fsync(parentFD) != 0 || fsync(stageFD) != 0) return EveronBundleRecoveryRequired;
    return EveronBundleSwapped;
}
