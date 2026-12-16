#import "UpdateInstall.h"
#import "UpdateStage.h"
#import "UpdateManifest.h"
#import "UpdateCheck.h"
#import "RuntimePolicy.h"
#import "Localization.h"
#import <AppKit/AppKit.h>
#import <Security/Security.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <poll.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static const int controlFD = 3, inheritedStageFD = 4;
static NSString *const bundleID = @"io.github.stanleyll0yd.everon";
static NSString *const stagePrefix = @".everon-update-";
static NSString *const readyArgument = @"--everon-update-ready-v1";

static BOOL stageNameValid(NSString *name) {
    if (![name hasPrefix:stagePrefix] || name.length != stagePrefix.length + 6) return NO;
    for (NSUInteger i = stagePrefix.length; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'))) return NO;
    }
    return YES;
}
static BOOL tokenValid(NSString *token) {
    if (token.length != 32) return NO;
    for (NSUInteger i = 0; i < token.length; i++) {
        unichar c = [token characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return NO;
    }
    return YES;
}
static NSString *randomToken(void) {
    unsigned char bytes[16];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) return nil;
    NSMutableString *token = [NSMutableString stringWithCapacity:32];
    for (size_t i = 0; i < sizeof(bytes); i++) [token appendFormat:@"%02x", (unsigned)bytes[i]];
    return token;
}
static BOOL sameDirectory(int fd, NSURL *url) {
    struct stat bound, path;
    return fd >= 0 && fstat(fd, &bound) == 0 && lstat(url.fileSystemRepresentation, &path) == 0 &&
        S_ISDIR(bound.st_mode) && S_ISDIR(path.st_mode) &&
        bound.st_dev == path.st_dev && bound.st_ino == path.st_ino;
}
static BOOL canonical(NSURL *url) {
    if (!url.isFileURL) return NO;
    char resolved[PATH_MAX];
    const char *path = url.fileSystemRepresentation;
    return path && realpath(path, resolved) && !strcmp(path, resolved);
}
static NSURL *originalBundle(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSURL *url = bundle.bundleURL;
    struct stat status;
    if (geteuid() == 0 || ![bundle.bundleIdentifier isEqualToString:bundleID] ||
        ![url.pathExtension isEqualToString:@"app"] || [url.path containsString:@"/AppTranslocation/"] ||
        !canonical(url) || lstat(url.fileSystemRepresentation, &status) != 0 ||
        !S_ISDIR(status.st_mode) || status.st_uid != geteuid()) return nil;
    return url;
}
static int openDirectory(NSURL *url) {
    return open(url.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}
static BOOL safeParent(int fd, NSURL *url) {
    struct stat status;
    return canonical(url) && sameDirectory(fd, url) && fstat(fd, &status) == 0 &&
        (status.st_uid == geteuid() || status.st_uid == 0) && !(status.st_mode & 022);
}
static NSURL *boundStage(int fd, NSURL *original) {
    struct stat stage, bundle;
    char path[PATH_MAX];
    if (fstat(fd, &stage) != 0 || !S_ISDIR(stage.st_mode) || stage.st_uid != geteuid() ||
        (stage.st_mode & 077) || lstat(original.fileSystemRepresentation, &bundle) != 0 ||
        stage.st_dev != bundle.st_dev || fcntl(fd, F_GETPATH, path) != 0) return nil;
    NSURL *url = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
    if (!stageNameValid(url.lastPathComponent) ||
        ![[url URLByDeletingLastPathComponent].path isEqualToString:[original URLByDeletingLastPathComponent].path] ||
        !canonical(url) || !sameDirectory(fd, url)) return nil;
    return url;
}
static BOOL processAt(pid_t pid, NSURL *executable) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    return pid > 1 && proc_pidpath(pid, path, sizeof(path)) > 0 &&
        !strcmp(path, executable.fileSystemRepresentation);
}
static BOOL controlByte(int fd, char byte, BOOL sending, int milliseconds) {
    struct pollfd event = {.fd = fd, .events = sending ? POLLOUT : POLLIN};
    if (poll(&event, 1, milliseconds) != 1 || !(event.revents & event.events)) return NO;
    char received = 0;
    if (sending) return send(fd, &byte, 1, 0) == 1;
    return recv(fd, &received, 1, 0) == 1 && received == byte;
}
static BOOL noBrokenPipe(int fd) {
    int yes = 1;
    return setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes)) == 0;
}
static int processMonitor(pid_t pid) {
    int fd = kqueue();
    if (fd < 0) return -1;
    struct kevent change;
    EV_SET(&change, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) != 0 || kevent(fd, &change, 1, NULL, 0, NULL) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}
