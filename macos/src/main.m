#import <AppKit/AppKit.h>

#import "AppDelegate.h"
#import "UpdateInstall.h"
#include <string.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--everon-update-helper-v1"))
            return argc == 2 ? EveronRunUpdateHelper() : 1;
        NSApplication *application = NSApplication.sharedApplication;
        AppDelegate *delegate = [AppDelegate new];
        application.delegate = delegate;
        [application run];
    }
    return 0;
}
