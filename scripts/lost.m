// Which letters get lost in Chrome when they follow a line break. It sends key presses, so it only runs on a
// virtual Mac.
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
static int set(id e, NSString *name, id v) { return AXUIElementSetAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, (__bridge CFTypeRef)v); }
static id span(long from, long count) { CFRange r = {from, count}; return CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &r)); }
static NSString *shown(NSString *s) { return s ? [NSString stringWithFormat:@"\"%@\"", [[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] stringByReplacingOccurrencesOfString:@"\u00a0" withString:@"~"]] : @"(none)"; }
static CFRange caret(id e) { CFRange r = {-1, -1}; id v = get(e, @"AXSelectedTextRange"); if (v) AXValueGetValue((__bridge AXValueRef)v, kAXValueTypeCFRange, &r); return r; }
static NSString *text_at(id e, long from, long count) {
    CFTypeRef v = NULL;
    AXError err = AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)e, CFSTR("AXStringForRange"), (__bridge CFTypeRef)span(from, count), &v);
    return err ? [NSString stringWithFormat:@"(error %d)", err] : shown(CFBridgingRelease(v));
}
static NSString *state(id e) {
    CFRange r = caret(e); id n = get(e, @"AXNumberOfCharacters"); NSString *v = get(e, @"AXValue");
    return [NSString stringWithFormat:@"caret %ld+%ld, %@ characters, selected %@, says %@", r.location, r.length, n ?: @"?", shown(get(e, @"AXSelectedText")), shown(v)];
}
// Prints what it says each time that changes.
static void follow(id e, double most) {
    double start = ms(); NSString *last = nil;
    while (ms() - start < most) { double now = ms() - start; NSString *s = state(e); if (![s isEqual:last]) { printf("    %4.0f ms  %s\n", now, s.UTF8String); last = s; } usleep(4000); }
}
static void post(CGEventRef e) { CGEventPost(kCGSessionEventTap, e); CFRelease(e); }
static void key(int code, CGEventFlags flags) {
    CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStatePrivate);
    for (int down = 1; down >= 0; down--) { CGEventRef e = CGEventCreateKeyboardEvent(s, code, down); CGEventSetFlags(e, flags); post(e); }
    CFRelease(s);
}
static void type(NSString *t) {
    CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStatePrivate);
    UniChar c[18]; NSUInteger n = MIN(t.length, 18); [t getCharacters:c range:NSMakeRange(0, n)];
    for (int down = 1; down >= 0; down--) { CGEventRef e = CGEventCreateKeyboardEvent(s, 0, down); CGEventSetFlags(e, 0); CGEventKeyboardSetUnicodeString(e, n, c); post(e); }
    CFRelease(s);
}
static NSString *name(id e) { NSString *d = get(e, @"AXDescription"), *t = get(e, @"AXTitle"); return d.length ? d : t; }
static id find(id e, NSString *wanted, int depth) {
    NSString *role = get(e, @"AXRole");
    if ([role isEqual:@"AXTextArea"] || [role isEqual:@"AXTextField"]) { if ([name(e) isEqual:wanted]) return e; }
    if (depth > 30) return nil;
    for (id k in get(e, @"AXChildren")) { id r = find(k, wanted, depth + 1); if (r) return r; }
    return nil;
}
static BOOL focus(id e) {
    set(e, @"AXFocused", @YES); double start = ms();
    while (ms() - start < 1500) { if ([get(app, @"AXFocusedUIElement") isEqual:e]) { usleep(50000); return YES; } usleep(5000); }
    printf("  it didn't get the focus\n"); return NO;
}
static NSString *last_line(id e) { return [[get(e, @"AXValue") componentsSeparatedByString:@"\n"] lastObject]; }
static int lines(id e) { return (int)[[get(e, @"AXValue") componentsSeparatedByString:@"\n"] count]; }
static BOOL focused(id e) { return [get(app, @"AXFocusedUIElement") isEqual:e]; }
// What bloodrive does: the focus, cmd+down, Return, and the letters once there's a new line, with w1, w2 and w3 ms between them.
static void one(id e, id other, NSString *text, double w1, double w2, double w3) {
    set(other, @"AXFocused", @YES); double start = ms(); while (ms() - start < 1000 && !focused(other)) usleep(5000);
    usleep(250000);
    set(e, @"AXFocused", @YES); start = ms(); while (ms() - start < 1000 && !focused(e)) usleep(5000);
    double f = ms() - start; usleep(w1 * 1000);
    key(125, kCGEventFlagMaskCommand); usleep(w2 * 1000);
    int had = lines(e); get(e, @"AXNumberOfCharacters");
    key(36, 0); start = ms(); while (ms() - start < 1000 && lines(e) <= had) usleep(10000);
    double r = ms() - start; get(e, @"AXNumberOfCharacters"); usleep(w3 * 1000);
    for (NSUInteger at = 0; at < text.length; at++) type([text substringWithRange:NSMakeRange(at, 1)]);
    start = ms(); while (ms() - start < 400) { state(e); usleep(10000); }
    NSString *got = last_line(e);
    printf("  %s %-12s focus %3.0f ms, then %3.0f, cmd+down, then %3.0f, Return, new line after %3.0f ms, then %3.0f: %s\n", [got isEqual:text] ? "ok  " : "LOST", text.UTF8String, f, w1, w2, r, w3, shown(got).UTF8String);
}
int main(int argc, char **argv) { @autoreleasepool {
    setlinebuf(stdout);
    pid = atoi(argv[1]); AXUIElementRef a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 1); app = CFBridgingRelease(a);
    CFRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    set(app, @"AXEnhancedUserInterface", @YES); get(app, @"AXRole"); usleep(3000000);
    set(app, @"AXFrontmost", @YES); usleep(500000);
    id e = find(get(app, @"AXFocusedWindow"), @"One", 0), other = find(get(app, @"AXFocusedWindow"), @"Two", 0);
    if (!e || !other) { printf("not found\n"); return 2; }
    for (int i = 0; i < 2; i++) for (NSNumber *w1 in @[@0, @50, @150]) for (NSNumber *w2 in @[@0, @50, @150]) for (NSNumber *w3 in @[@0, @50, @150]) one(i ? other : e, i ? e : other, @"Bye", w1.doubleValue, w2.doubleValue, w3.doubleValue);
    for (NSString *text in @[@"B", @"Hi", @"123", @"bye", @"Hello", @"Hello there", @"Bob", @"xyzzy"]) for (int i = 0; i < 2; i++) one(i ? other : e, i ? e : other, text, 0, 0, 0);
} }
