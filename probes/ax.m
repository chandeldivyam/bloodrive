// What a press does when it opens a dialog, and whether a held element can start meaning something else.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <stdatomic.h>
#include <time.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static id attr(AXUIElementRef e, CFStringRef k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static id find(AXUIElementRef e, NSString *role, NSString *text, int depth) {
  if (depth > 12) return nil;
  if ([attr(e, kAXRoleAttribute) isEqual:role] && ([attr(e, kAXTitleAttribute) isEqual:text] || [attr(e, kAXValueAttribute) isEqual:text])) return (__bridge id)e;
  for (id k in attr(e, kAXChildrenAttribute)) { id r = find((__bridge AXUIElementRef)k, role, text, depth + 1); if (r) return r; } return nil; }
static int dialogs(AXUIElementRef app) { int n = 0; for (id w in attr(app, kAXWindowsAttribute)) { NSString *s = attr((__bridge AXUIElementRef)w, kAXSubroleAttribute); if ([s isEqual:@"AXDialog"] || [s isEqual:@"AXSystemDialog"]) n++; for (id k in attr((__bridge AXUIElementRef)w, kAXChildrenAttribute)) if ([attr((__bridge AXUIElementRef)k, kAXRoleAttribute) isEqual:@"AXSheet"]) n++; } return n; }
static NSString *presses(AXUIElementRef app) { for (int i = 0; i < 20; i++) { NSString *s = [NSString stringWithFormat:@"presses %d", i]; if (find(app, @"AXStaticText", s, 0)) return s; } return @"?"; }
int main(int c, char **v) { @autoreleasepool {
  pid_t pid = atoi(v[1]); AXUIElementRef app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 5);
  printf("windows: %lu\n", [attr(app, kAXWindowsAttribute) count]);
  for (NSString *name in @[@"Sheet", @"Slow", @"Alert"]) {
    id b = find(app, @"AXButton", name, 0); if (!b) { printf("%s: button not found\n", name.UTF8String); continue; }
    AXUIElementRef be = (__bridge AXUIElementRef)b; AXUIElementSetMessagingTimeout(be, 1.0);
    __block _Atomic int done = 0; __block int err = 0; __block double took = 0; double t0 = now();
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ err = AXUIElementPerformAction(be, kAXPressAction); took = now() - t0; done = 1; dispatch_semaphore_signal(sem); });
    AXUIElementRef eye = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(eye, 0.2); double seen = -1; bool before = false; double slowest = 0;
    while (now() - t0 < 2500) { double r = now(); int d = dialogs(eye); double q = now() - r; if (q > slowest) slowest = q; if (d && seen < 0) { seen = now() - t0; before = !done; } if (seen >= 0 && done) break; usleep(10000); }
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 8LL * NSEC_PER_SEC));
    printf("press %-6s -> result %d after %.0f ms | dialog seen by a second thread at %.0f ms%s | slowest look %.0f ms\n", name.UTF8String, err, took, seen, before ? " (before the press returned)" : "", slowest); fflush(stdout);
    usleep(300000); id ok = find(app, @"AXButton", @"OK", 0); if (ok) { int e2 = AXUIElementPerformAction((__bridge AXUIElementRef)ok, kAXPressAction); printf("  dismissed: %d\n", e2); } usleep(500000);
    printf("  app counted: %s\n", presses(app).UTF8String); fflush(stdout); }
  id cell = find(app, @"AXStaticText", @"Item 5", 0), rm = find(app, @"AXButton", @"Remove first", 0);
  if (cell && rm) { AXUIElementRef ce = (__bridge AXUIElementRef)cell; printf("held element reads: %s\n", [attr(ce, kAXValueAttribute) description].UTF8String);
    AXUIElementPerformAction((__bridge AXUIElementRef)rm, kAXPressAction); usleep(400000);
    CFTypeRef val = NULL; int e = AXUIElementCopyAttributeValue(ce, kAXValueAttribute, &val); printf("after removing a row above it, the same element reads: %s (result %d)\n", e ? "nothing" : [(__bridge id)val description].UTF8String, e);
    id six = find(app, @"AXStaticText", @"Item 6", 0), five = find(app, @"AXStaticText", @"Item 5", 0); printf("held == new Item 5: %d, held == new Item 6: %d\n", five ? CFEqual(ce, (__bridge CFTypeRef)five) : -1, six ? CFEqual(ce, (__bridge CFTypeRef)six) : -1); }
} }
