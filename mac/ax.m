// Accessibility reads for bloodrive. This file makes macOS calls and decides nothing:
// which apps, elements and text may be read is decided in src/.
//
// Structure (role, subrole, children) and content (title, description, value) are
// separate calls, so content of a sensitive element is never requested.
#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
#include <libproc.h>
#include <stdint.h>

enum { MAX_ELEMENTS = 20000 };
enum { BIND_OK = 0, BIND_NO_APP = 1, BIND_NO_WINDOW = 2 };
enum { TEXT_ROLE, TEXT_SUBROLE, TEXT_TITLE, TEXT_DESCRIPTION, TEXT_VALUE, TEXT_APP_ID, TEXT_APP_NAME };
enum { KIND_OK = 0, KIND_UNREADABLE = 1 };

static AXUIElementRef g_app;
static pid_t g_pid;
static NSString *g_app_id, *g_app_name;
static NSMutableArray *g_elements;
// Text of the element read last. Blood copies it out before reading another.
static NSString *g_text[TEXT_VALUE + 1];

int32_t bd_ax_trusted(void) { return AXIsProcessTrusted() ? 1 : 0; }

// Binds the frontmost app, or the app with this pid when pid > 0.
int32_t bd_app_bind(int32_t pid) {
    @autoreleasepool {
        // Spin once so NSWorkspace sees an app switch made during the countdown.
        if (pid <= 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        NSRunningApplication *app = pid > 0
            ? [NSRunningApplication runningApplicationWithProcessIdentifier:pid]
            : NSWorkspace.sharedWorkspace.frontmostApplication;
        if (!app) return BIND_NO_APP;
        if (g_app) CFRelease(g_app);
        g_pid = app.processIdentifier;
        g_app = AXUIElementCreateApplication(g_pid);
        AXUIElementSetMessagingTimeout(g_app, 0.5f);
        g_app_id = app.bundleIdentifier ?: @"";
        g_app_name = app.localizedName ?: @"";
        g_elements = [NSMutableArray array];
        return BIND_OK;
    }
}

// Whether the bound app launched this process, such as a terminal or an editor.
int32_t bd_app_is_ancestor(void) {
    pid_t p = getpid();
    for (int i = 0; i < 64 && p > 1; i++) {
        if (p == g_pid) return 1;
        struct proc_bsdshortinfo info;
        if (proc_pidinfo(p, PROC_PIDT_SHORTBSDINFO, 0, &info, sizeof info) != sizeof info) break;
        p = (pid_t)info.pbsi_ppid;
    }
    return 0;
}

// Binds the app's focused window as element 0. allow_main also accepts the main
// window, for an app that isn't in front.
int32_t bd_window_bind(int32_t allow_main) {
    CFTypeRef window = NULL;
    AXUIElementCopyAttributeValue(g_app, kAXFocusedWindowAttribute, &window);
    if (!window && allow_main) AXUIElementCopyAttributeValue(g_app, kAXMainWindowAttribute, &window);
    if (!window) return BIND_NO_WINDOW;
    [g_elements removeAllObjects];
    [g_elements addObject:(__bridge_transfer id)window];
    return BIND_OK;
}

static BOOL absent(id v) {
    if (!v || v == (id)kCFNull) return YES;
    if (CFGetTypeID((__bridge CFTypeRef)v) != AXValueGetTypeID()) return NO;
    AXError e = kAXErrorFailure;
    return AXValueGetValue((__bridge AXValueRef)v, kAXValueTypeAXError, &e)
        && (e == kAXErrorNoValue || e == kAXErrorAttributeUnsupported);
}

static NSArray *copy_attributes(uint32_t h, NSArray *names) {
    if (h >= g_elements.count) return nil;
    CFArrayRef values = NULL;
    AXError e = AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)g_elements[h],
        (__bridge CFArrayRef)names, 0, &values);
    NSArray *out = (__bridge_transfer NSArray *)values;
    return e == kAXErrorSuccess && out.count == names.count ? out : nil;
}

// Reads role, subrole and children. No content.
int32_t bd_ax_kind(uint32_t h, uint32_t *first, uint32_t *count, uint32_t *dropped) {
    @autoreleasepool {
        g_text[TEXT_ROLE] = g_text[TEXT_SUBROLE] = nil;
        NSArray *v = copy_attributes(h, @[(id)kAXRoleAttribute, (id)kAXSubroleAttribute, (id)kAXChildrenAttribute]);
        // A failed subrole is unreadable, not absent: it could have said "secure".
        if (!v || ![v[0] isKindOfClass:NSString.class]) return KIND_UNREADABLE;
        if (![v[1] isKindOfClass:NSString.class] && !absent(v[1])) return KIND_UNREADABLE;
        g_text[TEXT_ROLE] = v[0];
        g_text[TEXT_SUBROLE] = [v[1] isKindOfClass:NSString.class] ? v[1] : @"";
        *first = (uint32_t)g_elements.count;
        *count = *dropped = 0;
        if ([v[2] isKindOfClass:NSArray.class]) {
            for (id child in (NSArray *)v[2]) {
                if (CFGetTypeID((__bridge CFTypeRef)child) != AXUIElementGetTypeID()) continue;
                if (g_elements.count >= MAX_ELEMENTS) { *dropped += 1; continue; }
                [g_elements addObject:child];
                *count += 1;
            }
        }
        return KIND_OK;
    }
}

// Reads title, description, value and enabled. Returns whether it is enabled.
int32_t bd_ax_content(uint32_t h) {
    @autoreleasepool {
        NSArray *v = copy_attributes(h, @[(id)kAXTitleAttribute, (id)kAXDescriptionAttribute,
            (id)kAXValueAttribute, (id)kAXEnabledAttribute]);
        for (int i = 0; i < 3; i++) {
            id x = v ? v[(NSUInteger)i] : nil;
            g_text[TEXT_TITLE + i] = [x isKindOfClass:NSString.class] ? x
                : [x isKindOfClass:NSNumber.class] ? [x stringValue] : @"";
        }
        id enabled = v ? v[3] : nil;
        return [enabled isKindOfClass:NSNumber.class] ? [enabled boolValue] : 1;
    }
}

// Copies UTF-8 text, cut at a character boundary. Returns the bytes written.
uint64_t bd_text(int32_t which, uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSString *s = which == TEXT_APP_ID ? g_app_id : which == TEXT_APP_NAME ? g_app_name
            : which >= 0 && which <= TEXT_VALUE ? g_text[which] : nil;
        NSUInteger used = 0;
        [s getBytes:out maxLength:cap usedLength:&used encoding:NSUTF8StringEncoding
            options:NSStringEncodingConversionAllowLossy range:NSMakeRange(0, s.length) remainingRange:NULL];
        return used;
    }
}
