// macOS accessibility calls for bloodrive. This file makes calls and decides nothing:
// which elements to read, and what to make of them, is decided in src/.
//
// Elements get a number as they're found. Number 0 is the app. Everything read after
// bd_budget shares one time limit, so a frozen app can't hold us up.
#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
#include <glob.h>
#include <libproc.h>
#include <os/lock.h>

enum { READ_OK = 0, READ_GONE = 1, READ_LATE = 2, READ_BUSY = 3, READ_UNSUPPORTED = 4, READ_FAILED = 5 };
enum { NONE = UINT32_MAX };
enum { FLAG_FRAME = 1, FLAG_DISABLED = 2, FLAG_SELECTED = 4, FLAG_OPEN = 8, FLAG_FOCUSED = 16 };
enum { VALUE_NONE = 0, VALUE_TEXT = 1, VALUE_NUMBER = 2 };

// What bd_read reports besides text. Matches `Facts` in src/mac.blood.
typedef struct {
    double x, y, width, height;
    uint32_t flags;
    uint32_t characters;
    uint32_t parent;  // the number of the element around it, if we have that one
    uint32_t level;   // how deep a row is in an outline
    // Where each text ends in the buffer: role, subrole, title, description, placeholder, help.
    uint32_t end_role, end_subrole, end_title, end_description, end_placeholder, end_help;
} BDFacts;

static NSMutableArray *g_elements;
static CFMutableDictionaryRef g_numbers;  // element to number
static id g_focused;
static double g_deadline;
static NSMutableArray<NSArray *> *g_turned_on;  // the app, the attribute, and when
static os_unfair_lock g_turning = OS_UNFAIR_LOCK_INIT;
static NSMutableArray *g_stops;  // keeps the signal handlers alive

static double now_ms(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }

// The element, allowed to take whatever time is left. NULL when there's none.
static AXUIElementRef ready(uint32_t h) {
    double left = g_deadline - now_ms();
    if (h >= g_elements.count || left <= 0) return NULL;
    AXUIElementRef e = (__bridge AXUIElementRef)g_elements[h];
    // A timeout belongs to one element. It isn't passed on to its children.
    AXUIElementSetMessagingTimeout(e, (float)MAX(left / 1000, 0.001));
    return e;
}

static int32_t status(AXError e) {
    if (e == kAXErrorSuccess) return READ_OK;
    if (now_ms() >= g_deadline) return READ_LATE;
    switch (e) {
        case kAXErrorInvalidUIElement: return READ_GONE;
        // A web page answers this while it's still being prepared.
        case kAXErrorCannotComplete: return READ_BUSY;
        case kAXErrorAttributeUnsupported:
        case kAXErrorParameterizedAttributeUnsupported: return READ_UNSUPPORTED;
        default: return READ_FAILED;
    }
}

static BOOL is_element(id v) { return v && CFGetTypeID((__bridge CFTypeRef)v) == AXUIElementGetTypeID(); }

static uint32_t number_of(id element) {
    const void *h = NULL;
    if (!is_element(element) || !CFDictionaryGetValueIfPresent(g_numbers, (__bridge CFTypeRef)element, &h)) return NONE;
    return (uint32_t)(uintptr_t)h;
}

// Gives an element a number. One that already has a number keeps it.
static uint32_t keep(id element) {
    uint32_t h = number_of(element);
    if (h != NONE) return h;
    h = (uint32_t)g_elements.count;
    [g_elements addObject:element];
    CFDictionarySetValue(g_numbers, (__bridge CFTypeRef)element, (void *)(uintptr_t)h);
    return h;
}

// Appends text as UTF-8, cut at a character boundary. Returns where it ends.
static uint32_t put(id text, uint8_t *out, size_t cap, uint32_t from, size_t most) {
    if (![text isKindOfClass:NSString.class]) return from;
    NSString *s = text;
    NSUInteger used = 0;
    [s getBytes:out + from maxLength:MIN(most, cap - from) usedLength:&used encoding:NSUTF8StringEncoding
        options:NSStringEncodingConversionAllowLossy range:NSMakeRange(0, s.length) remainingRange:NULL];
    return from + (uint32_t)used;
}

static id copy(AXUIElementRef e, const char *name, AXError *error) {
    CFTypeRef v = NULL;
    *error = AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)@(name), &v);
    return CFBridgingRelease(v);
}

