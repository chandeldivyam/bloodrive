// What an app says about its focus while it's behind another one, and what happens when it's brought forward. Sends no input.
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
static AXError set(id e, NSString *name, id v) { return AXUIElementSetAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, (__bridge CFTypeRef)v); }
static NSString *what(id e) {
    if (!e) return @"nothing";
    id n = get(e, @"AXTitle"); if (![n length]) n = get(e, @"AXDescription");
    id role = get(e, @"AXRole");
    return [NSString stringWithFormat:@"%@ \"%@\"", role ?: @"(no role)", n ?: @""];
}
static id find(id e, NSString *role, NSString *name, int depth) {
    if (depth > 40) return nil;
    if ([get(e, @"AXRole") isEqual:role]) { if ([name isEqual:@"*"]) return e; }
    if ([get(e, @"AXRole") isEqual:role]) for (NSString *a in @[@"AXTitle", @"AXDescription"]) if ([get(e, a) isEqual:name]) return e;
    for (id k in get(e, @"AXChildren") ?: @[]) { id f = find(k, role, name, depth + 1); if (f) return f; }
    return nil;
}
static id everywhere(void) { static id all; if (!all) { AXUIElementRef e = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(e, 1); all = CFBridgingRelease(e); } return all; }
static pid_t owner(id e) { pid_t p = 0; if (e) AXUIElementGetPid((__bridge AXUIElementRef)e, &p); return p; }
static void say(const char *when, id field) {
    id e = get(app, @"AXFocusedUIElement");
    id page = field; while (page && ![get(page, @"AXRole") isEqual:@"AXWebArea"]) page = get(page, @"AXParent");
    if (page) { id in = get(page, @"AXFocusedUIElement"); printf("  %s: the page says it has the focus: %s, and names %s (%s)\n", when, [get(page, @"AXFocused") description].UTF8String, what(in).UTF8String, [in isEqual:field] ? "the field" : "not the field"); }
    printf("  %s: the app names %s (%s), window %s, main %s, frontmost %s, the field says %s. macOS names app %d, %s in %d\n", when, what(e).UTF8String,
        field && [e isEqual:field] ? "the field" : "not the field", what(get(app, @"AXFocusedWindow")).UTF8String, what(get(app, @"AXMainWindow")).UTF8String, [get(app, @"AXFrontmost") description].UTF8String,
        [get(field, @"AXFocused") description].UTF8String, owner(get(everywhere(), @"AXFocusedApplication")), what(get(everywhere(), @"AXFocusedUIElement")).UTF8String, owner(get(everywhere(), @"AXFocusedUIElement")));
}
static void windows(const char *when) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) if ([w[(id)kCGWindowOwnerPID] intValue] == pid) {
        NSDictionary *b = w[(id)kCGWindowBounds]; [out addObject:[NSString stringWithFormat:@"%@ layer %@ %@x%@", w[(id)kCGWindowNumber], w[(id)kCGWindowLayer], b[@"Width"], b[@"Height"]]]; }
    printf("  %s, its windows on screen: %s\n", when, [out componentsJoinedByString:@", "].UTF8String);
}
static void away(void) {
    system("open -a Calculator");
    for (int i = 0; i < 100 && [get(app, @"AXFrontmost") boolValue]; i++) usleep(50000);
    usleep(1000000);
}
static void forward(const char *how, id window, id field, id before) {
    double start = ms(), called = 0;
    double front = 0, mac = 0, named = 0, says = 0;
    if (window) { AXUIElementPerformAction((__bridge AXUIElementRef)window, CFSTR("AXRaise")); set(window, @"AXMain", @YES); }
    AXError e = set(app, @"AXFrontmost", @YES);
    called = ms() - start;
    while (ms() - start < 1500) {
        double now = ms() - start;
        if (!front && [get(app, @"AXFrontmost") boolValue]) front = now;
        if (!mac && owner(get(everywhere(), @"AXFocusedApplication")) == pid) mac = now;
        if (!named && [get(app, @"AXFocusedUIElement") isEqual:before]) named = now;
        if (!says && field && [get(field, @"AXFocused") boolValue]) says = now;
        usleep(5000);
    }
    printf("  -> %s (error %d, calls took %.0f ms): frontmost after %.0f, macOS names the app after %.0f, the app names the same element as before after %.0f, the field says so after %.0f ms (0 = never)\n", how, e, called, front, mac, named, says);
}
int main(int argc, char **argv) { @autoreleasepool {
    setlinebuf(stdout);
    if (argc > 2 && !strcmp(argv[1], "who")) {
        int mode = atoi(argv[2]);
        if (mode == 1) NSApplicationLoad();
        if (mode == 2) { CGEventRef e = CGEventCreate(NULL); CGEventGetLocation(e); CFRelease(e); }
        if (mode == 3) CFRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
        if (mode == 4) CGEventSourceCreate(kCGEventSourceStatePrivate);
        if (mode == 5) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        if (mode == 6) { CGEventRef e = CGEventCreate(NULL); CGEventSetType(e, kCGEventNull); CGEventPost(kCGSessionEventTap, e); CFRelease(e); }
        if (mode == 7) CGMainDisplayID();
        if (mode == 8) { ProcessSerialNumber n = { 0, kCurrentProcess }; TransformProcessType(&n, kProcessTransformToUIElementApplication); }
        const char *names[] = { "nothing", "NSApplicationLoad", "CGEventCreate", "window list", "event source", "run loop", "null event", "main display", "UI element app" };
        double start = ms();
        id a = get(everywhere(), @"AXFocusedApplication"); CFTypeRef v = NULL;
        AXError err = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)everywhere(), CFSTR("AXFocusedUIElement"), &v);
        id e = CFBridgingRelease(v);
        double first = ms() - start; usleep(100000);
        id later = get(everywhere(), @"AXFocusedUIElement");
        printf("  after %s: app %d, element %s in %d, error %d, %.1f ms; 100 ms later: %s\n", names[mode], owner(a), what(e).UTF8String, owner(e), err, first, what(later).UTF8String);
        return 0;
    }
    pid = atoi(argv[1]); app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 2);
    set(app, @"AXManualAccessibility", @YES); set(app, @"AXEnhancedUserInterface", @YES);
    NSString *role = @(argv[2]), *name = @(argv[3]);
    for (int i = 0; i < 60 && !find(app, role, name, 0); i++) usleep(200000);
    id field = find(app, role, name, 0);
    printf("  the field: %s\n", what(field).UTF8String);
    set(app, @"AXFrontmost", @YES); usleep(800000);
    AXError e = set(field, @"AXFocused", @YES); usleep(500000);
    printf("  focusing it: error %d\n", e);
    say("in front", field); windows("in front");
    id before = get(app, @"AXFocusedUIElement"), window = get(field, @"AXWindow");
    away(); say("behind Calculator", field); windows("behind");
    forward("only AXFrontmost", nil, field, before); say("in front again", field);
    away(); forward("AXRaise, AXMain, AXFrontmost", window, field, before); say("in front again", field); windows("in front again");
    NSArray *all = get(app, @"AXWindows");
    for (id w in all) if (![w isEqual:window] && [get(w, @"AXSubrole") isEqual:@"AXStandardWindow"]) {
        AXUIElementPerformAction((__bridge AXUIElementRef)w, CFSTR("AXRaise")); set(w, @"AXMain", @YES); usleep(500000);
        say("its other window in front", field);
        away(); say("behind Calculator", field);
        forward("the first window, from behind both", window, field, before); say("then", field);
        break;
    }
} return 0; }
