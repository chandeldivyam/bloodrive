// macOS accessibility calls for bloodrive. This file makes calls and decides nothing:
// which elements to read, and what to make of them, is decided in src/.
//
// Elements get a number as they're found, and keep it for as long as we run. Number 0 is the
// app that's being read. Everything read after bd_budget shares one time limit, so a frozen
// app can't hold us up.
#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
#include <glob.h>
#include <libproc.h>
#include <os/lock.h>

// How a question went. Matches `check` in src/mac.blood. READ_NOTHING is an answer too: the
// element has no such thing.
enum { READ_OK = 0, READ_GONE = 1, READ_LATE = 2, READ_BUSY = 3, READ_UNSUPPORTED = 4, READ_FAILED = 5, READ_NOTHING = 6 };
enum { NONE = UINT32_MAX };
enum { FLAG_FRAME = 1, FLAG_DISABLED = 2, FLAG_SELECTED = 4, FLAG_OPEN = 8, FLAG_CLOSED = 16, FLAG_LENGTH = 32, FLAG_WRITABLE = 64 };
enum { VALUE_TEXT = 0, VALUE_NUMBER = 1 };

// What bd_read reports besides text. Matches `Facts` in src/mac.blood.
typedef struct {
    double x, y, width, height;
    uint32_t flags;
    uint32_t characters;  // how long its text is, if FLAG_LENGTH is set
    uint32_t parent;  // the number of the element around it, if we have that one
    uint32_t level;   // how deep a row is in an outline
    // Where each text ends in the buffer: role, subrole, title, description, placeholder, help.
    uint32_t end_role, end_subrole, end_title, end_description, end_placeholder, end_help;
} BDFacts;

// A window on screen. Matches `Window` in src/mac.blood.
typedef struct {
    double x, y, width, height;
    double alpha;  // from 1, which is opaque, to 0
    uint32_t number;
    int32_t layer;
} BDWindow;

// Something we turned on in another app.
@interface Switch : NSObject {
    @public id app;
    NSString *name;
    double when;
    pid_t pid;
    uint64_t started;
}
@end
@implementation Switch
@end

static NSMutableArray *g_elements;
static CFMutableDictionaryRef g_numbers;  // element to number
static pid_t g_pid;                       // the app that's being read
static NSMutableDictionary<NSNumber *, NSNumber *> *g_started;  // when the process of each app we've read began
static double g_deadline;
static NSMutableArray<Switch *> *g_switches;  // guarded by g_switching
static os_unfair_lock g_switching = OS_UNFAIR_LOCK_INIT;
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

// Whether the element simply has no such thing. AppKit answers "failure" when an app's own
// code returns nothing.
static BOOL is_none(AXError e) {
    return e == kAXErrorNoValue || e == kAXErrorAttributeUnsupported || e == kAXErrorFailure;
}

// When several attributes are read at once, an error stands in place of each missing one.
static AXError error_in(id v) {
    AXError e = kAXErrorSuccess;
    if (CFGetTypeID((__bridge CFTypeRef)v) == AXValueGetTypeID()) AXValueGetValue((__bridge AXValueRef)v, kAXValueTypeAXError, &e);
    return e;
}

static BOOL is_element(id v) { return v && CFGetTypeID((__bridge CFTypeRef)v) == AXUIElementGetTypeID(); }

// The element with this number, for hands.m.
id bd_element(uint32_t h) { return h < g_elements.count ? g_elements[h] : nil; }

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

static id copy(AXUIElementRef e, NSString *name, AXError *error) {
    CFTypeRef v = NULL;
    *error = AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)name, &v);
    return CFBridgingRelease(v);
}

// Reads one attribute. Anything but READ_OK means there's no value.
static int32_t get(uint32_t h, const char *name, id *value) {
    AXUIElementRef e = ready(h);
    if (!e) return READ_LATE;
    AXError error;
    *value = copy(e, @(name), &error);
    if (is_none(error) || (error == kAXErrorSuccess && !*value)) return READ_NOTHING;
    return status(error);
}