static id get(uint32_t h, const char *name) {
    AXUIElementRef e = ready(h);
    AXError error;
    return e ? copy(e, name, &error) : nil;
}

int32_t bd_trusted(void) { return AXIsProcessTrusted() ? 1 : 0; }

int32_t bd_front(void) {
    @autoreleasepool {
        // Spin once, so NSWorkspace notices an app switch made while we waited.
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    }
}

// Binds an app as element 0. Writes its name, and when its process started, which tells
// it apart from a later process with the same id. Returns the length of the name.
uint32_t bd_app(int32_t pid, uint64_t *started, uint8_t *name, size_t cap) {
    @autoreleasepool {
        struct proc_bsdinfo info;
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) != sizeof info) return 0;
        // While other apps start and quit, macOS's list of apps can miss one that's running.
        // So the process decides whether there's an app, and the list only has the nicer name.
        NSString *title = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].localizedName;
        if (!title.length) title = @(info.pbi_name);
        *started = info.pbi_start_tvsec * 1000000 + info.pbi_start_tvusec;
        if (!g_numbers) g_numbers = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, NULL);
        g_elements = [NSMutableArray arrayWithObject:CFBridgingRelease(AXUIElementCreateApplication(pid))];
        return put(title.length ? title : @"Unnamed app", name, cap, 0, cap);
    }
}

// Whether the app comes with a file matching this pattern, which starts from the folder
// its program is in.
int32_t bd_has(int32_t pid, const char *pattern) {
    @autoreleasepool {
        char program[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(pid, program, sizeof program) <= 0) return 0;
        NSString *folder = [@(program) stringByDeletingLastPathComponent];
        glob_t found;
        if (glob([folder stringByAppendingFormat:@"/%s", pattern].fileSystemRepresentation, 0, NULL, &found) != 0) return 0;
        globfree(&found);
        return 1;
    }
}

// Starts a new time limit and forgets every element but the app.
void bd_budget(double ms) {
    @autoreleasepool {
        if (g_elements.count > 1) [g_elements removeObjectsInRange:NSMakeRange(1, g_elements.count - 1)];
        CFDictionaryRemoveAllValues(g_numbers);
        CFDictionarySetValue(g_numbers, (__bridge CFTypeRef)g_elements[0], 0);
        g_deadline = now_ms() + ms;
        g_focused = get(0, "AXFocusedUIElement");
    }
}

int32_t bd_late(void) { return now_ms() >= g_deadline; }

// Turns everything back off that bd_turn_on turned on.
void bd_restore(void) {
    @autoreleasepool {
        os_unfair_lock_lock(&g_turning);
        for (NSArray *t in g_turned_on) {
            AXUIElementRef app = (__bridge AXUIElementRef)t[0];
            AXUIElementSetMessagingTimeout(app, 0.5);
            AXUIElementSetAttributeValue(app, (__bridge CFStringRef)t[1], kCFBooleanFalse);
        }
        [g_turned_on removeAllObjects];
        os_unfair_lock_unlock(&g_turning);
    }
}

// Being stopped early, as with Ctrl-C or a closed terminal, mustn't leave another app changed.
static void restore_when_stopped(int stop) {
    signal(stop, SIG_IGN);
    dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)stop, 0,
        dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    dispatch_source_set_event_handler(s, ^{
        bd_restore();
        _exit(128 + stop);
    });
    dispatch_resume(s);
    if (!g_stops) g_stops = [NSMutableArray array];
    [g_stops addObject:s];
}

// Turns on something the app does only when asked, and returns how many milliseconds ago
// that was. -1 if the app has no such thing.
double bd_turn_on(const char *name) {
    @autoreleasepool {
        AXUIElementRef app = ready(0);
        if (!app) return -1;
        for (NSArray *t in g_turned_on) {
            if ([t[0] isEqual:g_elements[0]] && [t[1] isEqual:@(name)]) return now_ms() - [t[2] doubleValue];
        }
        AXError error;
        // Someone else turned it on, so it isn't ours to turn off.
        if ([copy(app, name, &error) isEqual:@YES]) return INFINITY;
        if (!g_turned_on) {
            g_turned_on = [NSMutableArray array];
            restore_when_stopped(SIGHUP);
            restore_when_stopped(SIGINT);
            restore_when_stopped(SIGPIPE);
            restore_when_stopped(SIGTERM);
        }
        os_unfair_lock_lock(&g_turning);
        error = AXUIElementSetAttributeValue(app, (__bridge CFStringRef)@(name), kCFBooleanTrue);
        // Chrome says this failed even when it worked, so only one answer means no.
        BOOL known = error != kAXErrorAttributeUnsupported;
        if (known) [g_turned_on addObject:@[g_elements[0], @(name), @(now_ms())]];
        os_unfair_lock_unlock(&g_turning);
        return known ? 0 : -1;
    }
}

