// Tests how ax.m leaves screen reader mode and numbers elements, with a made-up process list
// and a made-up app.
// scripts/test.sh runs it.
#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
#include <libproc.h>

static int g_lookup;       // 0 if macOS finds the process, or why it doesn't
static uint64_t g_began;   // when that process began, in seconds
static AXError g_answer;   // what the app says when it's asked to turn the mode off
static BOOL g_reads_on;    // what it says afterwards about how it is
static int g_asked;        // how often it was asked to turn it off

static int fake_proc_pidinfo(int pid, int flavor, uint64_t arg, void *info, int size) {
    (void)pid, (void)flavor, (void)arg;
    if (g_lookup) { errno = g_lookup; return 0; }
    *(struct proc_bsdinfo *)info = (struct proc_bsdinfo){ .pbi_start_tvsec = g_began };
    return size;
}

static AXError fake_set(AXUIElementRef e, CFStringRef name, CFTypeRef value) {
    (void)e, (void)name, (void)value;
    g_asked++;
    return g_answer;
}

static AXError fake_copy(AXUIElementRef e, CFStringRef name, CFTypeRef *value) {
    (void)e, (void)name;
    *value = CFRetain(g_reads_on ? kCFBooleanTrue : kCFBooleanFalse);
    return kAXErrorSuccess;
}

#define proc_pidinfo fake_proc_pidinfo
#define AXUIElementSetAttributeValue fake_set
#define AXUIElementCopyAttributeValue fake_copy
#include "ax.m"

static int g_failed;

// Turns the mode off in an app that began at 7. `left` is how many apps don't confirm it.
static void expect(const char *what, uint32_t left, int asked) {
    Switch *s = [Switch new];
    s->app = CFBridgingRelease(AXUIElementCreateApplication(getpid()));
    s->name = @"AXEnhancedUserInterface";
    s->pid = 42;
    s->started = 7 * 1000000;
    g_switches = [NSMutableArray arrayWithObject:s];
    g_asked = 0;
    int32_t unsure[1] = {0};
    uint32_t got = bd_restore(unsure, 1);
    if (got == left && g_asked == asked && unsure[0] == (left ? 42 : 0) && g_switches.count == 0) return;
    printf("FAILED  %s: %u left and asked %d times, instead of %u and %d\n", what, got, g_asked, left, asked);
    g_failed = 1;
}

// Reads the app with this process id, which began at `began`, and returns the number of an
// element that looks the same in all of them.
static uint32_t number_in(int32_t pid, uint64_t began) {
    uint64_t started;
    uint8_t name[40];
    g_began = began;
    bd_app(pid, &started, name, sizeof name);
    return keep(CFBridgingRelease(AXUIElementCreateApplication(getpid())));
}

static void numbers(void) {
    uint32_t first = number_in(42, 7);
    uint32_t back = (number_in(43, 7), number_in(42, 7));
    uint32_t reused = (number_in(43, 7), number_in(42, 8));
    uint32_t again = number_in(42, 9);
    if (back == first && reused != first && again != reused && again != first) return;
    printf("FAILED  numbers: %u, back %u, reused %u, again %u\n", first, back, reused, again);
    g_failed = 1;
}

int main(void) {
    @autoreleasepool {
        numbers();
        g_began = 7;
        expect("Electron turns it off", 0, 1);
        g_answer = kAXErrorNotImplemented;
        expect("Chrome says that it can't, and does it", 0, 1);
        g_reads_on = YES;
        expect("Chrome doesn't do it", 1, 3);
        g_answer = kAXErrorSuccess;
        expect("an app says it did it, and didn't", 1, 3);
        g_reads_on = NO;
        g_answer = kAXErrorCannotComplete;
        expect("an app doesn't answer", 1, 3);
        g_lookup = EPERM;
        expect("macOS won't say whether the app is still there", 1, 3);
        g_lookup = ESRCH;
        expect("the app has quit", 0, 0);
        g_lookup = 0;
        g_began = 8;
        expect("another process has its number now", 0, 0);
        if (!g_failed) puts("ok: screen reader mode and numbers");
        return g_failed;
    }
}
