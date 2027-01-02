// What bloodrive does in other apps, and what stops it. Like ax.m, this file decides nothing.
//
// A run is a stretch of work that the person can stop. Every call that changes something has
// to pass the gate right before it's made. The gate closes for good once the person uses the
// keyboard or the mouse, and also when we can't tell any more whether they do.
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <os/lock.h>
#include <pthread.h>
#include <termios.h>

// Why a call can't go out. `stop_of` in src/mac.blood reads these.
enum { OPEN = 0, STOP_KEY = 1, STOP_CLICK = 2, STOP_SCROLL = 3, STOP_MOVE = 4, STOP_SILENCE = 5, STOP_ENDED = 6 };
// How far a call has got. `Hands.Mac` in src/mac.blood reads these.
enum { CALL_WAITING = 0, CALL_REFUSED = 1, CALL_SENT = 2, CALL_RETURNED = 3 };
enum { KEYS = 128, CAPS_LOCK = 57, BUTTONS = 3 };
// An app that takes longer may still do what it was asked to.
enum { CALL_SECONDS = 1 };
// How often the listener and the watchdog look. While a password field hides the keyboard, looking
// is all we can do, and a key can be down for only a few milliseconds.
enum { ROUND_MS = 1, WATCH_MS = 10 };

typedef struct {
    uint32_t run;     // the number of this run
    uint32_t why;     // OPEN, or what closed it
    uint64_t closed;  // when that was
    uint64_t sign;    // when the listener last gave a sign of life
    uint64_t quiet;   // how long it may go without one
    uint64_t quiet_hidden;  // the same while the keyboard is hidden
    BOOL hidden;      // whether it was when the listener last looked
    double reach;     // how far the pointer may move from `start`
    CGPoint start;
    BOOL caps_lock;   // whether it was on when the run began
    CGEventFlags held;  // and which of these: Caps Lock, Shift, Control, Option, Command, fn
    uint32_t keys, clicks;  // how often the person had pressed a key or a button by then
} Gate;

static os_unfair_lock g_gate_lock = OS_UNFAIR_LOCK_INIT;  // never held during a call
static Gate g_gate = { .why = STOP_ENDED };
static BOOL g_listening;     // from the beginning of a run until bd_end. Guarded by g_gate_lock
static Gate g_next;          // the run that's waiting to begin, if its number isn't 0. Same
static CFMachPortRef g_tap;  // hears keys, clicks, scrolling and movement
static dispatch_semaphore_t g_listener_wakes, g_watchdog_wakes, g_begun;

// This clock goes on while the Mac is asleep. Nobody listens then, so no run may outlive that.
static uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }

// These need g_gate_lock.
static void close_gate(uint32_t why) {
    // While macOS is busy, what the person does arrives late. It still says more than silence.
    if (g_gate.why == STOP_SILENCE && why < STOP_SILENCE) g_gate.why = why;
    if (g_gate.why) return;
    g_gate.why = why;
    g_gate.closed = now_ns();
}

// While a password field hides the keyboard, nobody tells us about keys, and we can only look. So no
// tap may fit between two looks.
static BOOL is_silent(void) {
    return now_ns() - g_gate.sign > (g_gate.hidden || IsSecureEventInputEnabled() ? g_gate.quiet_hidden : g_gate.quiet);
}

static void close_if_silent(void) {
    if (is_silent()) close_gate(STOP_SILENCE);
}

// Lets a call of this run through, or says why not. `when` is the time of that, so a call that
// was let through is never later than the closing of the gate.
static uint32_t pass(uint32_t run, uint64_t *when) {
    os_unfair_lock_lock(&g_gate_lock);
    close_if_silent();
    uint32_t why = run == g_gate.run ? g_gate.why : STOP_ENDED;
    *when = now_ns();
    os_unfair_lock_unlock(&g_gate_lock);
    return why;
}

static BOOL is_down(CGKeyCode key) { return CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, key); }

// Whether the person holds a key down. This works even while a password field hides the
// keyboard. What we type ourselves doesn't show up here.
static BOOL holds_key(void) {
    for (CGKeyCode k = 0; k < KEYS; k++) if (k != CAPS_LOCK && is_down(k)) return YES;
    return NO;
}

