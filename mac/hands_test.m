// Tests the gate in hands.m with a made-up clock, keyboard and mouse. Nothing is sent, and
// nothing is heard. scripts/test.sh runs it.
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>

static uint64_t g_ms;       // what time it is
static uint64_t g_slept;    // how long the Mac has been asleep
static int g_key = -1;      // the key that's held down
static BOOL g_caps_lock;
static BOOL g_button;
static CGEventFlags g_modifiers;
static uint32_t g_keys, g_clicks;  // how often a key or a button has been pressed
static BOOL g_hears = YES;  // whether macOS has left our tap on
static BOOL g_hidden;       // whether a password field hides the keyboard
static uint64_t g_slow;     // how long macOS takes to say where the pointer is

#define clock_gettime_nsec_np(clock) ((g_ms + ((clock) == CLOCK_MONOTONIC_RAW ? g_slept : 0)) * NSEC_PER_MSEC)
#define CGEventTapIsEnabled(tap) g_hears
#define CGEventTapEnable(tap, on) ((void)(g_hears = (on)))
#define CGEventSourceKeyState(source, key) ((key) == g_key || ((key) == 57 && g_caps_lock))
#define CGEventSourceButtonState(source, button) g_button
#define CGEventSourceFlagsState(source) g_modifiers
#define CGEventSourceCounterForEventType(source, type) ((type) == kCGEventKeyDown ? g_keys : g_clicks)
#define CFRunLoopRunInMode(mode, seconds, once) kCFRunLoopRunTimedOut
#define IsSecureEventInputEnabled() g_hidden
#define CGEventCreate(source) (g_ms += g_slow, CGEventCreate(source))
// A call stops here on its way, right before the gate.
static dispatch_semaphore_t g_arrives, g_goes_on;
#define AXUIElementSetMessagingTimeout(e, seconds) (dispatch_semaphore_signal(g_arrives), dispatch_semaphore_wait(g_goes_on, DISPATCH_TIME_FOREVER))
// Our own keys end up here. What macOS put on the last one, such as Fn on an arrow, it puts on whatever
// the same source makes next.
static void record(CGEventRef e);
static int64_t g_sender;
static CGEventFlags g_left;
static CGEventRef new_key(CGEventSourceRef source, CGKeyCode place, bool down) {
    CGEventRef e = CGEventCreateKeyboardEvent(source, place, down);
    if (CGEventGetIntegerValueField(e, kCGEventSourceStateID) == g_sender) CGEventSetFlags(e, CGEventGetFlags(e) | g_left);
    return e;
}
#define CGEventCreateKeyboardEvent(source, place, down) new_key(source, place, down)
#define CGEventPost(tap, e) record(e)
#include "hands.m"

id bd_element(uint32_t h) { (void)h; return NSNull.null; }

static int g_failed;

static void expect(const char *what, uint32_t got, uint32_t wanted) {
    if (got == wanted) return;
    printf("FAILED  %s: %u instead of %u\n", what, got, wanted);
    g_failed = 1;
}

// Begins a run that may go 50 ms without a sign of life, or 15 with the keyboard hidden. 0 if it
// doesn't begin.
static uint32_t begin(void) {
    static uint32_t last;
    close_gate(STOP_ENDED);
    g_next = (Gate){ .run = ++last, .reach = 20, .quiet = 50 * NSEC_PER_MSEC, .quiet_hidden = 15 * NSEC_PER_MSEC };
    listen_once();
    uint32_t run = g_next.run ? 0 : last;
    g_next.run = 0;
    return run;
}

static void hear(CGEventRef e) { on_input(NULL, CGEventGetType(e), e, NULL); CFRelease(e); }

static void move(double x, double y) {
    hear(CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, CGPointMake(g_gate.start.x + x, g_gate.start.y + y), 0));
}

static void scroll(int by, int64_t momentum) {
    CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, by);
    CGEventSetIntegerValueField(e, kCGScrollWheelEventMomentumPhase, momentum);
    hear(e);
}

static void report(CGEventFlags flags) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, 56, true);
    CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, flags);
    hear(e);
}

static NSMutableArray<NSString *> *g_sent;  // each key that went out: its place, down or up, what's held, its text
static int g_touch = -1;  // after how many of them the person presses a key