// When the process began, in microseconds. 0 if that can't be told, and then `errno` says
// whether that's because there's no such process.
static uint64_t started_at(pid_t pid, struct proc_bsdinfo *info) {
    errno = 0;
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, info, sizeof *info) != sizeof *info) return 0;
    return info->pbi_start_tvsec * 1000000 + info->pbi_start_tvusec;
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
        *started = started_at(pid, &info);
        if (!*started) return 0;
        // While other apps start and quit, macOS's list of apps can miss one that's running.
        // So the process decides whether there's an app, and the list only has the nicer name.
        NSString *title = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].localizedName;
        if (!title.length) title = @(info.pbi_name);
        if (!g_elements) {
            g_elements = [NSMutableArray array];
            g_numbers = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, NULL);
            g_started = [NSMutableDictionary dictionary];
        }
        NSNumber *before = g_started[@(pid)];
        BOOL other = before && before.unsignedLongLongValue != *started;
        // Its elements could pass for those of an earlier process with the same id. So from
        // here on, everything gets a new number.
        if (other) CFDictionaryRemoveAllValues(g_numbers);
        g_started[@(pid)] = @(*started);
        if (pid != g_pid || other) {
            if (g_elements.count) CFDictionaryRemoveValue(g_numbers, (__bridge CFTypeRef)g_elements[0]);
            g_elements[0] = CFBridgingRelease(AXUIElementCreateApplication(pid));
            CFDictionarySetValue(g_numbers, (__bridge CFTypeRef)g_elements[0], 0);
            g_pid = pid;
        }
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

// Whether the app is a browser, which means that macOS can open web pages with it.
int32_t bd_browses(int32_t pid) {
    @autoreleasepool {
        NSURL *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleURL;
        NSArray *kinds = app ? [NSBundle bundleWithURL:app].infoDictionary[@"CFBundleURLTypes"] : nil;
        if (![kinds isKindOfClass:NSArray.class]) return 0;
        for (NSDictionary *kind in kinds) {
            NSArray *schemes = [kind isKindOfClass:NSDictionary.class] ? kind[@"CFBundleURLSchemes"] : nil;
            if ([schemes isKindOfClass:NSArray.class] && [schemes containsObject:@"https"]) return 1;
        }
        return 0;
    }
}

// Starts a new time limit.
void bd_budget(double ms) { g_deadline = now_ms() + ms; }

int32_t bd_late(void) { return now_ms() >= g_deadline; }

// Flips a switch in an app.
static AXError flip(id app, NSString *name, BOOL on) {
    AXUIElementRef e = (__bridge AXUIElementRef)app;
    AXUIElementSetMessagingTimeout(e, 0.5);
    return AXUIElementSetAttributeValue(e, (__bridge CFStringRef)name, on ? kCFBooleanTrue : kCFBooleanFalse);
}

// Turns a switch off, and tells whether it's certain to be off.
static BOOL is_off(Switch *s) {
    struct proc_bsdinfo info;
    uint64_t started = started_at(s->pid, &info);
    // An app that has quit since then has nothing left to turn off.
    if (started ? started != s->started : errno == ESRCH) return YES;
    // Electron always reads as off, so it also has to say that it did it. Chrome says that
    // it can't, does it anyway, and reads as it is.
    AXError error = flip(s->app, s->name, NO);
    if (error != kAXErrorSuccess && error != kAXErrorNotImplemented) return NO;
    return [copy((__bridge AXUIElementRef)s->app, s->name, &error) isEqual:@NO];
}

// Turns everything back off that we turned on. Writes the pids of the apps that don't
// confirm it, at most `most`, and returns how many there are. Needs g_switching.
static uint32_t turn_off(int32_t *unsure, size_t most) {
    uint32_t n = 0;
    for (Switch *s in g_switches) {
        BOOL off = NO;
        for (int tries = 0; tries < 3 && !off; tries++) {
            if (tries) usleep(100000);
            off = is_off(s);
        }
        if (off) continue;
        if (n < most) unsure[n] = s->pid;
        n++;
    }
    [g_switches removeAllObjects];
    return n;
}