static BOOL holds_button(void) {
    for (uint32_t b = 0; b < BUTTONS; b++) if (CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, b)) return YES;
    return NO;
}

static CGEventFlags modifiers(CGEventFlags all) {
    return all & (kCGEventFlagMaskAlphaShift | kCGEventFlagMaskShift | kCGEventFlagMaskControl
        | kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn);
}

// How often a key or a button has been pressed since macOS started. Only the difference means
// something. It also shows a tap that was over before we looked. But while the keyboard is hidden,
// macOS brings this up to date only about twice a second.
static uint32_t count_presses(CGEventType type) { return CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, type); }

static uint32_t count_clicks(void) {
    return count_presses(kCGEventLeftMouseDown) + count_presses(kCGEventRightMouseDown) + count_presses(kCGEventOtherMouseDown);
}

static CGEventRef on_input(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *context) {
    (void)proxy, (void)context;
    uint32_t why = OPEN;
    BOOL modifier = type == kCGEventFlagsChanged;
    switch (type) {
        case kCGEventKeyDown: why = STOP_KEY; break;
        case kCGEventLeftMouseDown:
        case kCGEventRightMouseDown:
        case kCGEventOtherMouseDown: why = STOP_CLICK; break;
        case kCGEventScrollWheel:
            // A list can roll on long after the fingers have left the trackpad.
            if (CGEventGetIntegerValueField(e, kCGScrollWheelEventMomentumPhase)) break;
            // Fingers that only rest on it don't scroll.
            if (CGEventGetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis1)
                || CGEventGetIntegerValueField(e, kCGScrollWheelEventPointDeltaAxis2)
                || CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis1)
                || CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis2)) why = STOP_SCROLL;
            break;
        case kCGEventMouseMoved:
        case kCGEventLeftMouseDragged:
        case kCGEventRightMouseDragged:
        case kCGEventOtherMouseDragged: why = STOP_MOVE; break;
        default: break;
    }
    CGPoint at = CGEventGetLocation(e);
    os_unfair_lock_lock(&g_gate_lock);
    // Karabiner-Elements reports this each time another app comes forward, though no key has
    // changed.
    if (modifier && modifiers(CGEventGetFlags(e)) != g_gate.held) why = STOP_KEY;
    if (why == STOP_MOVE && hypot(at.x - g_gate.start.x, at.y - g_gate.start.y) <= g_gate.reach) why = OPEN;
    if (why) close_gate(why);
    os_unfair_lock_unlock(&g_gate_lock);
    return e;
}

// Asks for a turn on time, like a thread that plays audio. An ordinary one can wait for a
// tenth of a second when the Mac is busy.
static void be_on_time(double period_ms, double work_ms) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    double ms = 1e6 * base.denom / base.numer;
    thread_time_constraint_policy_data_t policy = {
        .period = (uint32_t)(period_ms * ms),
        .computation = (uint32_t)(work_ms * ms),
        .constraint = (uint32_t)(period_ms * ms / 2),
        .preemptible = 1,
    };
    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY,
        (thread_policy_t)&policy, THREAD_TIME_CONSTRAINT_POLICY_COUNT);
}

// A run loop or a semaphore with a time limit can take 90 ms longer than it should while the Mac is
// busy. This doesn't.
static void sleep_ms(double ms) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    mach_wait_until(mach_absolute_time() + (uint64_t)(ms * 1e6 * base.denom / base.numer));
}

static BOOL is_listening(void) {
    os_unfair_lock_lock(&g_gate_lock);
    BOOL on = g_listening;
    os_unfair_lock_unlock(&g_gate_lock);
    return on;
}