static void record(CGEventRef e) {
    UniChar units[32];
    UniCharCount n = 0;
    CGEventKeyboardGetUnicodeString(e, 32, &n, units);
    CGEventFlags flags = CGEventGetFlags(e);
    g_sender = CGEventGetIntegerValueField(e, kCGEventSourceStateID);
    g_left = flags & (kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn);
    BOOL modifier = CGEventGetType(e) == kCGEventFlagsChanged;
    int64_t place = CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode);
    BOOL down = modifier ? (flags & (place == kVK_Command ? kCGEventFlagMaskCommand : place == kVK_Shift ? kCGEventFlagMaskShift
        : place == kVK_Control ? kCGEventFlagMaskControl : kCGEventFlagMaskAlternate)) != 0 : CGEventGetType(e) == kCGEventKeyDown;
    [g_sent addObject:[NSString stringWithFormat:@"%lld%s%s%s%s%s%s%s", place, down ? " down" : " up",
        flags & kCGEventFlagMaskControl ? " ctrl" : "", flags & kCGEventFlagMaskAlternate ? " alt" : "",
        flags & kCGEventFlagMaskShift ? " shift" : "", flags & kCGEventFlagMaskCommand ? " cmd" : "",
        flags & kCGEventFlagMaskNumericPad ? " pad" : "", flags & kCGEventFlagMaskSecondaryFn ? " fn" : ""]];
    if (place == 0) [g_sent addObject:[NSString stringWithCharacters:units length:n]];
    if ((int)g_sent.count != g_touch) return;
    os_unfair_lock_lock(&g_gate_lock);
    close_gate(STOP_KEY);
    os_unfair_lock_unlock(&g_gate_lock);
}

// Whether exactly this went out since the last time, and how its call ended.
static void expect_sent(const char *what, uint32_t call, uint32_t state, NSString *wanted) {
    BDCall c;
    bd_call(call, &c);
    expect(what, c.state, state);
    NSString *got = [g_sent componentsJoinedByString:@", "];
    if (![got isEqual:wanted]) { printf("FAILED  %s: sent \"%s\"\n", what, got.UTF8String); g_failed = 1; }
    [g_sent removeAllObjects];
}

static uint32_t type(uint32_t run, const char *text) { return bd_type(run, (const uint8_t *)text, strlen(text)); }

static uint32_t try_call(uint32_t run) { uint64_t when; return pass(run, &when); }
static void call_first(void) { try_call(g_gate.run); }

