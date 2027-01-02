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

static CGPoint pointer(void) { CGEventRef e = CGEventCreate(NULL); CGPoint p = CGEventGetLocation(e); CFRelease(e); return p; }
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


// What macOS has counted as coming from the hardware.
static const CGEventType KINDS[] = { kCGEventKeyDown, kCGEventFlagsChanged, kCGEventLeftMouseDown, kCGEventMouseMoved };
static uint32_t count(int i) { return CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, KINDS[i]); }
static void counted(const char *what, void (^does)(void)) {
    uint32_t old[4]; for (int i = 0; i < 4; i++) old[i] = count(i);
    int before = heard;
    does(); usleep(150000);
    printf("== counted as hardware after %s: keys %u, modifiers %u, clicks %u, moves %u. heard by our tap: %d\n", what, count(0) - old[0], count(1) - old[1], count(2) - old[2], count(3) - old[3], heard - before);
}
static void one(int code, CGEventFlags flags, NSString *text, BOOL down) {
    CGEventRef e = CGEventCreateKeyboardEvent(source, code, down); CGEventSetFlags(e, flags);
    if (text) { UniChar c[32]; [text getCharacters:c range:NSMakeRange(0, text.length)]; CGEventKeyboardSetUnicodeString(e, text.length, c); }
    deliver(e, NO);
}
static void mouse(CGEventType t, CGPoint p) { CGEventRef c = CGEventCreateMouseEvent(source, t, p, kCGMouseButtonLeft); if (t != kCGEventMouseMoved) CGEventSetIntegerValueField(c, kCGMouseEventClickState, 1); deliver(c, NO); }
static NSString *value(id f) { return [get(f, @"AXValue") description] ?: @""; }
static BOOL set_range(id f, CFIndex from, CFIndex length) {
    CFRange r = { from, length }; CFTypeRef v = AXValueCreate(kAXValueCFRangeType, &r);
    AXError e = AXUIElementSetAttributeValue((__bridge AXUIElementRef)f, CFSTR("AXSelectedTextRange"), v); CFRelease(v);
    return e == 0;
}
static void wait_still(id f) { NSString *last = nil; for (int i = 0; i < 40; i++) { NSString *now = value(f); if ([now isEqual:last] && i > 4) return; last = now; usleep(25000); } }

static void try_counts(void) {
    id field = find(app, @[@"AXTextField", @"AXTextArea"], @"Name", 0);
    focus(field);
    CGEventFlags flags = 0; int a = key_for('a', &flags), s = key_for('s', &flags);
    counted("nothing", ^{});
    counted("a key", ^{ one(a, 0, nil, YES); usleep(20000); printf("  while it's down: key %d\n", CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, a)); one(a, 0, nil, NO); });
    counted("a text", ^{ one(0, 0, @"Hello", YES); one(0, 0, @"Hello", NO); });
    counted("cmd+s, with cmd as a key", ^{
        one(55, kCGEventFlagMaskCommand, nil, YES); one(s, kCGEventFlagMaskCommand, nil, YES); usleep(20000);
        printf("  while they're down: cmd %d, flags %llx\n", CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, 55), CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState));
        one(s, kCGEventFlagMaskCommand, nil, NO); one(55, 0, nil, NO); });
    CGRect f = frame(field); CGPoint p = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
    counted("a move", ^{ mouse(kCGEventMouseMoved, p); });
    counted("a click", ^{ mouse(kCGEventLeftMouseDown, p); usleep(20000); printf("  while it's down: button %d\n", CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft)); mouse(kCGEventLeftMouseUp, p); });
}

static void try_replace(NSString *name, NSString *text) {
    for (int way = 0; way < 2; way++) {
        id field = find(app, @[@"AXTextField", @"AXTextArea"], name, 0);
        printf("== replace %s, %s\n", name.UTF8String, way ? "with cmd+a" : "by selecting all of it");
        if (!field) { puts("  not found"); return; }
        focus(field);
        NSString *before = value(field);
        id n = get(field, @"AXNumberOfCharacters");
        if (way) { CGEventFlags flags = 0; int a = key_for('a', &flags); key(a, kCGEventFlagMaskCommand, nil, NO); usleep(100000); }
        else printf("  selected: %d\n", set_range(field, 0, MAX((NSInteger)before.length, [n integerValue])));
        CFRange r = range(field);
        printf("  before %s, count %s, selected %ld+%ld\n", shown(before).UTF8String, shown(n).UTF8String, r.location, r.length);
        type(text, 1, NO);
        wait_still(field);
        r = range(field);
        NSString *now = value(field);
        printf("  after %s (%lu), selected %ld+%ld%s\n", shown(now).UTF8String, now.length, r.location, r.length, [now isEqual:text] ? "  EXACT" : now.length == text.length ? "  as long" : "");
    }
}