static BOOL waitForExit(int fd, pid_t pid) {
    struct kevent event;
    struct timespec timeout = {.tv_sec = 30, .tv_nsec = 0};
    return kevent(fd, NULL, 0, &event, 1, &timeout) == 1 &&
        event.ident == (uintptr_t)pid && event.filter == EVFILT_PROC &&
        !(event.flags & EV_ERROR) && (event.fflags & NOTE_EXIT);
}
static NSDictionary *verifiedEnvelope(int stageFD, NSURL *stage, NSString *current) {
    if (!sameDirectory(stageFD, stage)) return nil;
    NSDictionary *stored = EveronReadUpdateEnvelope(stage);
    NSDictionary *manifest = stored ? EveronAuthenticatePinnedManifest(stored[@"manifestBytes"], stored[@"signatureBytes"], current) : nil;
    NSDictionary *asset = manifest[@"assets"][@"macos-universal"];
    if (!manifest || !EveronMatchesUpdateAsset(stored[@"archiveBytes"], [asset[@"size"] unsignedIntegerValue], asset[@"sha256"]) ||
        !sameDirectory(stageFD, stage)) return nil;
    return @{@"manifest": manifest, @"stored": stored};
}
static BOOL sendReadyMarker(int fd, NSString *marker) {
    NSData *data = [marker dataUsingEncoding:NSASCIIStringEncoding];
    if (!data || !data.length || data.length > 64) return NO;
    int file = openat(fd, "ready", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (file < 0) return NO;
    BOOL ok = write(file, data.bytes, data.length) == (ssize_t)data.length && fsync(file) == 0;
    if (close(file) != 0) ok = NO;
    return ok;
}
static BOOL readyMarkerMatches(int stageFD, pid_t pid, NSString *token) {
    int file = openat(stageFD, "ready", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (file < 0) return NO;
    struct stat status;
    char bytes[65];
    BOOL valid = fstat(file, &status) == 0 && S_ISREG(status.st_mode) && status.st_uid == geteuid() &&
        status.st_nlink == 1 && !(status.st_mode & 077) && status.st_size > 0 && status.st_size < (off_t)sizeof(bytes);
    ssize_t n = valid ? read(file, bytes, sizeof(bytes)) : -1;
    close(file);
    if (n <= 0 || n >= (ssize_t)sizeof(bytes)) return NO;
    NSData *expected = [[NSString stringWithFormat:@"%d:%@\n", (int)pid, token] dataUsingEncoding:NSASCIIStringEncoding];
    return n == (ssize_t)expected.length && !memcmp(bytes, expected.bytes, expected.length);
}
void EveronAcknowledgeUpdateReady(void) {
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    if (args.count != 4 || ![args[1] isEqualToString:readyArgument] ||
        !stageNameValid(args[2]) || !tokenValid(args[3])) return;
    NSURL *original = originalBundle();
    if (!original) return;
    NSURL *stage = [[original URLByDeletingLastPathComponent] URLByAppendingPathComponent:args[2] isDirectory:YES];
    int fd = openDirectory(stage);
    if (fd < 0) return;
    if (boundStage(fd, original))
        (void)sendReadyMarker(fd, [NSString stringWithFormat:@"%d:%@\n", (int)getpid(), args[3]]);
    close(fd);
}

BOOL EveronStartUpdateHelper(NSURL *stage) {
    NSURL *original = originalBundle(), *executable = NSBundle.mainBundle.executableURL;
    if (!original || !executable || !canonical(executable)) return NO;
    int fd = openDirectory(stage);
    if (fd < 0) return NO;
    NSURL *bound = boundStage(fd, original);
    if (!bound || ![bound.path isEqualToString:stage.path]) { close(fd); return NO; }
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) != 0) { close(fd); return NO; }
    int socketSource = fcntl(pair[1], F_DUPFD_CLOEXEC, 10);
    int stageSource = fcntl(fd, F_DUPFD_CLOEXEC, 10);
    close(fd);
    BOOL ok = socketSource >= 0 && stageSource >= 0 && noBrokenPipe(pair[0]) && noBrokenPipe(pair[1]);
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attributes;
    BOOL actionsReady = posix_spawn_file_actions_init(&actions) == 0;
    BOOL attributesReady = posix_spawnattr_init(&attributes) == 0;
    pid_t pid = 0;
    if (ok && actionsReady && attributesReady &&
        posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT) == 0 &&
        posix_spawn_file_actions_adddup2(&actions, socketSource, controlFD) == 0 &&
        posix_spawn_file_actions_adddup2(&actions, stageSource, inheritedStageFD) == 0) {
        char *const argv[] = {(char *)executable.fileSystemRepresentation, "--everon-update-helper-v1", NULL};
        ok = posix_spawn(&pid, executable.fileSystemRepresentation, &actions, &attributes, argv, environ) == 0;
    } else ok = NO;
    if (actionsReady) posix_spawn_file_actions_destroy(&actions);
    if (attributesReady) posix_spawnattr_destroy(&attributes);
    if (socketSource >= 0) close(socketSource);
    if (stageSource >= 0) close(stageSource);
    close(pair[1]);
    if (ok) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            int status;
            while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        });
        ok = controlByte(pair[0], 'R', NO, 15000) && controlByte(pair[0], 'C', YES, 1000);
    }
    close(pair[0]);
    return ok;
}

