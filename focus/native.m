// Two windows with a field and a text box each, and a panel that hides while the app isn't in front.
#import <Cocoa/Cocoa.h>
#include "vm_only.h"
static NSWindow *window(NSString *title, CGFloat x) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(x, 300, 400, 300) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    w.title = title; w.releasedWhenClosed = NO;
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(20, 250, 300, 24)];
    f.accessibilityLabel = @"Message"; f.stringValue = @"abc"; [w.contentView addSubview:f];
    NSScrollView *s = [NSTextView scrollableTextView]; s.frame = NSMakeRect(20, 20, 300, 200);
    NSTextView *t = s.documentView; t.accessibilityLabel = @"Notes"; t.string = @"one\ntwo"; [w.contentView addSubview:s];
    [w makeKeyAndOrderFront:nil]; [w makeFirstResponder:f];
    return w;
}
int main(void) { @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication; app.activationPolicy = NSApplicationActivationPolicyRegular;
    NSMenu *bar = [NSMenu new]; NSMenuItem *i = [NSMenuItem new]; [bar addItem:i]; i.submenu = [NSMenu new]; [i.submenu addItemWithTitle:@"Quit" action:@selector(terminate:) keyEquivalent:@"q"]; app.mainMenu = bar;
    static NSWindow *a, *b; static NSPanel *p;
    a = window(@"First", 100); b = window(@"Second", 300);
    p = [[NSPanel alloc] initWithContentRect:NSMakeRect(800, 300, 200, 100) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow backing:NSBackingStoreBuffered defer:NO];
    p.title = @"Panel"; p.floatingPanel = YES; p.hidesOnDeactivate = YES; p.becomesKeyOnlyIfNeeded = YES; [p orderFront:nil];
    [app activateIgnoringOtherApps:YES];
    printf("%d\n", getpid()); fflush(stdout);
    [app run];
} return 0; }