// Hears what the person does, then looks at every key, and only then gives a sign of life. That counts
// from when it began: macOS can take its time to answer, and a tap fits in after its key was looked at.
static void listen_once(void) {
    uint64_t began = now_ns();
    for (int n = 0; n < 100 && CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true) == kCFRunLoopRunHandledSource; n++) {}
    BOOL hears = CGEventTapIsEnabled(g_tap), hidden = IsSecureEventInputEnabled();
    BOOL key = holds_key(), caps_lock = is_down(CAPS_LOCK), button = holds_button();
    CGEventFlags held = modifiers(CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState));
    uint32_t keys = count_presses(kCGEventKeyDown), clicks = count_clicks();
    CGEventRef here = CGEventCreate(NULL);
    CGPoint pointer = here ? CGEventGetLocation(here) : CGPointZero;
    if (here) CFRelease(here);
    os_unfair_lock_lock(&g_gate_lock);
    // First of all: a listener that was gone for too long doesn't reopen anything.
    close_if_silent();
    if (key || caps_lock != g_gate.caps_lock || keys != g_gate.keys) close_gate(STOP_KEY);
    // This click may have come just now, and on_input hears of it only in the next round.
    if (button || clicks != g_gate.clicks) close_gate(STOP_CLICK);
    if (hears) g_gate.sign = began;
    g_gate.hidden = hidden;
    BOOL waits = g_next.run, begins = waits && hears && !key && !button;
    if (begins) {
        g_gate = g_next;
        g_gate.sign = began;
        g_gate.hidden = hidden;
        g_gate.start = pointer;
        g_gate.caps_lock = caps_lock;
        g_gate.held = held;
        g_gate.keys = keys;
        g_gate.clicks = clicks;
        g_next.run = 0;
    }
    os_unfair_lock_unlock(&g_gate_lock);
    if (begins) dispatch_semaphore_signal(g_begun);
    // macOS may have turned it off during the last run.
    if (waits && !hears) CGEventTapEnable(g_tap, true);
}

static void *listener(void *context) {
    (void)context;
    pthread_setname_np("bloodrive listener");
    be_on_time(ROUND_MS, 0.2);
    CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, g_tap, 0);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
    while (true) {
        dispatch_semaphore_wait(g_listener_wakes, DISPATCH_TIME_FOREVER);
        CGEventTapEnable(g_tap, true);
        while (is_listening()) @autoreleasepool {
            sleep_ms(ROUND_MS);
            listen_once();
        }
        CGEventTapEnable(g_tap, false);
    }
    return NULL;
}

static void watch_once(void) {
    os_unfair_lock_lock(&g_gate_lock);
    close_if_silent();
    os_unfair_lock_unlock(&g_gate_lock);
}

// Does nothing but close the gate in time if the listener can't.
static void *watchdog(void *context) {
    (void)context;
    pthread_setname_np("bloodrive watchdog");
    be_on_time(WATCH_MS, 0.1);
    while (true) {
        dispatch_semaphore_wait(g_watchdog_wakes, DISPATCH_TIME_FOREVER);
        while (is_listening()) {
            watch_once();
            sleep_ms(WATCH_MS);
        }
    }
    return NULL;
}

// Sets up the listener. 0 if macOS doesn't let us hear the keyboard and the mouse. This only
// asks macOS whether it does, so no question pops up.
int32_t bd_listen(void) {
    if (g_tap) return 1;
    if (!CGPreflightListenEventAccess()) return 0;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventFlagsChanged)
        | CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventOtherMouseDown)
        | CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDragged)
        | CGEventMaskBit(kCGEventRightMouseDragged) | CGEventMaskBit(kCGEventOtherMouseDragged) | CGEventMaskBit(kCGEventScrollWheel);
    // Where the hardware's events come in. Ours are sent further along, so they don't pass here.
    g_tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, mask, on_input, NULL);
    if (!g_tap) return 0;
    CGEventTapEnable(g_tap, false);
    g_listener_wakes = dispatch_semaphore_create(0);
    g_watchdog_wakes = dispatch_semaphore_create(0);
    g_begun = dispatch_semaphore_create(0);
    pthread_t thread;
    if (pthread_create(&thread, NULL, listener, NULL) || pthread_create(&thread, NULL, watchdog, NULL)) return 0;
    return 1;
}