// One element held in an attribute, such as an app's focused window.
uint32_t bd_get(uint32_t h, const char *name) {
    @autoreleasepool {
        id v = get(h, name);
        return is_element(v) ? keep(v) : NONE;
    }
}

int32_t bd_number(uint32_t h, const char *name, double *out) {
    @autoreleasepool {
        id v = get(h, name);
        if (![v isKindOfClass:NSNumber.class]) return 0;
        *out = [v doubleValue];
        return 1;
    }
}

// Whether an element lists an attribute as its own. Web pages also answer for ones they don't.
int32_t bd_offers(uint32_t h, const char *name) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        CFArrayRef names = NULL;
        if (!e || AXUIElementCopyAttributeNames(e, &names) != kAXErrorSuccess) return 0;
        return [(NSArray *)CFBridgingRelease(names) containsObject:@(name)];
    }
}

// How many elements an attribute holds, without copying them.
uint64_t bd_count(uint32_t h, const char *name) {
    AXUIElementRef e = ready(h);
    CFIndex n = 0;
    if (!e || AXUIElementGetAttributeValueCount(e, (__bridge CFStringRef)@(name), &n) != kAXErrorSuccess) return 0;
    return (uint64_t)n;
}

// Writes the numbers of the elements that were found. Returns how many.
static uint32_t keep_all(NSArray *found, uint32_t *out, size_t most) {
    uint32_t n = 0;
    for (id e in found) if (is_element(e) && n < most) out[n++] = keep(e);
    return n;
}

// At most `most` elements of a list, such as an element's children, from place `from` on.
int32_t bd_list(uint32_t h, const char *name, uint64_t from, uint32_t *out, size_t most, uint32_t *count) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        CFArrayRef found = NULL;
        AXError error = AXUIElementCopyAttributeValues(e, (__bridge CFStringRef)@(name), (CFIndex)from, (CFIndex)most, &found);
        *count = keep_all(CFBridgingRelease(found), out, most);
        // Having no list, or an empty one, is an answer.
        if (error == kAXErrorNoValue || error == kAXErrorAttributeUnsupported || error == kAXErrorIllegalArgument) return READ_OK;
        return status(error);
    }
}

// Asks a web page for at most `most` of its visible elements, in reading order. Safari,
// Chromium and Firefox answer this for VoiceOver.
int32_t bd_search(uint32_t h, uint32_t *out, size_t most, uint32_t *count) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        NSDictionary *query = @{
            @"AXSearchKey": @"AXAnyTypeSearchKey",
            @"AXDirection": @"AXDirectionNext",
            @"AXResultsLimit": @(most),
            @"AXImmediateDescendantsOnly": @NO,
            @"AXVisibleOnly": @YES,
        };
        CFTypeRef found = NULL;
        AXError error = AXUIElementCopyParameterizedAttributeValue(e, CFSTR("AXUIElementsForSearchPredicate"),
            (__bridge CFTypeRef)query, &found);
        id list = CFBridgingRelease(found);
        *count = keep_all([list isKindOfClass:NSArray.class] ? list : nil, out, most);
        return status(error);
    }
}