uint32_t bd_restore(int32_t *unsure, size_t most) {
    @autoreleasepool {
        os_unfair_lock_lock(&g_switching);
        uint32_t n = turn_off(unsure, most);
        os_unfair_lock_unlock(&g_switching);
        return n;
    }
}

// Being stopped early, as with Ctrl-C or a closed terminal, mustn't leave another app changed.
static void restore_when_stopped(int stop) {
    signal(stop, SIG_IGN);
    dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)stop, 0,
        dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    dispatch_source_set_event_handler(s, ^{
        // Never unlocked, so nothing gets turned on again before we're gone.
        os_unfair_lock_lock(&g_switching);
        if (turn_off(NULL, 0)) dprintf(STDERR_FILENO, "An app may still be in screen reader mode. Restarting it puts that right.\n");
        _exit(128 + stop);
    });
    dispatch_resume(s);
    if (!g_stops) g_stops = [NSMutableArray array];
    [g_stops addObject:s];
}

static double turn_on(NSString *name) {
    for (Switch *s in g_switches) {
        if ([s->app isEqual:g_elements[0]] && [s->name isEqual:name]) return now_ms() - s->when;
    }
    AXUIElementRef app = (__bridge AXUIElementRef)g_elements[0];
    AXUIElementSetMessagingTimeout(app, 0.5);
    AXError error;
    id is_on = copy(app, name, &error);
    if (is_none(error)) return -1;
    // Someone else turned it on, so it isn't ours to turn off.
    if ([is_on isEqual:@YES]) return INFINITY;
    // Without knowing how it was, we couldn't put it back.
    if (![is_on isEqual:@NO]) return -2;
    Switch *s = [Switch new];
    struct proc_bsdinfo info;
    s->app = g_elements[0];
    s->name = name;
    s->when = now_ms();
    AXUIElementGetPid(app, &s->pid);
    s->started = started_at(s->pid, &info);
    if (!s->started) return -2;
    if (!g_switches) {
        g_switches = [NSMutableArray array];
        for (NSNumber *stop in @[@SIGHUP, @SIGINT, @SIGPIPE, @SIGTERM]) restore_when_stopped(stop.intValue);
    }
    // Noted first: whatever the app answers, it may be on.
    [g_switches addObject:s];
    flip(s->app, name, YES);
    return 0;
}

// Turns on something the app does only when asked, and returns how many milliseconds ago
// that was. -1 if the app has no such thing, and -2 if it didn't answer.
double bd_turn_on(const char *name) {
    @autoreleasepool {
        os_unfair_lock_lock(&g_switching);
        double ago = turn_on(@(name));
        os_unfair_lock_unlock(&g_switching);
        return ago;
    }
}

// What has the keyboard, and which app that's in. macOS knows this for all apps together, and answers
// once we've asked it for windows.
int32_t bd_keyboard(int32_t *pid, uint32_t *out) {
    static AXUIElementRef all;
    @autoreleasepool {
        if (!all) all = AXUIElementCreateSystemWide();
        AXError error;
        id e = copy(all, @"AXFocusedUIElement", &error);
        if (is_none(error) || (error == kAXErrorSuccess && !is_element(e))) return READ_NOTHING;
        if (error != kAXErrorSuccess) return status(error);
        if (AXUIElementGetPid((__bridge AXUIElementRef)e, pid) != kAXErrorSuccess) return READ_GONE;
        *out = keep(e);
        return READ_OK;
    }
}

// Whether we run inside this app, such as in its terminal.
int32_t bd_holds_us(int32_t pid) {
    struct proc_bsdshortinfo info;
    for (pid_t p = getppid(); p > 1; p = (pid_t)info.pbsi_ppid) {
        if (p == pid) return 1;
        if (proc_pidinfo(p, PROC_PIDT_SHORTBSDINFO, 0, &info, sizeof info) != sizeof info) return 0;
    }
    return 0;
}

// One element held in an attribute, such as an app's focused window.
int32_t bd_get(uint32_t h, const char *name, uint32_t *out) {
    @autoreleasepool {
        id v;
        int32_t code = get(h, name, &v);
        if (code != READ_OK) return code;
        if (!is_element(v)) return READ_NOTHING;
        *out = keep(v);
        return READ_OK;
    }
}

