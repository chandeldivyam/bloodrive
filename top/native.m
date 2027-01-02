// A window that can take the keyboard. Only on a virtual Mac.
#import <Cocoa/Cocoa.h>
#include <pthread.h>
#include <unistd.h>
#include "vm_only.h"
static void did(NSString *what) { printf("%.6f %s\n", clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9, what.UTF8String); fflush(stdout); }
@interface Custom : NSView @end
@implementation Custom
- (void)drawRect:(NSRect)r { [NSColor.systemOrangeColor setFill]; NSRectFill(r); }
- (void)mouseDown:(NSEvent *)e { did([NSString stringWithFormat:@"mousedown custom clicks=%ld key=%d active=%d", e.clickCount, self.window.isKeyWindow, NSApp.active]); }
- (void)mouseUp:(NSEvent *)e { did(@"mouseup custom"); }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return NO; }
- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityGroupRole; }
- (NSString *)accessibilityLabel { return @"Custom thing"; }
@end
@interface Hands : NSObject <NSTextFieldDelegate, NSTextViewDelegate> @end
@implementation Hands
- (void)controlTextDidChange:(NSNotification *)n { NSTextField *f = n.object; did([NSString stringWithFormat:@"input %@ %@", f.accessibilityLabel, f.stringValue]); }
- (void)textDidChange:(NSNotification *)n { NSTextView *t = n.object; did([NSString stringWithFormat:@"input Note %@", t.string]); }
- (void)save:(id)x { did(@"press Save"); }
@end
static Hands *hands;
int main(void) {
    vm_only();
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        hands = [Hands new];
        NSMenu *bar = [NSMenu new]; NSMenuItem *file = [NSMenuItem new]; [bar addItem:file];
        file.submenu = [[NSMenu alloc] initWithTitle:@"File"]; [[file.submenu addItemWithTitle:@"Save" action:@selector(save:) keyEquivalent:@"s"] setTarget:hands];
        app.mainMenu = bar;
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 80, 640, 400) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        w.title = @"Typing";
        NSTextField *name = [NSTextField textFieldWithString:@"Ada old"]; name.accessibilityLabel = @"Name"; name.delegate = hands; name.frame = NSMakeRect(20, 350, 300, 24);
        NSScrollView *s = [NSTextView scrollableTextView]; s.frame = NSMakeRect(20, 220, 300, 100);
        NSTextView *note = s.documentView; note.accessibilityLabel = @"Note"; note.string = @"Ada old"; note.delegate = hands;
        NSSecureTextField *password = [NSSecureTextField new]; password.accessibilityLabel = @"Password"; password.stringValue = @"old one"; password.delegate = hands; password.frame = NSMakeRect(20, 180, 300, 24);
        Custom *custom = [[Custom alloc] initWithFrame:NSMakeRect(20, 100, 120, 40)];
        for (NSView *v in @[name, s, password, custom]) [w.contentView addSubview:v];
        [w makeKeyAndOrderFront:nil];
        [app activateIgnoringOtherApps:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ printf("%d\n", getpid()); fflush(stdout); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
        [app run];
    }
}