int main(void) {
    @autoreleasepool {
        g_ms = 1000;
        g_begun = dispatch_semaphore_create(0);
        // Whoever comes first after 50 ms of silence, the run is over. Above all if that's the
        // listener, which gives a sign of life right after.
        struct { const char *who; void (*first)(void); } closers[] = {
            { "a call", call_first }, { "the listener", listen_once }, { "the watchdog", watch_once },
        };
        for (int i = 0; i < 3; i++) {
            uint32_t run = begin();
            expect("a run begins", run != 0, 1);
            g_ms += 50;
            closers[i].first();
            expect("50 ms are fine", g_gate.why, OPEN);
            listen_once();
            g_ms += 51;
            closers[i].first();
            expect(closers[i].who, g_gate.why, STOP_SILENCE);
            expect("it's closed when that was noticed", (uint32_t)(g_gate.closed / NSEC_PER_MSEC), (uint32_t)g_ms);
            listen_once();
            expect("the old run, with the listener back", try_call(run), STOP_SILENCE);
            expect("we hear again", (uint32_t)bd_hears(), 1);
            uint32_t next = begin();
            expect("the old run, with a new one on", try_call(run), STOP_ENDED);
            expect("the new run", try_call(next), OPEN);
        }

        // While the keyboard is hidden, a tap could fall in between much earlier. That also counts if
        // it has only just been hidden, or was until now.
        const BOOL hidden[][2] = { { YES, YES }, { NO, YES }, { YES, NO } };
        for (int i = 0; i < 9; i++) {
            const BOOL *is = hidden[i / 3];
            g_hidden = is[0];
            uint32_t run = begin();
            g_hidden = is[1];
            g_ms += 15;
            closers[i % 3].first();
            expect("15 ms are fine with the keyboard hidden", g_gate.why, OPEN);
            g_hidden = is[0];
            listen_once();
            g_hidden = is[1];
            g_ms += 16;
            expect("we don't hear after more than that", (uint32_t)bd_hears(), 0);
            closers[i % 3].first();
            expect(closers[i % 3].who, try_call(run), STOP_SILENCE);
        }
        // A tap fits in after the keys were looked at, while macOS takes its time to say where the
        // pointer is. So that time counts as well, also when a run begins.
        g_hidden = YES;
        uint32_t run = begin();
        g_ms += 1;
        g_slow = 13;
        listen_once();
        g_slow = 0;
        g_ms += 4;
        listen_once();
        expect("a tap during a slow look", try_call(run), STOP_SILENCE);
        g_slow = 16;
        run = begin();
        g_slow = 0;
        expect("a tap while a run begins", try_call(run), STOP_SILENCE);
        g_hidden = NO;

        // If macOS switches off our tap, there are no signs of life, however often we look.
        run = begin();
        g_hears = NO;
        for (int i = 0; i < 11; i++) { g_ms += 5; listen_once(); }
        expect("macOS switches us off", try_call(run), STOP_SILENCE);
        expect("we don't hear then", (uint32_t)bd_hears(), 0);
        // The next run can come before the listener has gone to sleep, which would turn it on.
        expect("no run begins without a tap", begin(), 0);
        expect("the next one turns it on again", begin() != 0, 1);

        run = begin();
        g_key = 12;
        listen_once();
        expect("a key", try_call(run), STOP_KEY);
        expect("no run begins with a key down", begin(), 0);
        g_key = -1;
        run = begin();
        g_button = YES;
        listen_once();
        expect("a button that's down", try_call(run), STOP_CLICK);
        expect("no run begins with a button down", begin(), 0);
        g_button = NO;

        // Each of these is over before we look.
        run = begin();
        g_keys++;
        listen_once();
        expect("a short tap on a key", try_call(run), STOP_KEY);
        run = begin();
        listen_once();
        expect("a tap before the run began", try_call(run), OPEN);
        g_clicks++;
        listen_once();
        expect("a short click", try_call(run), STOP_CLICK);

        g_caps_lock = YES;
        run = begin();
        listen_once();
        expect("Caps Lock was on already", try_call(run), OPEN);
        g_caps_lock = NO;
        listen_once();
        expect("Caps Lock", try_call(run), STOP_KEY);

        // A report that the modifier keys are as they were. What the keyboard is doesn't count.
        g_modifiers = kCGEventFlagMaskAlphaShift;
        run = begin();
        report(kCGEventFlagMaskAlphaShift | kCGEventFlagMaskNumericPad);
        expect("no modifier key has changed", try_call(run), OPEN);
        report(kCGEventFlagMaskAlphaShift | kCGEventFlagMaskShift);
        expect("Shift", try_call(run), STOP_KEY);
        g_modifiers = 0;
        run = begin();
        report(kCGEventFlagMaskSecondaryFn);
        expect("fn", try_call(run), STOP_KEY);

        run = begin();
        move(12, 16);
        expect("20 points are fine", try_call(run), OPEN);
        move(12, 17);
        expect("a bit more isn't", try_call(run), STOP_MOVE);
        run = begin();
        scroll(0, 0);
        scroll(5, 2);
        expect("a list that rolls on by itself", try_call(run), OPEN);
        scroll(5, 0);
        expect("scrolling", try_call(run), STOP_SCROLL);
        run = begin();
        hear(CGEventCreateMouseEvent(NULL, kCGEventRightMouseDown, CGPointZero, kCGMouseButtonRight));
        expect("a click", try_call(run), STOP_CLICK);
        run = begin();
        hear(CGEventCreateKeyboardEvent(NULL, 0, true));
        expect("a key that's heard", try_call(run), STOP_KEY);
        uint64_t closed = g_gate.closed;
        g_ms += 5;
        hear(CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointZero, kCGMouseButtonLeft));
        expect("the first reason stays", try_call(run), STOP_KEY);
        expect("and so does its time", g_gate.closed == closed, 1);

        // A click that happened during the silence, and only arrives after it.
        run = begin();
        g_ms += 60;
        watch_once();
        closed = g_gate.closed;
        g_ms += 60;
        hear(CGEventCreateMouseEvent(NULL, kCGEventLeftMouseDown, CGPointZero, kCGMouseButtonLeft));
        expect("a click that arrives late", try_call(run), STOP_CLICK);
        expect("the gate was closed already", g_gate.closed == closed, 1);

        // The Mac was asleep, and nobody was there to hear anything.
        for (int i = 0; i < 3; i++) {
            run = begin();
            g_slept += 60000;
            g_ms += 5;
            closers[i].first();
            expect("after a sleep", g_gate.why, STOP_SILENCE);
        }

        // A call that had to wait before it went out. Once the gate is closed, it's too late.
        g_arrives = dispatch_semaphore_create(0);
        g_goes_on = dispatch_semaphore_create(0);
        run = begin();
        __block int reached = 0;
        uint32_t call = make_call(run, 1, ^(AXUIElementRef e) { (void)e; reached++; });
        dispatch_semaphore_wait(g_arrives, DISPATCH_TIME_FOREVER);
        os_unfair_lock_lock(&g_calls_lock);
        dispatch_semaphore_signal(g_goes_on);
        usleep(50000);
        g_key = 12;
        listen_once();
        os_unfair_lock_unlock(&g_calls_lock);
        BDCall c = { 0 };
        do { usleep(1000); bd_call(call, &c); } while (c.state == CALL_WAITING);
        usleep(20000);
        expect("a call that was still waiting", c.state, CALL_REFUSED);
        expect("it never goes out", (uint32_t)reached, 0);
        g_key = -1;

        // Our own keys.
        g_sent = [NSMutableArray array];
        const CGEventFlags cmd = kCGEventFlagMaskCommand, shift = kCGEventFlagMaskShift;
        run = begin();
        expect_sent("text", type(run, "Hé 👋"), CALL_RETURNED, @"0 down, Hé 👋, 0 up, Hé 👋");
        expect_sent("20 units", type(run, "12345678901234567890"), CALL_RETURNED, @"0 down, 12345678901234567890, 0 up, 12345678901234567890");
        expect_sent("one too many", type(run, "123456789012345678901"), CALL_REFUSED, @"");
        expect_sent("no text", type(run, ""), CALL_REFUSED, @"");
        expect_sent("a key", bd_key(run, kVK_Return, 0), CALL_RETURNED, @"36 down, 36 up");
        expect_sent("an arrow", bd_key(run, kVK_LeftArrow, 0), CALL_RETURNED, @"123 down pad fn, 123 up pad fn");
        expect_sent("text after an arrow", type(run, "e"), CALL_RETURNED, @"0 down, e, 0 up, e");
        expect_sent("the end of a page", bd_key(run, kVK_DownArrow, cmd), CALL_RETURNED,
            @"55 down cmd, 125 down cmd pad fn, 125 up cmd pad fn, 55 up");
        expect_sent("a key after that", bd_key(run, kVK_Return, 0), CALL_RETURNED, @"36 down, 36 up");
        expect_sent("a shortcut", bd_key(run, kVK_ANSI_S, cmd | shift), CALL_RETURNED,
            @"56 down shift, 55 down shift cmd, 1 down shift cmd, 1 up shift cmd, 55 up shift, 56 up");
        expect_sent("all of them", bd_key(run, kVK_ANSI_S, cmd | shift | kCGEventFlagMaskControl | kCGEventFlagMaskAlternate), CALL_RETURNED,
            @"59 down ctrl, 58 down ctrl alt, 56 down ctrl alt shift, 55 down ctrl alt shift cmd, 1 down ctrl alt shift cmd, "
            @"1 up ctrl alt shift cmd, 55 up ctrl alt shift, 56 up ctrl alt, 58 up ctrl, 59 up");
        // The person presses a key in the middle of it. Nothing more goes down, and everything comes up.
        NSString *parts[] = { @"56 down shift, 56 up", @"56 down shift, 55 down shift cmd, 55 up shift, 56 up" };
        for (int i = 0; i < 2; i++) {
            run = begin();
            g_touch = i + 1;
            expect_sent("a shortcut that's cut off", bd_key(run, kVK_ANSI_S, cmd | shift), CALL_REFUSED, parts[i]);
        }
        g_touch = -1;
        expect_sent("text after that", type(run, "a"), CALL_REFUSED, @"");
        expect_sent("a key after that", bd_key(run, kVK_Return, 0), CALL_REFUSED, @"");
        expect_sent("a shortcut after that", bd_key(run, kVK_ANSI_S, cmd), CALL_REFUSED, @"");

        if (!g_failed) puts("ok: the gate");
        return g_failed;
    }
}