// Begins a run as soon as the person holds no key and no button, and returns its number. 0 if
// that takes longer than `wait_ms`. The pointer may move `reach` points, and the listener may
// go `quiet_ms` without a sign of life, or `hidden_ms` while the keyboard is hidden.
uint32_t bd_begin(uint32_t wait_ms, double reach, uint32_t quiet_ms, uint32_t hidden_ms) {
    static uint32_t last;
    uint32_t run = ++last;
    os_unfair_lock_lock(&g_gate_lock);
    close_gate(STOP_ENDED);
    BOOL asleep = !g_listening;
    g_listening = YES;
    g_next = (Gate){ .run = run, .reach = reach, .quiet = quiet_ms * NSEC_PER_MSEC, .quiet_hidden = hidden_ms * NSEC_PER_MSEC };
    os_unfair_lock_unlock(&g_gate_lock);
    if (asleep) {
        dispatch_semaphore_signal(g_listener_wakes);
        dispatch_semaphore_signal(g_watchdog_wakes);
    }
    if (!dispatch_semaphore_wait(g_begun, dispatch_time(DISPATCH_TIME_NOW, wait_ms * (int64_t)NSEC_PER_MSEC))) return run;
    os_unfair_lock_lock(&g_gate_lock);
    BOOL late = g_next.run != 0;
    g_next.run = 0;
    if (late) g_listening = NO;
    os_unfair_lock_unlock(&g_gate_lock);
    if (late) return 0;
    // It began just now.
    dispatch_semaphore_wait(g_begun, DISPATCH_TIME_FOREVER);
    return run;
}

// Ends whatever run is on, and stops listening.
void bd_end(void) {
    os_unfair_lock_lock(&g_gate_lock);
    close_gate(STOP_ENDED);
    g_listening = NO;
    os_unfair_lock_unlock(&g_gate_lock);
}

// OPEN, or why calls of this run can't go out any more.
uint32_t bd_gate(uint32_t run) {
    uint64_t now;
    return pass(run, &now);
}

// Whether we can hear the person right now. This opens nothing that has closed.
int32_t bd_hears(void) {
    os_unfair_lock_lock(&g_gate_lock);
    BOOL yes = !is_silent();
    os_unfair_lock_unlock(&g_gate_lock);
    return yes;
}

// A call to another app. What the app answers isn't kept, because that's no proof of anything.
// Guarded by g_calls_lock.
@interface Call : NSObject {
    @public uint32_t state, why;
    uint64_t sent;
}
@end
@implementation Call
@end

// What bd_call reports. Matches `CallFacts` in src/mac.blood.
typedef struct {
    double ago;    // for how many milliseconds it has been out
    uint32_t state;
    uint32_t why;  // what closed the gate, if the call was refused
} BDCall;

static NSMutableArray<Call *> *g_calls;
static os_unfair_lock g_calls_lock = OS_UNFAIR_LOCK_INIT;

// Gives a call its number. Needs g_calls_lock.
static uint32_t add_call(Call *c) {
    if (!g_calls) g_calls = [NSMutableArray array];
    [g_calls addObject:c];
    return (uint32_t)g_calls.count - 1;
}

id bd_element(uint32_t h);  // in ax.m

// Makes a call on a thread of its own, because a press that opens a dialog can take until the
// dialog is closed. Returns the call's number.
static uint32_t make_call(uint32_t run, uint32_t h, void (^what)(AXUIElementRef e)) {
    id element = bd_element(h);
    Call *c = [Call new];
    os_unfair_lock_lock(&g_calls_lock);
    uint32_t number = add_call(c);
    os_unfair_lock_unlock(&g_calls_lock);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        @autoreleasepool {
            AXUIElementRef e = (__bridge AXUIElementRef)element;
            if (e) AXUIElementSetMessagingTimeout(e, CALL_SECONDS);
            // The gate comes last, and the note that the call goes out is made at the same time.
            // So whatever still waits when the gate closes never goes out.
            os_unfair_lock_lock(&g_calls_lock);
            uint32_t why = e ? pass(run, &c->sent) : STOP_ENDED;
            c->state = why ? CALL_REFUSED : CALL_SENT;
            c->why = why;
            os_unfair_lock_unlock(&g_calls_lock);
            if (why) return;
            what(e);
            os_unfair_lock_lock(&g_calls_lock);
            c->state = CALL_RETURNED;
            os_unfair_lock_unlock(&g_calls_lock);
        }
    });
    return number;
}

