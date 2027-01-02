// What boxes on a page say about their text, caret and selection after each kind of key. It sends key
// presses, so it only runs on a virtual Mac.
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
        printf("  before the focus: %s\n", state(e).UTF8String);
        if (!focus(e)) continue;
        printf("  with the focus:   %s\n", state(e).UTF8String);
        long n = [get(e, @"AXNumberOfCharacters") longValue];
        printf("  caret set to the end, %ld:\n", n); set(e, @"AXSelectedTextRange", span(n, 0)); follow(e, 150);
        printf("  caret set to the start:\n"); set(e, @"AXSelectedTextRange", span(0, 0)); follow(e, 100);
        printf("  cmd+down:\n"); key(125, kCGEventFlagMaskCommand); follow(e, 200);
        long from = caret(e).location;
        printf("  x:\n"); type(@"x"); follow(e, 200);
        printf("    from there: %s\n", text_at(e, from, caret(e).location - from).UTF8String);
        from = caret(e).location;
        printf("  Return:\n"); key(36, 0); follow(e, 400);
        printf("    the next 3 from where the caret was: %s\n", text_at(e, from, 3).UTF8String);
        printf("  yz:\n"); type(@"yz"); follow(e, 200);
        printf("    from there: %s\n", text_at(e, from, caret(e).location - from).UTF8String);
        from = caret(e).location;
        printf("  Return, Return:\n"); key(36, 0); follow(e, 200); key(36, 0); follow(e, 200);
        printf("  w:\n"); type(@"w"); follow(e, 200);
        printf("    from there: %s\n", text_at(e, from, caret(e).location - from).UTF8String);
        n = [get(e, @"AXNumberOfCharacters") longValue];
        printf("  all selected by range, 0+%ld:\n", n); set(e, @"AXSelectedTextRange", span(0, n)); follow(e, 150);
        printf("  New:\n"); type(@"New"); follow(e, 200);
        printf("  Return, then \"text\", then all selected by range:\n"); key(36, 0); usleep(200000); type(@"text"); usleep(200000);
        n = [get(e, @"AXNumberOfCharacters") longValue]; set(e, @"AXSelectedTextRange", span(0, n)); follow(e, 100);
        printf("  forward delete:\n"); key(117, 0); follow(e, 200);
    } }
} }
