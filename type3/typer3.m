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


static CFMachPortRef g_tap;
static CGEventRef hear(CGEventTapProxy proxy, CGEventType t, CGEventRef e, void *c) { heard++; printf("  [our tap heard type %d, flags %llx]\n", t, CGEventGetFlags(e)); return e; }
static void *listen_for_people(void *x) {
    g_tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, ~0ULL, hear, NULL);
    if (!g_tap) { puts("no tap"); return NULL; }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, g_tap, 0), kCFRunLoopCommonModes);
    CFRunLoopRun();
    return NULL;
}
static void one(int code, CGEventFlags flags, BOOL down) { CGEventRef e = CGEventCreateKeyboardEvent(source, code, down); CGEventSetFlags(e, flags); deliver(e, NO); }
// Modifiers go down one by one, then the key, and up again the other way round.
static void chord(int code, CGEventFlags flags) {
    const struct { int code; CGEventFlags flag; } mods[] = { { 55, kCGEventFlagMaskCommand }, { 56, kCGEventFlagMaskShift }, { 58, kCGEventFlagMaskAlternate } };
    CGEventFlags now = 0;
    for (int i = 0; i < 3; i++) if (flags & mods[i].flag) { now |= mods[i].flag; one(mods[i].code, now, YES); }
    one(code, now, YES); one(code, now, NO);
    for (int i = 2; i >= 0; i--) if (flags & mods[i].flag) { now &= ~mods[i].flag; one(mods[i].code, now, NO); }
}
static void press_letter(char c, CGEventFlags flags) { CGEventFlags extra = 0; int k = key_for(c, &extra); chord(k, flags | extra); }
static void mouse(CGEventType t, CGPoint p) { CGEventRef c = CGEventCreateMouseEvent(source, t, p, kCGMouseButtonLeft); if (t != kCGEventMouseMoved) CGEventSetIntegerValueField(c, kCGMouseEventClickState, 1); deliver(c, NO); }
static CGPoint middle(id e) { CGRect f = frame(e); return CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)); }
static void click_at(id e) { CGPoint p = middle(e); mouse(kCGEventMouseMoved, p); usleep(20000); mouse(kCGEventLeftMouseDown, p); usleep(10000); mouse(kCGEventLeftMouseUp, p); }
static NSString *value(id f) { return [get(f, @"AXValue") description] ?: @""; }
static AXError set_range(id f, CFIndex from, CFIndex length) {
    CFRange r = { from, length }; CFTypeRef v = AXValueCreate(kAXValueCFRangeType, &r);
    AXError e = AXUIElementSetAttributeValue((__bridge AXUIElementRef)f, CFSTR("AXSelectedTextRange"), v); CFRelease(v);
    return e;
}
static id system_focus(pid_t *p) {
    static AXUIElementRef all; if (!all) all = AXUIElementCreateSystemWide();
    id e = get((__bridge id)all, @"AXFocusedUIElement"); *p = 0;
    if (e) AXUIElementGetPid((__bridge AXUIElementRef)e, p);
    return e;
}
static NSString *who(id e) { return e ? [NSString stringWithFormat:@"%@ %@", get(e, @"AXRole"), shown(get(e, @"AXDOMIdentifier") ?: get(e, @"AXDescription") ?: get(e, @"AXTitle"))] : @"nothing"; }