int32_t bd_number(uint32_t h, const char *name, double *out) {
    @autoreleasepool {
        id v;
        int32_t code = get(h, name, &v);
        if (code != READ_OK) return code;
        if (![v isKindOfClass:NSNumber.class]) return READ_NOTHING;
        *out = [v doubleValue];
        return READ_OK;
    }
}

// Whether an element lists an attribute as its own. Web pages also answer for ones they
// don't. READ_NOTHING means it doesn't.
int32_t bd_offers(uint32_t h, const char *name) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        CFArrayRef names = NULL;
        AXError error = AXUIElementCopyAttributeNames(e, &names);
        NSArray *all = CFBridgingRelease(names);
        if (error != kAXErrorSuccess) return status(error);
        return [all containsObject:@(name)] ? READ_OK : READ_NOTHING;
    }
}

// Whether an element offers an action, such as being pressed. READ_NOTHING means it doesn't.
int32_t bd_can(uint32_t h, const char *action) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        CFArrayRef names = NULL;
        AXError error = AXUIElementCopyActionNames(e, &names);
        NSArray *all = CFBridgingRelease(names);
        if (is_none(error)) return READ_NOTHING;
        if (error != kAXErrorSuccess) return status(error);
        return [all containsObject:@(action)] ? READ_OK : READ_NOTHING;
    }
}

// Whether others may change an attribute of an element. READ_NOTHING means they can't.
int32_t bd_settable(uint32_t h, const char *name) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        Boolean can = false;
        AXError error = AXUIElementIsAttributeSettable(e, (__bridge CFStringRef)@(name), &can);
        if (is_none(error) || (error == kAXErrorSuccess && !can)) return READ_NOTHING;
        return status(error);
    }
}

// The element at a place on the screen, as far as this app is concerned.
int32_t bd_at(double x, double y, uint32_t *out) {
    @autoreleasepool {
        AXUIElementRef app = ready(0);
        if (!app) return READ_LATE;
        AXUIElementRef found = NULL;
        AXError error = AXUIElementCopyElementAtPosition(app, (float)x, (float)y, &found);
        id e = CFBridgingRelease(found);
        if (is_none(error) || (error == kAXErrorSuccess && !e)) return READ_NOTHING;
        if (error == kAXErrorSuccess) *out = keep(e);
        return status(error);
    }
}

// What macOS says about some windows, by their number.
static NSDictionary<NSNumber *, NSDictionary *> *describe_windows(NSArray<NSNumber *> *numbers) {
    CFMutableArrayRef wanted = CFArrayCreateMutable(NULL, 0, NULL);
    for (NSNumber *n in numbers) CFArrayAppendValue(wanted, (void *)(uintptr_t)n.unsignedIntValue);
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSDictionary *w in CFBridgingRelease(CGWindowListCreateDescriptionFromArray(wanted))) out[w[(__bridge id)kCGWindowNumber]] = w;
    CFRelease(wanted);
    return out;
}

// The app's windows that are on screen, from front to back. Returns how many there are.
uint32_t bd_windows(BDWindow *out, size_t most) {
    // Which app each window belongs to. Asking about all of them every time takes long.
    static NSDictionary<NSNumber *, NSNumber *> *owners;
    @autoreleasepool {
        CFArrayRef shown = CGWindowListCreate(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
        NSMutableArray<NSNumber *> *all = [NSMutableArray array], *ask = [NSMutableArray array];
        for (CFIndex i = 0; shown && i < CFArrayGetCount(shown); i++) [all addObject:@((uint32_t)(uintptr_t)CFArrayGetValueAtIndex(shown, i))];
        if (shown) CFRelease(shown);
        for (NSNumber *n in all) if (!owners[n] || owners[n].intValue == g_pid) [ask addObject:n];
        NSDictionary *about = describe_windows(ask);
        NSMutableDictionary *now = [NSMutableDictionary dictionary];
        uint32_t count = 0;
        for (NSNumber *n in all) {
            NSDictionary *w = about[n];
            NSNumber *owner = w[(__bridge id)kCGWindowOwnerPID] ?: owners[n];
            if (owner) now[n] = owner;
            if (!w || owner.intValue != g_pid || count >= most) continue;
            CGRect at = CGRectZero;
            CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)w[(__bridge id)kCGWindowBounds], &at);
            out[count++] = (BDWindow){ at.origin.x, at.origin.y, at.size.width, at.size.height,
                [w[(__bridge id)kCGWindowAlpha] doubleValue], n.unsignedIntValue, [w[(__bridge id)kCGWindowLayer] intValue] };
        }
        owners = now;
        return count;
    }
}