uint32_t bd_press(uint32_t run, uint32_t h, const char *action) {
    @autoreleasepool {
        NSString *name = @(action);
        return make_call(run, h, ^(AXUIElementRef e) { AXUIElementPerformAction(e, (__bridge CFStringRef)name); });
    }
}

uint32_t bd_set_flag(uint32_t run, uint32_t h, const char *attribute, int32_t on) {
    @autoreleasepool {
        NSString *name = @(attribute);
        return make_call(run, h, ^(AXUIElementRef e) {
            AXUIElementSetAttributeValue(e, (__bridge CFStringRef)name, on ? kCFBooleanTrue : kCFBooleanFalse);
        });
    }
}

// Selects this entry of a list, and no other.
uint32_t bd_select(uint32_t run, uint32_t list, const char *attribute, uint32_t entry) {
    @autoreleasepool {
        NSString *name = @(attribute);
        id only = bd_element(entry);
        return make_call(run, only ? list : UINT32_MAX, ^(AXUIElementRef e) {
            AXUIElementSetAttributeValue(e, (__bridge CFStringRef)name, (__bridge CFArrayRef)@[only]);
        });
    }
}

uint32_t bd_set_text(uint32_t run, uint32_t h, const char *attribute, const uint8_t *text, size_t length) {
    @autoreleasepool {
        NSString *name = @(attribute);
        NSString *value = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
        return make_call(run, value ? h : UINT32_MAX, ^(AXUIElementRef e) {
            AXUIElementSetAttributeValue(e, (__bridge CFStringRef)name, (__bridge CFStringRef)value);
        });
    }
}

// Selects a part of a field's text, counted in UTF-16 units.
uint32_t bd_select_text(uint32_t run, uint32_t h, uint64_t from, uint64_t count) {
    @autoreleasepool {
        CFRange range = CFRangeMake((CFIndex)from, (CFIndex)count);
        id value = CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &range));
        return make_call(run, h, ^(AXUIElementRef e) {
            AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute, (__bridge CFTypeRef)value);
        });
    }
}

// The most UTF-16 units that macOS takes in one key event.
enum { MOST_UNITS = 20 };

// What macOS puts on a key of its own accord. Arrows and function keys come with one or two of these.
static CGEventFlags own_flags(uint32_t place) {
    // This source never sends anything. One that has sent an arrow puts its flags on every later key as
    // well, and then an "e" opens the emoji, because Fn and E do that.
    static CGEventSourceRef idle;
    if (!idle) idle = CGEventSourceCreate(kCGEventSourceStatePrivate);
    CGEventRef e = CGEventCreateKeyboardEvent(idle, (CGKeyCode)place, YES);
    if (!e) return 0;
    CGEventFlags own = CGEventGetFlags(e) & (kCGEventFlagMaskNumericPad | kCGEventFlagMaskSecondaryFn);
    CFRelease(e);
    return own;
}

// Sends a key on its way down or up, while the ones in `held` are down. With `text`, it types that
// instead of what's on the key.
static void send_key(uint32_t place, BOOL down, CGEventFlags held, NSString *text) {
    // What a source of our own holds down is kept apart from the person's keyboard. And without the
    // interval, macOS would ignore theirs for a quarter of a second after each event.
    static CGEventSourceRef ours;
    if (!ours && (ours = CGEventSourceCreate(kCGEventSourceStatePrivate))) CGEventSourceSetLocalEventsSuppressionInterval(ours, 0);
    CGEventRef e = CGEventCreateKeyboardEvent(ours, (CGKeyCode)place, down);
    if (!e) return;
    CGEventSetFlags(e, own_flags(place) | held);
    if (text) {
        UniChar units[MOST_UNITS];
        [text getCharacters:units range:NSMakeRange(0, text.length)];
        CGEventKeyboardSetUnicodeString(e, text.length, units);
    }
    // Further along than where the person's keys come in, so the listener doesn't take ours for theirs.
    CGEventPost(kCGSessionEventTap, e);
    CFRelease(e);
}