// The first text field that's outside of a page.
static id address(id e, int depth) {
    NSString *role = get(e, @"AXRole");
    if (depth > 25 || [role isEqual:@"AXWebArea"]) return nil;
    if ([@[@"AXTextField", @"AXComboBox", @"AXSearchField"] containsObject:role ?: @""]) return e;
    for (id k in get(e, @"AXChildren") ?: @[]) { id f = address(k, depth + 1); if (f) return f; }
    return nil;
}
static void try_address(NSString *url) {
    id field = address(get(app, @"AXFocusedWindow") ?: get(app, @"AXMainWindow"), 0);
    printf("== address: %s %s\n", shown(get(field, @"AXRole")).UTF8String, shown(get(field, @"AXDescription")).UTF8String);
    if (!field) return;
    for (int way = 0; way < 2; way++) {
        focus(field);
        usleep(200000);
        NSString *before = value(field);
        BOOL ok = YES;
        if (way) { CGEventFlags flags = 0; key(key_for('a', &flags), kCGEventFlagMaskCommand, nil, NO); usleep(100000); } else ok = set_range(field, 0, before.length);
        CFRange r = range(field);
        printf("  %s: before %s, selected %d, %ld+%ld\n", way ? "cmd+a" : "range", shown(before).UTF8String, ok, r.location, r.length);
        for (NSUInteger i = 0; i < url.length; i += 8) {
            type([url substringWithRange:NSMakeRange(i, MIN(8u, url.length - i))], 1, NO);
            usleep(60000);
            r = range(field);
            printf("  typed %lu: %s, selected %ld+%ld\n", MIN(i + 8, url.length), shown(value(field)).UTF8String, r.location, r.length);
        }
        usleep(300000);
        r = range(field);
        printf("  a moment later: %s, selected %ld+%ld\n", shown(value(field)).UTF8String, r.location, r.length);
        printf("  return at %.6f\n", ms() / 1000);
        key(36, 0, nil, NO);
        sleep(3);
        printf("  3 s later: %s\n", shown(value(field)).UTF8String);
    }
}

static void try_menu(void) {
    for (NSString *name in @[@"Pointer item", @"Mouse item", @"Click item", @"Plain text"]) for (int moves = 0; moves < 2; moves++) {
        id e = find(app, @[@"AXMenuItem", @"AXGroup", @"AXStaticText"], name, 0);
        if (!e) { printf("== %s not found\n", name.UTF8String); continue; }
        CGRect f = frame(e); CGPoint p = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        mouse(kCGEventMouseMoved, CGPointMake(p.x + 200, p.y + 90)); usleep(150000);
        printf("== %s, role %s, %s at %.6f, press: %s\n", name.UTF8String, shown(get(e, @"AXRole")).UTF8String, moves ? "after a move" : "without a move", ms() / 1000, "");
        if (moves) { mouse(kCGEventMouseMoved, p); usleep(30000); }
        mouse(kCGEventLeftMouseDown, p); usleep(15000); mouse(kCGEventLeftMouseUp, p);
        usleep(300000);
        if (!moves) { AXError r = AXUIElementPerformAction((__bridge AXUIElementRef)e, kAXPressAction); printf("  AXPress at %.6f says %d\n", ms() / 1000, r); usleep(300000); }
    }
}

static BOOL use_source(NSString *name) {
    NSArray *all = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)@{ (__bridge id)kTISPropertyInputSourceID: name }, true));
    if (!all.count) { printf("  no %s\n", name.UTF8String); return NO; }
    TISInputSourceRef s = (__bridge TISInputSourceRef)all[0];
    OSStatus on = TISEnableInputSource(s), chosen = TISSelectInputSource(s);
    usleep(700000);
    TISInputSourceRef now = TISCopyCurrentKeyboardInputSource();
    printf("  %s: enabled %d, chosen %d, now %s\n", name.UTF8String, on, chosen, ((__bridge NSString *)TISGetInputSourceProperty(now, kTISPropertyInputSourceID)).UTF8String);
    return chosen == 0;
}
static void try_pinyin(void) {
    puts("== with Pinyin");
    if (!use_source(@"com.apple.inputmethod.SCIM.ITABC")) { use_source(@"com.apple.inputmethod.SCIM"); if (!use_source(@"com.apple.inputmethod.SCIM.ITABC")) return; }
    CGEventFlags flags = 0; printf("  a is key %d on the layout below\n", key_for('a', &flags));
    try_replace(@"Name", @"Hello, it's nice to meet you");
    try_replace(@"Name", @"ni");
    use_source(@"com.apple.keylayout.ABC"); use_source(@"com.apple.keylayout.US");
}