// The last thing of a certain kind directly inside an element.
int32_t bd_last(uint32_t h, const char *role, uint32_t *out) {
    @autoreleasepool {
        id children;
        int32_t code = get(h, "AXChildren", &children);
        if (code != READ_OK) return code;
        if (![children isKindOfClass:NSArray.class]) return READ_NOTHING;
        for (id e in [children reverseObjectEnumerator]) {
            if (!is_element(e)) continue;
            uint32_t child = keep(e);
            id kind;
            code = get(child, "AXRole", &kind);
            if (code != READ_OK && code != READ_NOTHING && code != READ_GONE) return code;
            if (code != READ_OK || ![kind isEqual:@(role)]) continue;
            *out = child;
            return READ_OK;
        }
        return READ_NOTHING;
    }
}

// How many elements an attribute holds, without copying them.
int32_t bd_count(uint32_t h, const char *name, uint64_t *out) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        CFIndex n = 0;
        AXError error = AXUIElementGetAttributeValueCount(e, (__bridge CFStringRef)@(name), &n);
        *out = error == kAXErrorSuccess ? (uint64_t)n : 0;
        return is_none(error) ? READ_OK : status(error);
    }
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

// Whether someone can write anywhere in a page, as in a new message in Mail. A page whose body can be
// edited says that, too, but then there's a text box right inside it.
static int32_t is_writable(AXUIElementRef page, BOOL *out) {
    Boolean can = false;
    AXError error = AXUIElementIsAttributeSettable(page, kAXValueAttribute, &can);
    if (error != kAXErrorSuccess || !can) return is_none(error) || error == kAXErrorSuccess ? READ_OK : status(error);
    CFArrayRef first = NULL;
    error = AXUIElementCopyAttributeValues(page, kAXChildrenAttribute, 0, 1, &first);
    NSArray *inside = CFBridgingRelease(first);
    CFTypeRef role = NULL;
    if (error == kAXErrorSuccess && inside.count) error = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)inside[0], kAXRoleAttribute, &role);
    *out = ![CFBridgingRelease(role) isEqual:@"AXTextArea"];
    return is_none(error) || error == kAXErrorSuccess ? READ_OK : status(error);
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
        // One part that didn't answer could be the name, or whether it's ticked. So then the
        // element as a whole hasn't been read.
        for (id part in v) {
            error = error_in(part);
            if (error != kAXErrorSuccess && !is_none(error)) return status(error);
        }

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
        if ([v[9] isEqual:@NO]) out->flags |= FLAG_CLOSED;
        if ([v[10] isKindOfClass:NSNumber.class]) {
            out->flags |= FLAG_LENGTH;
            out->characters = (uint32_t)MIN([v[10] unsignedLongLongValue], UINT32_MAX);
        }
        out->parent = number_of(v[11]);
        if ([v[12] isKindOfClass:NSNumber.class]) out->level = (uint32_t)MAX([v[12] intValue], 0);
        if ([v[0] isEqual:@"AXWebArea"]) {
            BOOL writable = NO;
            int32_t code = is_writable(e, &writable);
            if (code != READ_OK) return code;
            if (writable) out->flags |= FLAG_WRITABLE;
        }
        return READ_OK;
    }
}

