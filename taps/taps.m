// When does macOS show a key that's tapped while a password field hides the keyboard? Only on a virtual Mac.
// taps STOP: uses `STOP target` and `STOP person`, which belong to the stop test.
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <sys/sysctl.h>

static uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }
static double ms_between(uint64_t a, uint64_t b) { return ((double)b - (double)a) / 1e6; }
static void be_on_time(double period_ms, double work_ms) {
    mach_timebase_info_data_t base; mach_timebase_info(&base);
    double ms = 1e6 * base.denom / base.numer;
    thread_time_constraint_policy_data_t p = { .period = (uint32_t)(period_ms * ms), .computation = (uint32_t)(work_ms * ms), .constraint = (uint32_t)(period_ms * ms / 2), .preemptible = 1 };
    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&p, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
}

// What the watcher saw first, and when.
enum { DOWN, COUNT, COUNT_UP, SESSION, SINCE, FLAGS, THINGS };
static const char *const g_names[THINGS] = { "state", "count", "count up", "session", "since", "flags" };
static uint64_t g_seen[THINGS], g_gap;
static uint32_t g_was[THINGS];
static _Atomic int g_on;
static CGKeyCode g_key;
static uint32_t count(CGEventSourceStateID s, CGEventType t) { return CGEventSourceCounterForEventType(s, t); }
static void *watch(void *x) {
    (void)x; be_on_time(1, 0.3);
    uint64_t last = 0;
    while (true) {
        if (!g_on) { last = 0; usleep(500); continue; }
        uint64_t now = now_ns();
        if (last && now - last > g_gap) g_gap = now - last;
        last = now;
        if (!g_seen[DOWN] && CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, g_key)) g_seen[DOWN] = now;
        if (!g_seen[COUNT] && count(kCGEventSourceStateHIDSystemState, kCGEventKeyDown) != g_was[COUNT]) g_seen[COUNT] = now;
        if (!g_seen[COUNT_UP] && count(kCGEventSourceStateHIDSystemState, kCGEventKeyUp) != g_was[COUNT_UP]) g_seen[COUNT_UP] = now;
        if (!g_seen[SESSION] && count(kCGEventSourceStateCombinedSessionState, kCGEventKeyDown) != g_was[SESSION]) g_seen[SESSION] = now;
        if (!g_seen[FLAGS] && count(kCGEventSourceStateHIDSystemState, kCGEventFlagsChanged) != g_was[FLAGS]) g_seen[FLAGS] = now;
        if (!g_seen[SINCE] && CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown) < 0.1) g_seen[SINCE] = now;
        usleep(200);
    }
}

static _Atomic uint64_t g_typed, g_heard;  // when the letter arrived in the field, and at our tap
static FILE *g_target, *g_person, *g_person_says;
static pid_t start(NSString *program, NSString *role, FILE **to, FILE **from) {
    NSTask *t = [NSTask new]; t.executableURL = [NSURL fileURLWithPath:program]; t.arguments = @[role];
    NSPipe *in = [NSPipe pipe], *out = [NSPipe pipe]; t.standardInput = in; t.standardOutput = out;
    if (![t launchAndReturnError:nil]) exit(2);
    *to = fdopen(dup(in.fileHandleForWriting.fileDescriptor), "w"); *from = fdopen(dup(out.fileHandleForReading.fileDescriptor), "r"); setlinebuf(*to);
    return t.processIdentifier;
}
static uint64_t person_does(const char *what, int ms) {
    unsigned long long at = 0; fprintf(g_person, "%s %d\n", what, ms);
    if (fscanf(g_person_says, "%llu", &at) != 1) exit(2);
    return at;
}
static id find(id e, NSString *name, int depth) {
    CFTypeRef v = NULL; AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, kAXTitleAttribute, &v);
    if ([CFBridgingRelease(v) isEqual:name]) return e;
    CFTypeRef kids = NULL; if (depth) AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, kAXChildrenAttribute, &kids);
    for (id k in (NSArray *)CFBridgingRelease(kids)) { id f = find(k, name, depth - 1); if (f) return f; }
    return nil;
}
static CGEventRef on_key(CGEventTapProxy p, CGEventType t, CGEventRef e, void *c) { (void)p, (void)c; if (t == kCGEventKeyDown && !g_heard) g_heard = now_ns(); return e; }
static int compare(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }

