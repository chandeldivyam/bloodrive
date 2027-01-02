// Types and clicks in an app's window, and prints how that arrives. Only on a virtual Mac.
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
#include <pthread.h>
#include <unistd.h>
#include "vm_only.h"

static pid_t pid;
static id app;
static CGEventSourceRef source;
static _Atomic int heard;

static double ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id get(id e, NSString *name) {
    CFTypeRef v = NULL;
    AXError err = e ? AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &v) : kAXErrorFailure;
    return err ? nil : CFBridgingRelease(v);
}
static id asked(id e, NSString *name, CFRange r, AXError *err) {
    CFTypeRef v = NULL, arg = AXValueCreate(kAXValueCFRangeType, &r);
    *err = AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, arg, &v);
    CFRelease(arg);
    return *err ? nil : CFBridgingRelease(v);
}
static CFRange range(id e) {
    id v = get(e, @"AXSelectedTextRange");
    CFRange r = { -1, 0 };
    if (v) AXValueGetValue((__bridge AXValueRef)v, kAXValueCFRangeType, &r);
    return r;
}
static BOOL named(id e, NSString *name) {
    for (NSString *a in @[@"AXTitle", @"AXDescription", @"AXDOMIdentifier"]) { id v = get(e, a); if ([v isKindOfClass:NSString.class] && [[v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqual:name]) return YES; }
    id label = get(e, @"AXTitleUIElement");
    return label && [get(label, @"AXValue") isEqual:name];
}
static id find(id e, NSArray *roles, NSString *name, int depth) {
    if (depth > 40) return nil;
    if ([roles containsObject:get(e, @"AXRole") ?: @""] && named(e, name)) return e;
    for (id k in get(e, @"AXChildren") ?: @[]) { id f = find(k, roles, name, depth + 1); if (f) return f; }
    return nil;
}
static CGRect frame(id e) {
    CGRect r = CGRectZero; id v = get(e, @"AXFrame");
    if (v) AXValueGetValue((__bridge AXValueRef)v, kAXValueCGRectType, &r);
    return r;
}
static NSString *shown(id v) {
    if (!v) return @"nothing";
    NSData *d = [NSJSONSerialization dataWithJSONObject:@[[v description]] options:NSJSONWritingWithoutEscapingSlashes error:nil];
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    return [s substringWithRange:NSMakeRange(1, s.length - 2)];
}

// The key and the modifiers for a character on the current keyboard. -1 if it has none.
static int key_for(unichar c, CGEventFlags *flags) {
    TISInputSourceRef layout = TISCopyCurrentKeyboardLayoutInputSource();
    CFDataRef data = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData);
    if (!data) return -1;
    const UCKeyboardLayout *l = (const UCKeyboardLayout *)CFDataGetBytePtr(data);
    for (int m = 0; m < 4; m++) for (int k = 0; k < 128; k++) {
        UInt32 dead = 0; UniChar out[4]; UniCharCount n = 0;
        UInt32 mods = (m & 1 ? shiftKey >> 8 : 0) | (m & 2 ? optionKey >> 8 : 0);
        if (UCKeyTranslate(l, k, kUCKeyActionDown, mods, LMGetKbdType(), 0, &dead, 4, &n, out) || dead || n != 1 || out[0] != c) continue;
        *flags = (m & 1 ? kCGEventFlagMaskShift : 0) | (m & 2 ? kCGEventFlagMaskAlternate : 0);
        return k;
    }
    return -1;
}

static void deliver(CGEventRef e, BOOL to_pid) { if (to_pid) CGEventPostToPid(pid, e); else CGEventPost(kCGSessionEventTap, e); CFRelease(e); }
static void key(int code, CGEventFlags flags, NSString *text, BOOL to_pid) {
    for (int down = 1; down >= 0; down--) {
        CGEventRef e = CGEventCreateKeyboardEvent(source, code, down);
        CGEventSetFlags(e, flags);
        if (text) { UniChar c[32]; NSUInteger n = MIN(text.length, 32u); [text getCharacters:c range:NSMakeRange(0, n)]; CGEventKeyboardSetUnicodeString(e, n, c); }
        deliver(e, to_pid);
    }
}

// 0: each character by itself, as text. 1: up to 20 at once. 2: the keys of this keyboard, and text where it has none.
static void type(NSString *text, int method, BOOL to_pid) {
    if (method == 1) {
        for (NSUInteger i = 0; i < text.length; ) {
            NSRange r = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(i, MIN(18u, text.length - i))];
            key(0, 0, [text substringWithRange:r], to_pid);
            i = NSMaxRange(r);
        }
        return;
    }
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
        usingBlock:^(NSString *c, NSRange r, NSRange er, BOOL *stop) {
        CGEventFlags flags = 0;
        int code = method == 2 && c.length == 1 ? key_for([c characterAtIndex:0], &flags) : -1;
        if (code >= 0) key(code, flags, nil, to_pid); else key(0, 0, c, to_pid);
    }];
}