// All that's written in a page. Its value says nothing of that.
static int32_t page_text(AXUIElementRef e, id *out) {
    CFTypeRef all = NULL, text = NULL;
    AXError error = AXUIElementCopyParameterizedAttributeValue(e, CFSTR("AXTextMarkerRangeForUIElement"), e, &all);
    id range = CFBridgingRelease(all);
    if (error == kAXErrorSuccess) error = AXUIElementCopyParameterizedAttributeValue(e, CFSTR("AXStringForTextMarkerRange"), (__bridge CFTypeRef)range, &text);
    *out = CFBridgingRelease(text);
    return status(error);
}

// An element's value, and whether it's text or a number. `spoken` is where the text ends and
// macOS's spoken version of it begins, and `end` is where that ends.
int32_t bd_value(uint32_t h, uint32_t *kind, double *number, uint8_t *text, size_t cap, uint32_t *spoken, uint32_t *end) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        CFArrayRef found = NULL;
        AXError error = AXUIElementCopyMultipleAttributeValues(e,
            (__bridge CFArrayRef)@[@"AXValue", @"AXValueDescription", @"AXRole"], 0, &found);
        NSArray *v = CFBridgingRelease(found);
        if (error != kAXErrorSuccess) return status(error);
        if (v.count != 3) return READ_FAILED;
        id value = v[0];
        if ([v[2] isEqual:@"AXWebArea"]) {
            int32_t code = page_text(e, &value);
            if (code != READ_OK) return code;
        }
        error = error_in(value);
        // Having no value isn't the same as having an empty one.
        if (error != kAXErrorSuccess) return is_none(error) ? READ_NOTHING : status(error);
        if ([value isKindOfClass:NSAttributedString.class]) value = [value string];
        if ([value isKindOfClass:NSDate.class]) {
            NSDateFormatter *local = [NSDateFormatter new];
            local.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            local.dateFormat = @"yyyy-MM-dd HH:mm";
            value = [local stringFromDate:value];
        }
        if ([value isKindOfClass:NSNumber.class]) {
            *kind = VALUE_NUMBER;
            *number = [value doubleValue];
            return READ_OK;
        }
        if (![value isKindOfClass:NSString.class]) return READ_NOTHING;
        *kind = VALUE_TEXT;
        *spoken = put(value, text, cap, 0, cap / 2);
        *end = put(v[1], text, cap, *spoken, cap / 2);
        return READ_OK;
    }
}

// Where a web page is from.
int32_t bd_address(uint32_t h, uint8_t *text, size_t cap, uint32_t *end) {
    @autoreleasepool {
        id url;
        int32_t code = get(h, "AXURL", &url);
        if (code != READ_OK) return code;
        if (![url isKindOfClass:NSURL.class]) return READ_NOTHING;
        *end = put([url absoluteString], text, cap, 0, cap);
        return READ_OK;
    }
}

// Which characters of a text box are on screen or selected, counted in UTF-16 units.
int32_t bd_range(uint32_t h, const char *name, uint64_t *from, uint64_t *count) {
    @autoreleasepool {
        id v;
        int32_t code = get(h, name, &v);
        if (code != READ_OK) return code;
        CFRange range;
        if (CFGetTypeID((__bridge CFTypeRef)v) != AXValueGetTypeID()
            || !AXValueGetValue((__bridge AXValueRef)v, kAXValueTypeCFRange, &range)
            || range.location < 0 || range.length < 0) return READ_NOTHING;
        *from = (uint64_t)range.location;
        *count = (uint64_t)range.length;
        return READ_OK;
    }
}

// Part of a text box's text, without copying the rest. `end` is how long it is.
int32_t bd_text(uint32_t h, uint64_t from, uint64_t count, uint8_t *text, size_t cap, uint32_t *end) {
    @autoreleasepool {
        AXUIElementRef e = ready(h);
        if (!e) return READ_LATE;
        CFRange range = CFRangeMake((CFIndex)from, (CFIndex)count);
        id wanted = CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &range));
        CFTypeRef part = NULL;
        AXError error = AXUIElementCopyParameterizedAttributeValue(e, kAXStringForRangeParameterizedAttribute,
            (__bridge CFTypeRef)wanted, &part);
        *end = put(CFBridgingRelease(part), text, cap, 0, cap);
        return status(error);
    }
}