static _Atomic BOOL g_busy;
int main(int argc, char **argv) {
    @autoreleasepool {
        char model[64] = ""; size_t size = sizeof model - 1; sysctlbyname("hw.model", model, &size, NULL, 0);
        if (strncmp(model, "VirtualMac", 10) || argc < 2) { fputs("only on a virtual Mac\n", stderr); return 3; }
        setvbuf(stdout, NULL, _IOLBF, 0);
        FILE *says;
        start(@(argv[1]), @"person", &g_person, &g_person_says);
        pid_t pid = start(@(argv[1]), @"target", &g_target, &says);
        [NSThread detachNewThreadWithBlock:^{
            char line[256];
            while (fgets(line, sizeof line, says)) { if (strstr(line, "(typed)") && !g_typed) g_typed = strtoull(line, NULL, 10); }
        }];
        sleep(2);
        id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
        id a = find(app, @"A", 8), b = find(app, @"B", 8);
        printf("buttons: %d %d\n", a != nil, b != nil);
        pthread_t t; pthread_create(&t, NULL, watch, NULL);
        // Presses two buttons in turn without end, as in the stop test.
        [NSThread detachNewThreadWithBlock:^{ for (int i = 0; ; i++) { if (g_busy) AXUIElementPerformAction((__bridge AXUIElementRef)(i % 2 ? a : b), kAXPressAction); else usleep(1000); } }];
        [NSThread detachNewThreadWithBlock:^{
            CFMachPortRef tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, CGEventMaskBit(kCGEventKeyDown), on_key, NULL);
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, tap, 0), kCFRunLoopCommonModes); CFRunLoopRun();
        }];
        // password: hides the keyboard. fresh: brings the app forward and gives the field the focus before each try, 50 ms before it.
        const struct { const char *name; BOOL password, fresh, busy; } ways[] = {
            { "no password field, busy", NO, NO, YES }, { "password, fresh, busy", YES, YES, YES }, { "password, fresh, calm", YES, YES, NO },
            { "password, same, busy", YES, NO, YES }, { "password, same, calm", YES, NO, NO } };
        for (int w = 0; w < 5; w++) {
            double late[THINGS + 2][60]; int missed[THINGS + 2] = {0}, n[THINGS + 2] = {0};
            fprintf(g_target, "%s\n", ways[w].password ? "password" : "nothing"); usleep(800000);
            for (int i = 0; i < 60; i++) {
                if (ways[w].fresh) { fprintf(g_target, "nothing\n"); usleep(150000); fprintf(g_target, "password\n"); for (int k = 0; k < 3000 && !IsSecureEventInputEnabled(); k++) usleep(1000); usleep(50000); }
                g_busy = ways[w].busy; usleep(60000 + arc4random_uniform(40000));
                g_key = ways[w].password ? kVK_ANSI_Q : kVK_ANSI_Q;
                for (int k = 0; k < THINGS; k++) g_seen[k] = 0;
                g_was[COUNT] = count(kCGEventSourceStateHIDSystemState, kCGEventKeyDown); g_was[COUNT_UP] = count(kCGEventSourceStateHIDSystemState, kCGEventKeyUp);
                g_was[SESSION] = count(kCGEventSourceStateCombinedSessionState, kCGEventKeyDown); g_was[FLAGS] = count(kCGEventSourceStateHIDSystemState, kCGEventFlagsChanged);
                g_typed = 0; g_heard = 0; g_gap = 0; g_on = 1;
                int ms = i * 7 % 46 / 2;
                uint64_t at = person_does("letter", ms);
                for (int k = 0; k < 900 && !(g_seen[COUNT] && g_seen[COUNT_UP] && (g_typed || !ways[w].password)); k++) usleep(1000);
                usleep(20000);
                g_on = 0; g_busy = NO; usleep(20000);
                uint64_t all[THINGS + 2]; for (int k = 0; k < THINGS; k++) all[k] = g_seen[k]; all[THINGS] = g_typed; all[THINGS + 1] = g_heard;
                BOOL odd = !all[COUNT] || ms_between(at, all[COUNT]) > 60;
                if (odd) printf("  %s, try %d, held %2d ms, longest gap of the watcher %.1f:", ways[w].name, i, ms, g_gap / 1e6);
                for (int k = 0; k < THINGS + 2; k++) {
                    if (!all[k]) missed[k]++; else late[k][n[k]++] = ms_between(at, all[k]);
                    if (odd) { if (all[k]) printf(" %s %.1f", k < THINGS ? g_names[k] : k == THINGS ? "typed" : "tap", ms_between(at, all[k])); else printf(" %s -", k < THINGS ? g_names[k] : k == THINGS ? "typed" : "tap"); }
                }
                if (odd) puts("");
            }
            printf("%s\n", ways[w].name);
            for (int k = 0; k < THINGS + 2; k++) {
                qsort(late[k], n[k], sizeof(double), compare);
                printf("   %-9s missed %2d of 60", k < THINGS ? g_names[k] : k == THINGS ? "typed" : "tap", missed[k]);
                if (n[k]) printf(", median %6.1f, p90 %6.1f, slowest %6.1f ms", late[k][n[k] / 2], late[k][n[k] * 9 / 10], late[k][n[k] - 1]);
                puts("");
            }
        }
        kill(pid, SIGTERM);
        exit(0);
    }
}
