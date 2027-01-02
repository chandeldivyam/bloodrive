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
// Types `text` in events of `size` characters with `gap` ms between them, `wait` ms after a Return (none if it's negative).
// With `look`, it goes on reading the value meanwhile, as bloodrive does.
static void one(id e, NSString *text, int size, double gap, double wait, BOOL look) {
    key(125, kCGEventFlagMaskCommand); usleep(150000);
    if (wait >= 0) {
        key(36, 0); double start = ms();
        while (ms() - start < wait) { if (look) get(e, @"AXValue"); usleep(1000); }
    }
    for (NSUInteger at = 0; at < text.length; at += size) { type([text substringWithRange:NSMakeRange(at, MIN((NSUInteger)size, text.length - at))]); if (gap) usleep(gap * 1000); }
    double start = ms(); while (ms() - start < 350) { if (look) state(e); usleep(5000); }
    NSString *got = last_line(e); BOOL right = wait >= 0 ? [got isEqual:text] : [got hasSuffix:text];
    printf("  %s %-10s %d at a time, %3.0f ms apart, %4.0f ms after Return, %s: %s\n", right ? "ok  " : "LOST", text.UTF8String, size, gap, wait, look ? "looking    " : "not looking", shown(got).UTF8String);
    key(36, 0); usleep(150000);
}
int main(int argc, char **argv) { @autoreleasepool {
    setlinebuf(stdout);
    pid = atoi(argv[1]); AXUIElementRef a = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(a, 1); app = CFBridgingRelease(a);
    CFRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    set(app, @"AXEnhancedUserInterface", @YES); get(app, @"AXRole"); usleep(3000000);
    set(app, @"AXFrontmost", @YES); usleep(500000);
    for (int i = 2; i < argc; i++) { @autoreleasepool {
        NSString *wanted = @(argv[i]); id e = find(get(app, @"AXFocusedWindow"), wanted, 0);
        printf("\n## %s\n", argv[i]);
        if (!e) { printf("  not found\n"); continue; }
        if (!focus(e)) continue;
        for (int look = 1; look >= 0; look--) for (NSNumber *wait in @[@-1, @0, @5, @15, @30, @60, @120, @300]) {
            one(e, @"Bye", 1, 0, wait.doubleValue, look);
            one(e, @"Bye", 1, 0, wait.doubleValue, look);
        }
        for (NSNumber *gap in @[@2, @5, @12, @30]) one(e, @"Bye", 1, gap.doubleValue, 15, YES);
        for (NSNumber *wait in @[@0, @15, @60]) { one(e, @"Bye", 3, 0, wait.doubleValue, YES); one(e, @"Friend", 1, 0, wait.doubleValue, YES); one(e, @"B", 1, 0, wait.doubleValue, YES); one(e, @"Hi", 1, 0, wait.doubleValue, YES); one(e, @"See you soon, my friend", 12, 0, wait.doubleValue, YES); one(e, @"see", 1, 0, wait.doubleValue, YES); one(e, @"123", 1, 0, wait.doubleValue, YES); }
    } }
} }
