// The same page in a WebKit view, in a window that can never take the keyboard.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
@interface Win : NSWindow @end
@implementation Win - (BOOL)canBecomeKeyWindow { return NO; } - (BOOL)canBecomeMainWindow { return NO; } @end
int main(int c, char **v) { @autoreleasepool { NSApplication *a = NSApplication.sharedApplication; [a setActivationPolicy:NSApplicationActivationPolicyAccessory];
  Win *w = [[Win alloc] initWithContentRect:NSMakeRect(50, 50, 900, 650) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]; WKWebView *k = [[WKWebView alloc] initWithFrame:w.contentView.bounds]; w.contentView = k;
  NSURL *u = [NSURL fileURLWithPath:@(v[1])]; [k loadFileURL:u allowingReadAccessToURL:u.URLByDeletingLastPathComponent]; [w orderBack:nil]; [a run]; } }