static void pumpLaunchEvents(void) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.1, true);
}
static BOOL writeRecoveryNote(int stageFD) {
    NSString *text = [NSString stringWithFormat:@"%@\n\nhttps://github.com/StanleyLl0yd/everon/releases\nhttps://github.com/StanleyLl0yd/everon/blob/main/docs/UPDATE.md\n",
        [Localization string:@"update_recovery_instructions"]];
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (!data.length) return NO;
    int fd = openat(stageFD, "Recovery.txt", O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return NO;
    BOOL ok = write(fd, data.bytes, data.length) == (ssize_t)data.length && fsync(fd) == 0;
    if (close(fd) != 0) ok = NO;
    return ok && fsync(stageFD) == 0;
}
static void revealRecovery(int stageFD, NSURL *stage) {
    if (sameDirectory(stageFD, stage))
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[stage URLByAppendingPathComponent:@"Recovery.txt"]]];
}
static NSRunningApplication *launchBundle(NSURL *bundle, NSArray<NSString *> *arguments, BOOL *completed) {
    NSWorkspaceOpenConfiguration *configuration = NSWorkspaceOpenConfiguration.configuration;
    configuration.activates = NO;
    configuration.createsNewApplicationInstance = YES;
    configuration.arguments = arguments;
    __block BOOL done = NO;
    __block NSRunningApplication *launched = nil;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:bundle configuration:configuration
                                    completionHandler:^(NSRunningApplication *app, NSError *error) {
        (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{ launched = app; done = YES; });
    }];
    NSTimeInterval deadline = EveronContinuousNow() + 30;
    while (!done && EveronContinuousNow() < deadline) pumpLaunchEvents();
    *completed = done;
    return launched;
}
static BOOL applicationMatches(NSRunningApplication *app, NSURL *original, NSURL *executable) {
    return app && !app.terminated && app.processIdentifier != getpid() &&
        [app.bundleIdentifier isEqualToString:bundleID] &&
        [app.bundleURL.path isEqualToString:original.path] && processAt(app.processIdentifier, executable);
}
static BOOL noRunningApplicationAt(NSURL *original) {
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleID])
        if (!app.terminated && app.processIdentifier != getpid() &&
            (!app.bundleURL || [app.bundleURL.path isEqualToString:original.path])) return NO;
    return YES;
}
static BOOL stopFailedLaunch(NSRunningApplication *app, NSURL *original, NSURL *executable) {
    if (!app || app.terminated) return noRunningApplicationAt(original);
    if (!applicationMatches(app, original, executable)) return NO;
    [app terminate];
    NSTimeInterval deadline = EveronContinuousNow() + 10;
    while (!app.terminated && EveronContinuousNow() < deadline) pumpLaunchEvents();
    return app.terminated && noRunningApplicationAt(original);
}
static int installAfterExit(int stageFD, NSURL *stage, int parentFD, int originalFD,
                            NSURL *original, NSURL *executable, NSString *current, NSDictionary *preflight) {
    NSURL *parent = [original URLByDeletingLastPathComponent];
    NSString *originalName = original.lastPathComponent;
    const char *name = originalName.fileSystemRepresentation;
    NSString *token = randomToken();
    NSDictionary *verified = verifiedEnvelope(stageFD, stage, current);
    NSURL *install = nil, *candidate = nil;
    int installFD = -1, candidateFD = -1;
    BOOL extracted = NO;
    EveronBundleSwapResult swapped = EveronBundleNotSwapped;
    int result = 1;
    if (!token || ![verified isEqual:preflight] || !safeParent(parentFD, parent) ||
        !sameDirectory(originalFD, original) || !boundStage(stageFD, original) ||
        mkdirat(stageFD, "install", 0700) != 0) goto restartOriginal;
    install = [stage URLByAppendingPathComponent:@"install" isDirectory:YES];
    installFD = openDirectory(install);
    if (installFD < 0) goto restartOriginal;
    candidate = [install URLByAppendingPathComponent:@"Everon.app" isDirectory:YES];
    extracted = sameDirectory(installFD, install) &&
        EveronExtractUpdateBundle(verified[@"stored"][@"archiveBytes"], verified[@"manifest"][@"version"], install) &&
        EveronPreserveUpdateQuarantine(original, candidate);
    candidateFD = extracted ? openDirectory(candidate) : -1;
    if (candidateFD < 0 || !sameDirectory(installFD, install) || !safeParent(parentFD, parent) ||
        !sameDirectory(originalFD, original) || !sameDirectory(candidateFD, candidate) || !writeRecoveryNote(stageFD)) {
        if (candidateFD >= 0) close(candidateFD);
        close(installFD);
        goto restartOriginal;
    }
    swapped = EveronSwapUpdateBundles(parentFD, name, installFD, originalFD, candidateFD);
    if (swapped == EveronBundleNotSwapped) {
        close(candidateFD); close(installFD);
        goto restartOriginal;
    }
    BOOL recovered = NO;
    if (swapped == EveronBundleSwapped && safeParent(parentFD, parent) && sameDirectory(candidateFD, original)) {
        BOOL completed = NO;
        NSRunningApplication *app = launchBundle(original, @[readyArgument, stage.lastPathComponent, token], &completed);
        NSTimeInterval deadline = EveronContinuousNow() + 20;
        BOOL ready = NO;
        while (completed && applicationMatches(app, original, executable) && EveronContinuousNow() < deadline) {
            if (readyMarkerMatches(stageFD, app.processIdentifier, token)) { ready = YES; break; }
            pumpLaunchEvents();
        }
        if (ready && safeParent(parentFD, parent) && sameDirectory(candidateFD, original) && sameDirectory(stageFD, stage)) {
            // The new process acknowledged normal initialization. Only now may
            // the private root containing the original be removed.
            if ([NSFileManager.defaultManager removeItemAtURL:stage error:NULL]) result = 0;
        } else if (completed && stopFailedLaunch(app, original, executable) &&
                   safeParent(parentFD, parent) && sameDirectory(candidateFD, original) &&
                   EveronSwapUpdateBundles(parentFD, name, installFD, candidateFD, originalFD) == EveronBundleSwapped) {
            BOOL restarted = NO;
            NSRunningApplication *restored = launchBundle(original, @[], &restarted);
            recovered = restarted && applicationMatches(restored, original, executable);
        }
    }
    close(candidateFD); close(installFD);
    if (result != 0) {
        NSLog(@"Everon update did not complete; recovery files retained.");
        if (!recovered) revealRecovery(stageFD, stage);
    }
    return result;

restartOriginal:
    if (safeParent(parentFD, parent) && sameDirectory(originalFD, original) && noRunningApplicationAt(original)) {
        BOOL restarted = NO;
        (void)launchBundle(original, @[], &restarted);
    }
    NSLog(@"Everon update preparation failed; original installation retained.");
    return 1;
}
int EveronRunUpdateHelper(void) {
    pid_t parentPID = getppid(), peerPID = 0;
    uid_t peerUID;
    gid_t peerGID;
    socklen_t length = sizeof(peerPID);
    NSURL *original = originalBundle(), *executable = NSBundle.mainBundle.executableURL;
    NSString *current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (!original || !executable || !canonical(executable) || ![current isKindOfClass:NSString.class] ||
        !noBrokenPipe(controlFD) || getpeereid(controlFD, &peerUID, &peerGID) != 0 || peerUID != geteuid() ||
        getsockopt(controlFD, SOL_LOCAL, LOCAL_PEERPID, &peerPID, &length) != 0 || length != sizeof(peerPID) ||
        peerPID != parentPID || !processAt(parentPID, executable) ||
        fcntl(controlFD, F_SETFD, FD_CLOEXEC) != 0 || fcntl(inheritedStageFD, F_SETFD, FD_CLOEXEC) != 0) return 1;
    NSURL *stage = boundStage(inheritedStageFD, original);
    if (!stage) return 1;
    NSURL *parent = [original URLByDeletingLastPathComponent];
    int parentFD = openDirectory(parent), originalFD = openDirectory(original);
    int monitor = processMonitor(parentPID);
    int result = 1;
    if (safeParent(parentFD, parent) && sameDirectory(originalFD, original) && monitor >= 0 &&
        getppid() == parentPID && processAt(parentPID, executable)) {
        NSDictionary *preflight = verifiedEnvelope(inheritedStageFD, stage, current);
        if (preflight && controlByte(controlFD, 'R', YES, 1000) && controlByte(controlFD, 'C', NO, 5000) &&
            waitForExit(monitor, parentPID)) {
            close(controlFD);
            result = installAfterExit(inheritedStageFD, stage, parentFD, originalFD, original, executable, current, preflight);
        }
    }
    if (monitor >= 0) close(monitor);
    if (originalFD >= 0) close(originalFD);
    if (parentFD >= 0) close(parentFD);
    close(inheritedStageFD);
    return result;
}