static void try_windows(void) {
    double start = ms();
    NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    printf("== %lu windows on screen, asked in %.2f ms\n", all.count, ms() - start);
    for (NSDictionary *w in all) { CGRect r; CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &r);
        printf("  %s (%s) layer %s alpha %s at %.0f,%.0f %.0fx%.0f\n", [w[@"kCGWindowOwnerName"] UTF8String], [w[@"kCGWindowOwnerPID"] intValue] == pid ? "ours" : "other", shown(w[@"kCGWindowLayer"]).UTF8String, shown(w[@"kCGWindowAlpha"]).UTF8String, r.origin.x, r.origin.y, r.size.width, r.size.height); }
}
static NSString *on_top(CGPoint p) {
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) { CGRect r; CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &r);
        if ([w[@"kCGWindowLayer"] intValue] == 0 && CGRectContainsPoint(r, p)) return [NSString stringWithFormat:@"%@ %@", w[@"kCGWindowOwnerName"], w[@"kCGWindowNumber"]]; }
    return @"nothing";
}
// Something else is in front. Brings the window forward in three steps, and clicks.
static void try_forward(void) {
    id w = get(app, @"AXFocusedWindow") ?: get(app, @"AXMainWindow");
    NSArray *all = get(app, @"AXWindows");
    if (!w) w = all.firstObject;
    id field = find(w, @[@"AXTextField", @"AXTextArea"], @"Name", 0);
    CGRect f = frame(field ?: w); CGPoint p = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
    printf("== forward: in front is %s, on top there: %s\n", NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String, on_top(p).UTF8String);
    double start = ms();
    AXError a = AXUIElementPerformAction((__bridge AXUIElementRef)w, kAXRaiseAction); double t1 = ms() - start;
    AXError b = AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, kAXMainAttribute, kCFBooleanTrue); double t2 = ms() - start;
    AXError c = AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, kAXFrontmostAttribute, kCFBooleanTrue); double t3 = ms() - start;
    double front = 0, focused = 0;
    while (ms() - start < 2000 && !(front && focused)) {
        if (!front && [get(app, @"AXFrontmost") boolValue]) front = ms() - start;
        if (!focused && [get(app, @"AXFocusedWindow") isEqual:w]) focused = ms() - start;
        usleep(2000);
    }
    printf("  raise %d %.1f ms, main %d %.1f, front %d %.1f. in front after %.1f, focused after %.1f, on top now: %s\n", a, t1, b, t2, c, t3, front, focused, on_top(p).UTF8String);
    whose("after bringing it forward");
    printf("  click at %.6f\n", ms() / 1000);
    mouse(kCGEventMouseMoved, p); mouse(kCGEventLeftMouseDown, p); mouse(kCGEventLeftMouseUp, p); usleep(300000);
    printf("  focused there: %d\n", [get(field, @"AXFocused") boolValue]);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        pid = atoi(argv[1]);
        NSString *what = @(argv[2]);
        app = CFBridgingRelease(AXUIElementCreateApplication(pid));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 2);
        for (NSString *n in @[@"AXManualAccessibility", @"AXEnhancedUserInterface"]) AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, (__bridge CFStringRef)n, kCFBooleanTrue);
        source = CGEventSourceCreate(kCGEventSourceStatePrivate);
        CGEventSourceSetLocalEventsSuppressionInterval(source, 0);
        pthread_t t; pthread_create(&t, NULL, listen_for_people, NULL);
        sleep(3);
        if ([what isEqual:@"behind"]) { try_windows(); try_forward(); return 0; }
        try_windows();
        try_counts();
        for (NSString *name in @[@"Name", @"Note", @"Story", @"Password"]) try_replace(name, [name isEqual:@"Password"] ? @"hunter2 is long" : @"A new text, with \"quotes\" -- ok?");
        try_menu();
        if (argc > 3) try_address(@(argv[3]));
        try_pinyin();
    }
    return 0;
}
