#import <AppKit/AppKit.h>
#include <stdlib.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        pid_t pid = (pid_t)strtol(argv[1], NULL, 10);
        if (pid <= 1) return 2;
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (!app || ![app.bundleIdentifier isEqualToString:@"io.github.stanleyll0yd.everon"]) return 3;
        return [app terminate] ? 0 : 4;
    }
}
