#import <Cocoa/Cocoa.h>
#import "AppDelegate.h"
#import "EditorExtras.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (N2CommandLineMain(argc, argv)) return 0;   // 只顯示說明，或已轉交給執行中的程式
        static AppDelegate *delegate;   // NSApp.delegate 是 weak，要自己保留
        NSApplication *app = NSApplication.sharedApplication;
        delegate = [AppDelegate new];
        app.delegate = delegate;
        return NSApplicationMain(argc, argv);
    }
}
