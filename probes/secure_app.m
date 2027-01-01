// A focused password field. Prints only how many characters it holds.
#import <AppKit/AppKit.h>
@interface D : NSObject <NSApplicationDelegate, NSTextFieldDelegate> @property NSWindow *w; @property NSSecureTextField *f; @end
@implementation D
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  NSRect s = NSScreen.mainScreen.frame;
  self.w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, s.size.height - 500, 500, 300) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
  self.f = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(20, 20, 300, 24)]; self.f.delegate = self;
  [self.w.contentView addSubview:self.f]; [self.w makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES]; [self.w makeFirstResponder:self.f];
  printf("secure_app: key window %d, active %d\n", self.w.isKeyWindow, NSApp.isActive); fflush(stdout);
}
- (void)controlTextDidChange:(NSNotification *)n { printf("secure_app: field holds %lu characters\n", self.f.stringValue.length); fflush(stdout); }
@end
int main(void) { @autoreleasepool { NSApplication *a = NSApplication.sharedApplication; [a setActivationPolicy:NSApplicationActivationPolicyRegular]; D *d = [D new]; a.delegate = d; [a run]; } }