// What an element is and what it's called. Its value is a separate call, because only
// some elements have one and it can be very long.
int32_t bd_read(uint32_t h, BDFacts *out, uint8_t *text, size_t cap) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        NSArray *names = @[@"AXRole", @"AXSubrole", @"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXHelp",
            @"AXFrame", @"AXEnabled", @"AXSelected", @"AXExpanded", @"AXNumberOfCharacters", @"AXParent", @"AXDisclosureLevel"];
        CFArrayRef found = NULL;
        AXError error = AXUIElementCopyMultipleAttributeValues(e, (__bridge CFArrayRef)names, 0, &found);
        NSArray *v = CFBridgingRelease(found);
        if (error != kAXErrorSuccess) return status(error);
        if (v.count != names.count || ![v[0] isKindOfClass:NSString.class]) return READ_FAILED;

        *out = (BDFacts){0};
        size_t most = cap / 6;
        out->end_role = put(v[0], text, cap, 0, most);
        out->end_subrole = put(v[1], text, cap, out->end_role, most);
        out->end_title = put(v[2], text, cap, out->end_subrole, most);
        out->end_description = put(v[3], text, cap, out->end_title, most);
        out->end_placeholder = put(v[4], text, cap, out->end_description, most);
        out->end_help = put(v[5], text, cap, out->end_placeholder, most);

        CGRect frame;
        if (CFGetTypeID((__bridge CFTypeRef)v[6]) == AXValueGetTypeID()
            && AXValueGetValue((__bridge AXValueRef)v[6], kAXValueTypeCGRect, &frame)) {
            out->flags |= FLAG_FRAME;
            out->x = frame.origin.x;
            out->y = frame.origin.y;
            out->width = frame.size.width;
            out->height = frame.size.height;
        }
        if ([v[7] isEqual:@NO]) out->flags |= FLAG_DISABLED;
        if ([v[8] isEqual:@YES]) out->flags |= FLAG_SELECTED;
        if ([v[9] isEqual:@YES]) out->flags |= FLAG_OPEN;
        // Table cells all claim AXFocused. What the app itself names is right.
        if (g_focused && CFEqual(e, (__bridge CFTypeRef)g_focused)) out->flags |= FLAG_FOCUSED;
        if ([v[10] isKindOfClass:NSNumber.class]) out->characters = (uint32_t)MIN([v[10] unsignedLongLongValue], UINT32_MAX);
        out->parent = number_of(v[11]);
        if ([v[12] isKindOfClass:NSNumber.class]) out->level = (uint32_t)MAX([v[12] intValue], 0);
        return READ_OK;
    }
}

// An element's value. `spoken` is where the value ends and macOS's spoken version of it
// begins, and `end` is where that ends.
int32_t bd_value(uint32_t h, double *number, uint8_t *text, size_t cap, uint32_t *spoken, uint32_t *end) {
    @autoreleasepool {
        *spoken = *end = 0;
        AXUIElementRef e = ready(h);
        if (!e) return VALUE_NONE;
        CFArrayRef found = NULL;
        AXUIElementCopyMultipleAttributeValues(e, (__bridge CFArrayRef)@[@"AXValue", @"AXValueDescription"], 0, &found);
        NSArray *v = CFBridgingRelease(found);
        if (v.count != 2) return VALUE_NONE;
        id value = v[0];
        if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
        if ([value isKindOfClass:NSDate.class]) {
            NSDateFormatter *local = [NSDateFormatter new];
            local.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            local.dateFormat = @"yyyy-MM-dd HH:mm";
            value = [local stringFromDate:value];
        }
        if ([value isKindOfClass:NSNumber.class]) {
            *number = [value doubleValue];
            return VALUE_NUMBER;
        }
        // Having no value isn't the same as having an empty one.
        if (![value isKindOfClass:NSString.class]) return VALUE_NONE;
        *spoken = put(value, text, cap, 0, cap / 2);
        *end = put(v[1], text, cap, *spoken, cap / 2);
        return VALUE_TEXT;
    }
}

// Which characters of a text box are on screen.
int32_t bd_visible(uint32_t h, uint64_t *from, uint64_t *count) {
    @autoreleasepool {
        id v = get(h, "AXVisibleCharacterRange");
        CFRange range;
        if (!v || CFGetTypeID((__bridge CFTypeRef)v) != AXValueGetTypeID()
            || !AXValueGetValue((__bridge AXValueRef)v, kAXValueTypeCFRange, &range)
            || range.location < 0 || range.length < 0) return 0;
        *from = (uint64_t)range.location;
        *count = (uint64_t)range.length;
        return 1;
    }
}

// Part of a text box's text, without copying the rest. Returns its length.
uint32_t bd_text(uint32_t h, uint64_t from, uint64_t count, uint8_t *text, size_t cap) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return 0;
        CFRange range = CFRangeMake((CFIndex)from, (CFIndex)count);
        id wanted = CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &range));
        CFTypeRef part = NULL;
        AXUIElementCopyParameterizedAttributeValue(e, kAXStringForRangeParameterizedAttribute, (__bridge CFTypeRef)wanted, &part);
        return put(CFBridgingRelease(part), text, cap, 0, cap);
    }
}