// Takes note of something that has just gone out, or of what kept it from that.
static uint32_t note_call(uint32_t why, uint64_t when) {
    Call *c = [Call new];
    c->state = why ? CALL_REFUSED : CALL_RETURNED;
    c->why = why;
    c->sent = when;
    os_unfair_lock_lock(&g_calls_lock);
    uint32_t number = add_call(c);
    os_unfair_lock_unlock(&g_calls_lock);
    return number;
}

// Types a few characters into whatever has the keyboard.
uint32_t bd_type(uint32_t run, const uint8_t *text, size_t length) {
    @autoreleasepool {
        NSString *typed = [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding];
        uint64_t when = 0;
        uint32_t why = typed.length && typed.length <= MOST_UNITS ? pass(run, &when) : STOP_ENDED;
        if (!why) for (int down = 1; down >= 0; down--) send_key(0, down, 0, typed);
        return note_call(why, when);
    }
}

// Presses a key together with the ones in `flags`. Each has to pass the gate on its way down. What's
// down by then always goes up again, and all of that happens here, so nothing can stay held down.
uint32_t bd_key(uint32_t run, uint32_t place, uint64_t flags) {
    static const struct { uint32_t place; CGEventFlags flag; } others[] = {
        { kVK_Control, kCGEventFlagMaskControl }, { kVK_Option, kCGEventFlagMaskAlternate },
        { kVK_Shift, kCGEventFlagMaskShift }, { kVK_Command, kCGEventFlagMaskCommand },
    };
    @autoreleasepool {
        CGEventFlags held = 0;
        uint64_t when = 0;
        uint32_t why = pass(run, &when);
        for (int i = 0; i < 4 && !why; i++) {
            if (!(flags & others[i].flag)) continue;
            held |= others[i].flag;
            send_key(others[i].place, YES, held, nil);
            why = pass(run, &when);
        }
        if (!why) for (int down = 1; down >= 0; down--) send_key(place, down, held, nil);
        for (int i = 3; i >= 0; i--) {
            if (!(held & others[i].flag)) continue;
            held &= ~others[i].flag;
            send_key(others[i].place, NO, held, nil);
        }
        return note_call(why, when);
    }
}

// What the keys at the places 0 to 50 type: alone, with Shift, and with Command. Each text ends with a
// zero byte. Returns how many bytes that is, and 0 if macOS doesn't say. Only for the main thread.
uint32_t bd_layout(uint8_t *out, size_t room) {
    @autoreleasepool {
        id layout = CFBridgingRelease(TISCopyCurrentKeyboardLayoutInputSource());
        CFDataRef data = layout ? TISGetInputSourceProperty((__bridge TISInputSourceRef)layout, kTISPropertyUnicodeKeyLayoutData) : NULL;
        if (!data) return 0;
        const UInt32 held[] = { 0, shiftKey >> 8, cmdKey >> 8 };
        size_t end = 0;
        for (int i = 0; i < 3; i++) for (UInt16 place = 0; place <= 50; place++) {
            UInt32 dead = 0;
            UniChar units[8];
            UniCharCount n = 0;
            if (UCKeyTranslate((const UCKeyboardLayout *)CFDataGetBytePtr(data), place, kUCKeyActionDisplay, held[i],
                LMGetKbdType(), kUCKeyTranslateNoDeadKeysMask, &dead, 8, &n, units)) n = 0;
            const char *text = [NSString stringWithCharacters:units length:n].UTF8String ?: "";
            size_t length = strlen(text) + 1;
            if (end + length > room) return 0;
            memcpy(out + end, text, length);
            end += length;
        }
        return (uint32_t)end;
    }
}

// How a call is going.
void bd_call(uint32_t number, BDCall *out) {
    os_unfair_lock_lock(&g_calls_lock);
    Call *c = number < g_calls.count ? g_calls[number] : nil;
    *out = (BDCall){ .state = c ? c->state : CALL_REFUSED, .why = c ? c->why : STOP_ENDED };
    if (c && c->state >= CALL_SENT) out->ago = (double)(now_ns() - c->sent) / 1e6;
    os_unfair_lock_unlock(&g_calls_lock);
}

// Throws away what has been typed into our own terminal and not been read yet.
void bd_forget_typed(void) { tcflush(0, TCIFLUSH); }
