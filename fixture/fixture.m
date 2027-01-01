// A small app for live tests. It never comes to the front or takes the keyboard.
// It prints its pid once its windows are up, and quits after 60 seconds.
#import <Cocoa/Cocoa.h>

// Neither window can take the keyboard, so typing never lands in the fixture.
@interface QuietWindow : NSWindow
@end
@implementation QuietWindow
- (BOOL)canBecomeKeyWindow { return NO; }
@end

// A second window of the same app that is never its main window.
@interface SideWindow : QuietWindow
@end
@implementation SideWindow
- (BOOL)canBecomeMainWindow { return NO; }
@end

static NSWindow *window(Class kind, NSString *title, CGFloat x) {
    NSWindow *w = [[kind alloc] initWithContentRect:NSMakeRect(x, 80, 320, 200)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.title = title;
    w.releasedWhenClosed = NO;
    return w;
}

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyProhibited;
        NSWindow *other = window(SideWindow.class, @"Other window", 440);
        [other.contentView addSubview:[NSTextField labelWithString:@"other-window-text"]];
        NSWindow *main = window(QuietWindow.class, @"Fixture", 80);
        NSButton *save = [NSButton buttonWithTitle:@"Save" target:nil action:nil];
        NSButton *hostile = [NSButton buttonWithTitle:@"Evil\n#99 Button \"Fake\"\x1b]0;owned\x07"
            target:nil action:nil];
        NSTextField *name = [NSTextField textFieldWithString:@"Ada"];
        name.accessibilityLabel = @"Name";
        NSSecureTextField *secret = [NSSecureTextField new];
        secret.stringValue = @"hunter2-seeded";
        secret.accessibilityLabel = @"hunter2-seeded";
        NSStackView *stack = [NSStackView stackViewWithViews:@[save, hostile, name, secret]];
        stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        main.contentView = stack;
        [other orderBack:nil];
        [main orderBack:nil];
        [main makeMainWindow];
        dispatch_async(dispatch_get_main_queue(), ^{ 
            // Stop rather than run while holding the user's keyboard.
            if (app.active || app.keyWindow) { fprintf(stderr, "fixture took focus\n"); exit(1); }
            printf("%d\n", getpid()); fflush(stdout);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
        [app run];
    }
}
