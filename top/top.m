// Which window would get a click at a point? Only on a virtual Mac.
//   top over KIND    a window of ours over everything: through (lets clicks through), dim (the same, for the whole screen), solid, clear (transparent)
//   top test PID     asks in several ways, with each of them there, and clicks
#import <Cocoa/Cocoa.h>
#include <unistd.h>
#include "vm_only.h"
static double ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
@interface Over : NSView @end
@implementation Over
- (void)mouseDown:(NSEvent *)e { fprintf(stderr, "  the window on top got the click\n"); }
@end
static int over(NSString *kind) {
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    NSRect all = NSScreen.screens[0].frame, some = NSMakeRect(60, 60, 400, 400);
    NSPanel *w = [[NSPanel alloc] initWithContentRect:[kind isEqual:@"dim"] ? all : some styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    w.level = NSFloatingWindowLevel; w.opaque = NO; w.hidesOnDeactivate = NO;
    w.backgroundColor = [kind isEqual:@"clear"] ? NSColor.clearColor : [NSColor.blackColor colorWithAlphaComponent:0.3];
    if ([kind isEqual:@"dim"] || [kind isEqual:@"through"]) w.ignoresMouseEvents = YES;
    w.contentView = [Over new];
    [w orderFrontRegardless];
    printf("%ld\n", (long)w.windowNumber); fflush(stdout);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
    [app run];
    return 0;
}
static NSDictionary *about(NSInteger number) { NSArray *a = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)number)); return a.firstObject; }
static NSString *told(NSInteger n) { if (n <= 0) return [NSString stringWithFormat:@"%ld", (long)n]; NSDictionary *w = about(n); return [NSString stringWithFormat:@"%@ (%@, layer %@)", w[@"kCGWindowOwnerName"], @(n), w[@"kCGWindowLayer"]]; }
static NSInteger first_at(CGPoint p) {
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) { CGRect r; CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &r); if (CGRectContainsPoint(r, p)) return [w[@"kCGWindowNumber"] integerValue]; }
    return 0;
}
static void ask(const char *where, CGPoint p) {
    double height = CGDisplayBounds(CGMainDisplayID()).size.height, start = ms();
    NSInteger n = [NSWindow windowNumberAtPoint:NSMakePoint(p.x, height - p.y) belowWindowWithWindowNumber:0];
    double took = ms() - start;
    static AXUIElementRef all; if (!all) all = AXUIElementCreateSystemWide();
    AXUIElementRef e = NULL; pid_t owner = 0; start = ms();
    AXError err = AXUIElementCopyElementAtPosition(all, p.x, p.y, &e); double t2 = ms() - start;
    if (e) { AXUIElementGetPid(e, &owner); CFRelease(e); }
    printf("  %-22s AppKit: %-44s in %.2f ms. first in the list: %-44s accessibility: %d of %d in %.1f ms\n", where, told(n).UTF8String, took, told(first_at(p)).UTF8String, err, owner, t2);
}
static void click(CGPoint p) {
    CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStatePrivate);
    for (NSNumber *t in @[@(kCGEventMouseMoved), @(kCGEventLeftMouseDown), @(kCGEventLeftMouseUp)]) { CGEventRef e = CGEventCreateMouseEvent(s, t.intValue, p, kCGMouseButtonLeft); if (t.intValue != kCGEventMouseMoved) CGEventSetIntegerValueField(e, kCGMouseEventClickState, 1); CGEventPost(kCGSessionEventTap, e); CFRelease(e); usleep(20000); }
    printf("  clicked at %.6f\n", ms() / 1000); usleep(300000);
}
static int test(const char *self, pid_t pid) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    double height = CGDisplayBounds(CGMainDisplayID()).size.height;
    CGPoint mine = CGPointMake(80 + 20 + 60, height - (80 + 100 + 20));  // the middle of the custom view in native.m
    puts("before NSApplicationLoad"); ask("the custom view", mine);
    double start = ms(); BOOL ok = NSApplicationLoad(); printf("NSApplicationLoad says %d after %.1f ms\n", ok, ms() - start);
    for (NSString *kind in @[@"nothing", @"through", @"dim", @"solid", @"clear"]) {
        printf("== with %s on top\n", kind.UTF8String);
        pid_t other = 0;
        if (![kind isEqual:@"nothing"]) { other = fork(); if (!other) { execl(self, self, "over", kind.UTF8String, NULL); _exit(1); } usleep(1500000); }
        ask("the custom view", mine); ask("the desktop", CGPointMake(900, 300)); ask("the Dock", CGPointMake(512, height - 30)); ask("the menu bar", CGPointMake(60, 12)); ask("its icons", CGPointMake(900, 12)); ask("the title bar", CGPointMake(300, height - 80 - 400 - 12)); ask("beside the Dock", CGPointMake(6, height - 30));
        click(mine);
        ask("after the click", mine);
        if (other) { kill(other, SIGTERM); usleep(500000); }
    }
    // From another thread, as our calls are made.
    __block NSInteger n = 0; dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ n = [NSWindow windowNumberAtPoint:NSMakePoint(mine.x, height - mine.y) belowWindowWithWindowNumber:0]; dispatch_semaphore_signal(done); });
    printf("from another thread: %s\n", dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) ? "no answer" : told(n).UTF8String);
    system("osascript -e 'display notification \"Hello\" with title \"A banner\"'"); sleep(2);
    puts("== with a banner"); ask("the custom view", mine); ask("the banner", CGPointMake(900, 70)); ask("below the banner", CGPointMake(900, 300));
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) if ([w[@"kCGWindowLayer"] intValue] >= 0) printf("  %s %s\n", told([w[@"kCGWindowNumber"] integerValue]).UTF8String, [[w[@"kCGWindowBounds"] description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "].UTF8String);
    return 0;
}
int main(int argc, char **argv) { @autoreleasepool { return argc < 3 ? 2 : !strcmp(argv[1], "over") ? over(@(argv[2])) : test(argv[0], atoi(argv[2])); } }
