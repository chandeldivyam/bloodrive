// What has the focus in everyday apps, and which windows they open after a shortcut. Sends key presses, so it only runs on a virtual Mac.
#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#include "vm_only.h"
static pid_t pid;
static id app;
static double ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id get(id e, NSString *name) {
    CFTypeRef v = NULL;
    AXError err = e ? AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &v) : kAXErrorFailure;
    return err ? nil : CFBridgingRelease(v);
}
static BOOL settable(id e, NSString *name) { Boolean b = false; AXUIElementIsAttributeSettable((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &b); return b; }
static pid_t owner(id e) { pid_t p = 0; if (e) AXUIElementGetPid((__bridge AXUIElementRef)e, &p); return p; }
static NSString *frame(id e) { CGRect r = CGRectZero; id v = get(e, @"AXFrame"); if (v) AXValueGetValue((__bridge AXValueRef)v, kAXValueTypeCGRect, &r); return [NSString stringWithFormat:@"%.0f,%.0f %.0fx%.0f", r.origin.x, r.origin.y, r.size.width, r.size.height]; }
static NSString *what(id e) {
    if (!e) return @"nothing";
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@", get(e, @"AXRole") ?: @"(no role)"];
    for (NSString *a in @[@"AXSubrole", @"AXTitle", @"AXDescription", @"AXIdentifier", @"AXValue"]) { NSString *v = [get(e, a) description]; if (v.length) [s appendFormat:@" %@=\"%@\"", [a substringFromIndex:2], v.length > 60 ? [v substringToIndex:60] : v]; }
    [s appendFormat:@" at %@, focused %@, %lu inside, value settable %d", frame(e), get(e, @"AXFocused"), (unsigned long)[get(e, @"AXChildren") count], settable(e, @"AXValue")];
    return s;
}
static id everywhere(void) { static id all; if (!all) { AXUIElementRef e = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(e, 1); all = CFBridgingRelease(e); } return all; }
static void focus(void) {
    id a = get(app, @"AXFocusedUIElement"), b = get(everywhere(), @"AXFocusedUIElement"), again = get(app, @"AXFocusedUIElement");
    printf("  the app names   %s\n  macOS names     %s, of %d\n  they're %s. Asked again, the app names %s. In front: %s\n", what(a).UTF8String, what(b).UTF8String, owner(b), [a isEqual:b] ? "the same" : "DIFFERENT", [a isEqual:again] ? "the same one" : "ANOTHER ONE", [get(app, @"AXFrontmost") description].UTF8String);
    for (id e = a; e; e = get(e, @"AXParent")) {
        id up = get(e, @"AXParent");
        printf("    %s%s\n", what(e).UTF8String, !up ? "" : [get(up, @"AXChildren") containsObject:e] ? "" : "   NOT among the children of what's around it");
    }
    if (b && ![a isEqual:b]) for (id e = b; e; e = get(e, @"AXParent")) printf("    macOS: %s\n", what(e).UTF8String);
}
static void tree(id e, int depth, int most) {
    printf("    %*s%s\n", depth * 2, "", what(e).UTF8String);
    if (depth >= most) return;
    NSArray *k = get(e, @"AXChildren");
    for (NSUInteger i = 0; i < k.count && i < 12; i++) tree(k[i], depth + 1, most);
}
static NSArray *windows(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) if ([w[(id)kCGWindowOwnerPID] intValue] == pid) {
        NSDictionary *b = w[(id)kCGWindowBounds];
        [out addObject:[NSString stringWithFormat:@"%@ layer %@ %@x%@ at %@,%@ alpha %@", w[(id)kCGWindowNumber], w[(id)kCGWindowLayer], b[@"Width"], b[@"Height"], b[@"X"], b[@"Y"], w[(id)kCGWindowAlpha]]]; }
    return out;
}
static void key(int code, CGEventFlags flags) {
    CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStatePrivate);
    for (int down = 1; down >= 0; down--) { CGEventRef e = CGEventCreateKeyboardEvent(s, code, down); CGEventSetFlags(e, flags); CGEventPost(kCGSessionEventTap, e); CFRelease(e); }
    CFRelease(s);
}
static void watch(double most) {
    double start = ms(); NSArray *last = nil; NSString *focused = nil, *window = nil;
    while (ms() - start < most) {
        double now = ms() - start;
        NSArray *w = windows(); if (![w isEqual:last]) { printf("  %5.0f ms, windows: %s\n", now, [w componentsJoinedByString:@" | "].UTF8String); last = w; }
        id f = get(app, @"AXFocusedUIElement"); NSString *s = [NSString stringWithFormat:@"%@ \"%@\"", get(f, @"AXRole"), get(f, @"AXTitle") ?: @""]; if (![s isEqual:focused]) { printf("  %5.0f ms, focus: %s\n", now, s.UTF8String); focused = s; }
        NSString *t = [NSString stringWithFormat:@"%@", get(get(app, @"AXFocusedWindow"), @"AXTitle")]; if (![t isEqual:window]) { printf("  %5.0f ms, window: %s\n", now, t.UTF8String); window = t; }
        usleep(10000);
    }
}
int main(int argc, char **argv) { @autoreleasepool {
    setlinebuf(stdout);
    pid = atoi(argv[2]); AXUIElementRef a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 1); app = CFBridgingRelease(a);
    CFRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    if (!strcmp(argv[1], "focus")) focus();
    if (!strcmp(argv[1], "tree")) { id e = get(app, @"AXFocusedUIElement"); for (int i = 0; i < 3 && get(e, @"AXParent"); i++) e = get(e, @"AXParent"); tree(e, 0, 5); }
    if (!strcmp(argv[1], "key")) { CGEventFlags f = 0; if (strstr(argv[4], "cmd")) f |= kCGEventFlagMaskCommand; if (strstr(argv[4], "shift")) f |= kCGEventFlagMaskShift; key(atoi(argv[3]), f); watch(atof(argv[5])); }
} }