// How long until the field, its app and macOS say that it has the focus.
static BOOL agree(id field, double most) {
    double start = ms(), a = 0, b = 0, c = 0; pid_t p = 0;
    while (ms() - start < most && !(a && b && c)) {
        if (!a && [get(field, @"AXFocused") boolValue]) a = ms() - start;
        if (!b && [get(app, @"AXFocusedUIElement") isEqual:field]) b = ms() - start;
        if (!c && [system_focus(&p) isEqual:field]) c = ms() - start;
        usleep(1000);
    }
    printf("  the field says so after %.1f ms, its app after %.1f, macOS after %.1f. The app names %s, macOS %s of %d\n", a, b, c, who(get(app, @"AXFocusedUIElement")).UTF8String, who(system_focus(&p)).UTF8String, p);
    return b > 0;
}
static id field_called(NSString *name) { return find(app, @[@"AXTextField", @"AXTextArea"], name, 0); }
static BOOL go_to(NSString *name) {
    id field = field_called(name);
    printf("== going to %s\n", name.UTF8String);
    if (!field) { puts("  not found"); return NO; }
    printf("  setting AXFocused says %d\n", AXUIElementSetAttributeValue((__bridge AXUIElementRef)field, kAXFocusedAttribute, kCFBooleanTrue));
    if (agree(field, 1000)) return YES;
    puts("  now with a click"); click_at(field);
    return agree(field, 1000);
}
static void wait_still(id f) { NSString *last = nil; for (int i = 0; i < 60; i++) { NSString *now = value(f); if ([now isEqual:last] && i > 6) return; last = now; usleep(25000); } }
static void replace(NSString *name, NSString *text, BOOL keys) {
    if (!go_to(name)) return;
    id field = field_called(name);
    NSString *before = value(field);
    NSInteger count = MAX((NSInteger)before.length, [get(field, @"AXNumberOfCharacters") integerValue]);
    double start = ms(), took = 0;
    AXError e = 0;
    if (keys) press_letter('a', kCGEventFlagMaskCommand); else e = set_range(field, 0, count);
    while (ms() - start < 1000) { CFRange r = range(field); if (r.location == 0 && r.length >= count && count) { took = ms() - start; break; } usleep(1000); }
    CFRange r = range(field);
    printf("  %s says %d: before %s, all of it selected after %.1f ms (%ld+%ld)\n", keys ? "cmd+a" : "the range", e, shown(before).UTF8String, took, r.location, r.length);
    type(text, 1, NO);
    wait_still(field);
    NSString *now = value(field); r = range(field);
    printf("  after %s, caret %ld+%ld%s\n", shown(now).UTF8String, r.location, r.length, [now isEqual:text] ? "  EXACT" : now.length == text.length ? "  as long" : "");
}
// Everything with this text in its value, title or description.
static id with_text(id e, NSString *text, int depth) {
    if (depth > 45) return nil;
    for (NSString *a in @[@"AXValue", @"AXTitle", @"AXDescription"]) { id v = get(e, a); if ([v isKindOfClass:NSString.class] && [v isEqual:text]) return e; }
    for (id k in get(e, @"AXChildren") ?: @[]) { id f = with_text(k, text, depth + 1); if (f) return f; }
    return nil;
}
static void items(void) {
    for (NSString *name in @[@"Pointer item", @"Mouse item", @"Click item", @"Plain text"]) {
        id e = with_text(app, name, 0);
        if (!e) { printf("== %s not found\n", name.UTF8String); continue; }
        CFArrayRef names = NULL; AXUIElementCopyActionNames((__bridge AXUIElementRef)e, &names);
        printf("== %s, %s, offers %s\n", name.UTF8String, who(e).UTF8String, [[(__bridge_transfer NSArray *)names componentsJoinedByString:@" "] UTF8String]);
        mouse(kCGEventMouseMoved, CGPointMake(middle(e).x + 250, middle(e).y + 120)); usleep(200000);
        printf("  a press at %.6f", ms() / 1000); printf(" says %d\n", AXUIElementPerformAction((__bridge AXUIElementRef)e, kAXPressAction)); usleep(300000);
        printf("  a click at %.6f\n", ms() / 1000); click_at(e); usleep(300000);
    }
}
static id outside(id e, int depth) {
    NSString *role = get(e, @"AXRole");
    if (depth > 25 || [role isEqual:@"AXWebArea"]) return nil;
    if ([@[@"AXTextField", @"AXComboBox", @"AXSearchField"] containsObject:role ?: @""]) return e;
    for (id k in get(e, @"AXChildren") ?: @[]) { id f = outside(k, depth + 1); if (f) return f; }
    return nil;
}
static id page(id e, int depth) {
    if (depth > 30) return nil;
    if ([get(e, @"AXRole") isEqual:@"AXWebArea"]) return e;
    for (id k in get(e, @"AXChildren") ?: @[]) { id f = page(k, depth + 1); if (f) return f; }
    return nil;
}
static void on_page(const char *when) { id p = page(get(app, @"AXFocusedWindow"), 0); printf("  %s, the page is %s %s\n", when, shown([get(p, @"AXURL") description]).UTF8String, shown(get(p, @"AXTitle") ?: get(p, @"AXDescription")).UTF8String); }
static void address(NSString *url, BOOL new_tab) {
    printf("== address%s\n", new_tab ? " in a new tab" : "");
    if (new_tab) { press_letter('t', kCGEventFlagMaskCommand); sleep(2); }
    id field = outside(get(app, @"AXFocusedWindow"), 0);
    printf("  it's %s, settable %s\n", who(field).UTF8String, "");
    if (!new_tab) AXUIElementSetAttributeValue((__bridge AXUIElementRef)field, kAXFocusedAttribute, kCFBooleanTrue);
    agree(field, 1000);
    NSString *before = value(field);
    AXError e = set_range(field, 0, before.length);
    usleep(50000); CFRange r = range(field);
    printf("  before %s, selecting all says %d: %ld+%ld\n", shown(before).UTF8String, e, r.location, r.length);
    for (NSUInteger i = 0; i < url.length; i += 12) {
        type([url substringWithRange:NSMakeRange(i, MIN(12u, url.length - i))], 1, NO);
        usleep(80000); r = range(field);
        printf("  typed %lu of %lu: %s, selected %ld+%ld\n", MIN(i + 12, url.length), url.length, shown(value(field)).UTF8String, r.location, r.length);
    }
    usleep(400000); r = range(field);
    printf("  a moment later: %s, selected %ld+%ld\n", shown(value(field)).UTF8String, r.location, r.length);
    chord(36, 0);
    for (int i = 0; i < 4; i++) { usleep(500000); on_page("after Return"); }
    printf("  the bar says %s, and the app names %s\n", shown(value(field)).UTF8String, who(get(app, @"AXFocusedUIElement")).UTF8String);
}
static void tabs(void) {
    puts("== tabs");
    NSMutableArray *all = [NSMutableArray array];
    __block void (^walk)(id, int) = ^(id e, int depth) {
        if (depth > 20 || [get(e, @"AXRole") isEqual:@"AXWebArea"]) return;
        if ([get(e, @"AXSubrole") isEqual:@"AXTabButton"]) { [all addObject:e]; return; }
        for (id k in get(e, @"AXChildren") ?: @[]) walk(k, depth + 1);
    };
    walk(get(app, @"AXFocusedWindow"), 0); walk = nil;
    for (id t in all) printf("  %s = %s\n", who(t).UTF8String, shown(get(t, @"AXValue")).UTF8String);
    if (all.count < 2) return;
    on_page("at first");
    printf("  pressing the first says %d\n", AXUIElementPerformAction((__bridge AXUIElementRef)all[0], kAXPressAction));
    for (int i = 0; i < 3; i++) { usleep(300000); on_page("after the press"); printf("    first = %s, second = %s\n", shown(get(all[0], @"AXValue")).UTF8String, shown(get(all[1], @"AXValue")).UTF8String); }
    click_at(all[1]);
    for (int i = 0; i < 3; i++) { usleep(300000); on_page("after a click on the second"); printf("    first = %s, second = %s\n", shown(get(all[0], @"AXValue")).UTF8String, shown(get(all[1], @"AXValue")).UTF8String); }
}
static void pieces(NSString *text, int size) {
    pid_t p; id e = system_focus(&p);
    if (!e || p != pid) { printf("  the keyboard is with %d, not %d\n", p, pid); return; }
    NSString *before = value(e); CFRange r = range(e);
    printf("  %s has %lu characters, ends with %s, caret %ld+%ld\n", who(e).UTF8String, before.length, shown([before substringFromIndex:before.length > 60 ? before.length - 60 : 0]).UTF8String, r.location, r.length);
    NSString *sofar = @"";
    for (NSUInteger i = 0; i < text.length; i += size) {
        NSString *piece = [text substringWithRange:NSMakeRange(i, MIN((NSUInteger)size, text.length - i))];
        double start = ms(), took = 0;
        sofar = [sofar stringByAppendingString:piece];
        NSString *wanted = r.location <= (CFIndex)before.length ? [before stringByReplacingCharactersInRange:NSMakeRange(r.location, r.length) withString:sofar] : @"?";
        type(piece, 1, NO);
        while (ms() - start < 700) { if ([value(e) isEqual:wanted]) { took = ms() - start; break; } usleep(1000); }
        NSString *now = value(e); CFRange c = range(e);
        NSUInteger from = MIN((NSUInteger)MAX(0, r.location), now.length);
        printf("  %-14s %s after %.1f ms, from there on %s, caret %ld+%ld\n", shown(piece).UTF8String, took ? "as expected" : "NOT as expected", took, shown([now substringWithRange:NSMakeRange(from, MIN(90u, now.length - from))]).UTF8String, c.location, c.length);
    }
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
        whose("at first");
        if ([what isEqual:@"page"]) {
            for (NSString *name in @[@"Name", @"Note", @"Story", @"Password"]) for (int keys = 0; keys < 2; keys++) replace(name, [name isEqual:@"Password"] ? @"hunter2 is long" : @"A new text, with \"quotes\" -- ok?", keys);
            items();
            if (argc > 3 && *argv[3]) { address(@(argv[3]), NO); go_to(@"Name"); address([@(argv[3]) stringByAppendingString:@"-again"], YES); tabs(); }
        }
        if ([what isEqual:@"terminal"]) { pieces(@"echo \"Hello there\" -- and some more", 9); chord(36, 0); sleep(1); pieces(@"ls /", 9); }
        if ([what isEqual:@"textedit"]) {
            pieces(@"Hello \"Ada\" -- it's teh end... omw (c) Recieve  this. next", 9); chord(36, 0); usleep(300000);
            pieces(@"a second line with adress and definately", 12);
            puts("== the Open panel"); press_letter('o', kCGEventFlagMaskCommand); sleep(2); whose("with the Open panel"); pid_t p; printf("  macOS names %s of %d\n", who(system_focus(&p)).UTF8String, p);
            printf("  the app names %s in %s\n", who(get(app, @"AXFocusedUIElement")).UTF8String, who(get(app, @"AXFocusedWindow")).UTF8String);
            NSRunningApplication *r = [NSRunningApplication runningApplicationWithProcessIdentifier:p]; printf("  that's %s\n", r.bundleIdentifier.UTF8String);
            chord(53, 0); sleep(1); whose("after Esc");
        }
    }
    return 0;
}