static BOOL focus(id field) {
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)field, kAXFocusedAttribute, kCFBooleanTrue);
    double start = ms();
    while (ms() - start < 1500) { if ([get(field, @"AXFocused") boolValue]) break; usleep(1000); }
    BOOL mine = [get(app, @"AXFocusedUIElement") isEqual:field];
    printf("  focused after %.1f ms, the app agrees: %d\n", ms() - start, mine);
    return mine;
}

static void try_typing(NSString *name, NSString *text, int method, BOOL to_pid) {
    id field = find(app, @[@"AXTextField", @"AXTextArea"], name, 0);
    printf("== %s, method %d%s\n", name.UTF8String, method, to_pid ? ", to the process" : "");
    if (!field) { puts("  not found"); return; }
    focus(field);
    NSString *before = [get(field, @"AXValue") description] ?: @"";
    CFRange end = { before.length, 0 };
    CFTypeRef v = AXValueCreate(kAXValueCFRangeType, &end);
    AXError moved = AXUIElementSetAttributeValue((__bridge AXUIElementRef)field, CFSTR("AXSelectedTextRange"), v);
    usleep(50000);
    CFRange r = range(field);
    printf("  before %s, count %s, caret %ld+%ld (moving it: %d)\n", shown(before).UTF8String, shown(get(field, @"AXNumberOfCharacters")).UTF8String, r.location, r.length, moved);
    double start = ms(), first = 0, all = 0, posted;
    type(text, method, to_pid);
    posted = ms() - start;
    NSString *now = before;
    while (ms() - start < 3000) {
        now = [get(field, @"AXValue") description] ?: @"";
        if (!first && ![now isEqual:before]) first = ms() - start;
        if (now.length >= before.length + text.length && !all) { all = ms() - start; break; }
        usleep(500);
    }
    usleep(100000);
    now = [get(field, @"AXValue") description] ?: @"";
    r = range(field);
    AXError err = 0;
    CFIndex from = MAX(0, r.location - (CFIndex)text.length);
    id back = r.location >= 0 ? asked(field, @"AXStringForRange", CFRangeMake(from, r.location - from), &err) : nil;
    BOOL exact = [now isEqual:[before stringByAppendingString:text]];
    printf("  posted in %.1f ms, first change after %.1f, all after %.1f\n  after  %s%s\n  count %s, caret %ld+%ld, before the caret %s (%d)\n", posted, first, all,
        shown(now).UTF8String, exact ? "  EXACT" : "", shown(get(field, @"AXNumberOfCharacters")).UTF8String, r.location, r.length, shown(back).UTF8String, err);
    fflush(stdout);
}

// One piece after the other, each once the last has arrived.
static void try_pieces(NSString *name, NSString *text, int size) {
    id field = find(app, @[@"AXTextField", @"AXTextArea"], name, 0);
    if (!field) return;
    focus(field);
    double worst = 0, sum = 0; int n = 0;
    for (NSUInteger i = 0; i < text.length; i += size, n++) {
        NSString *piece = [text substringWithRange:NSMakeRange(i, MIN((NSUInteger)size, text.length - i))];
        NSUInteger old = [[get(field, @"AXValue") description] length];
        double start = ms();
        type(piece, 2, NO);
        while (ms() - start < 1000 && [[get(field, @"AXValue") description] length] < old + piece.length) usleep(300);
        double took = ms() - start; sum += took; worst = MAX(worst, took);
    }
    printf("== %s, %d pieces of %d: %.1f ms each, slowest %.1f, now %s\n", name.UTF8String, n, size, sum / n, worst, shown(get(field, @"AXValue")).UTF8String);
}

static CGPoint pointer(void) { CGEventRef e = CGEventCreate(NULL); CGPoint p = CGEventGetLocation(e); CFRelease(e); return p; }
static NSInteger window_at(CGPoint p) {
    double height = NSScreen.screens[0].frame.size.height;
    return [NSWindow windowNumberAtPoint:NSMakePoint(p.x, height - p.y) belowWindowWithWindowNumber:0];
}
static pid_t owner(NSInteger number) {
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, (CGWindowID)number));
    return all.count ? [all[0][(__bridge id)kCGWindowOwnerPID] intValue] : 0;
}
static void try_click(NSString *name, BOOL to_pid) {
    id e = find(app, @[@"AXGroup", @"AXStaticText", @"AXUnknown", @"AXTextField", @"AXButton", @"AXImage"], name, 0);
    printf("== click %s%s\n", name.UTF8String, to_pid ? ", to the process" : "");
    if (!e) { puts("  not found"); return; }
    CGRect f = frame(e);
    CGPoint p = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
    double start = ms();
    NSInteger number = window_at(p);
    double took = ms() - start;
    printf("  at %.0f,%.0f the window server has window %ld of %d (ours is %d), asked in %.2f ms\n", p.x, p.y, (long)number, owner(number), pid, took);
    CGPoint old = pointer();
    int before = heard;
    start = ms();
    for (int down = 1; down >= 0; down--) {
        CGEventRef c = CGEventCreateMouseEvent(source, down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, p, kCGMouseButtonLeft);
        CGEventSetIntegerValueField(c, kCGMouseEventClickState, 1);
        if (to_pid) { CGEventSetIntegerValueField(c, 91, number); CGEventSetIntegerValueField(c, 92, number); }
        deliver(c, to_pid);
    }
    printf("  sent at %.6f. pointer was %.0f,%.0f", ms() / 1000, old.x, old.y);
    for (int i = 0; i < 4; i++) { CGPoint n = pointer(); printf(", after %.1f ms %.0f,%.0f", ms() - start, n.x, n.y); usleep(i * 10000 + 1000); }
    CGWarpMouseCursorPosition(old);
    CGAssociateMouseAndMouseCursorPosition(true);
    usleep(20000);
    CGPoint n = pointer();
    printf(", put back to %.0f,%.0f. Heard as a person: %d\n", n.x, n.y, heard - before);
    usleep(300000);
    fflush(stdout);
}

static void whose(const char *when) {
    AXUIElementRef all = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(all, 1);
    double start = ms();
    id a = get((__bridge id)all, @"AXFocusedApplication"), e = get((__bridge id)all, @"AXFocusedUIElement");
    double took = ms() - start;
    pid_t p = 0, q = 0;
    if (a) AXUIElementGetPid((__bridge AXUIElementRef)a, &p);
    if (e) AXUIElementGetPid((__bridge AXUIElementRef)e, &q);
    printf("-- %s: in front %d %s, keyboard focus in %d, element %s in %d, asked in %.1f ms, same as the app says: %d\n", when, NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier,
        NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String, p, shown(get(e, @"AXRole")).UTF8String, q, took, [e isEqual:get(app, @"AXFocusedUIElement")]);
    fflush(stdout);
}

static CGEventRef hear(CGEventTapProxy proxy, CGEventType t, CGEventRef e, void *c) { heard++; return e; }
static void *listen_for_people(void *x) {
    CFMachPortRef tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, ~0ULL, hear, NULL);
    if (!tap) { puts("no tap"); return NULL; }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, tap, 0), kCFRunLoopCommonModes);
    CFRunLoopRun();
    return NULL;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        pid = atoi(argv[1]);
        NSString *what = @(argv[2]);
        app = CFBridgingRelease(AXUIElementCreateApplication(pid));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 2);
        AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
        source = CGEventSourceCreate(kCGEventSourceStatePrivate);
        CGEventSourceSetLocalEventsSuppressionInterval(source, 0);
        pthread_t t; pthread_create(&t, NULL, listen_for_people, NULL);
        usleep(300000);
        NSString *text = @"Hello It's \"q\" -- 3 \u00e4\u00e9\u20ac\U0001F600. ok";
        whose("at first");
        if ([what isEqual:@"front"]) {
            for (NSString *name in @[@"Name", @"Note", @"Story"]) for (int m = 0; m < 3; m++) try_typing(name, text, m, NO);
            try_typing(@"Password", @"hunter2 \u00e4", 2, NO);
            for (NSString *name in @[@"Name", @"Note", @"Story"]) for (int size = 1; size <= 16; size *= 4) try_pieces(name, @"abcdefghijklmnopqrstuvwxyzabcdef", size);
            CGEventFlags flags = 0; int s = key_for('s', &flags);
            printf("== cmd+s is key %d at %.6f\n", s, ms() / 1000);
            key(s, kCGEventFlagMaskCommand, nil, NO);
            usleep(300000);
            try_click(@"Custom thing", NO);
            try_click(@"Custom thing", YES);
            whose("at last");
        } else {
            try_click(@"Custom thing", YES);
            whose("after a click to the process");
            try_typing(@"Name", @"from behind", 0, YES);
            whose("after typing to the process");
            try_click(@"Custom thing", NO);
            whose("after a real click");
        }
    }
    return 0;
}
