// Checks on a real desktop that a person can stop bloodrive at any time. It sends real keys and
// clicks to whatever is in front, so it only runs on a virtual Mac. scripts/stop-test.sh builds
// and runs it.
//
//   stop test [N]   uses an app without end, and has a person interrupt that, 30 times in each
//                   situation or only in situation N. Prints how long it took until nothing
//                   more could go out. Exits with 1 if anything wasn't as it should be.
//   stop target     the app that's used. It says what happens in it, and hangs when asked to.
//   stop person     uses the keyboard and the mouse, when told to
//
// The gate and the calls are the real ones. HANDS can be another version of hands.m, one with a
// mistake in it, because this test has to notice that.
#import <Carbon/Carbon.h>
#import <Cocoa/Cocoa.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <sys/sysctl.h>

// The listener can be frozen, but only where it waits for its next round. Anywhere else it may hold a
// lock, and then nobody else could go on either.
static _Atomic BOOL g_freeze;
static _Atomic uint64_t g_frozen;  // since when it is, or 0

static kern_return_t wait_or_freeze(uint64_t until) {
    kern_return_t result = mach_wait_until(until);
    char name[64] = "";
    if (!g_freeze || pthread_getname_np(pthread_self(), name, sizeof name) || strcmp(name, "bloodrive listener")) return result;
    g_frozen = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    while (g_freeze) usleep(100);
    g_frozen = 0;
    return result;
}
#define mach_wait_until(until) wait_or_freeze(until)

#ifndef HANDS
#define HANDS "../mac/hands.m"
#endif
#include HANDS

// As in src/mac.blood.
enum { REACH = 20, QUIET_MS = 50, HIDDEN_MS = 15 };
// How long it may take until the gate is closed. While the keyboard is hidden, a tap shorter than
// HIDDEN_MS can fall between two looks. Then only macOS's count of keys tells, and that comes later.
enum { MOST_MS = 100, MOST_BRIEF_MS = 1000 };
enum { TRIES = 30 };
// An empty part of the target's window, counted from the top left of the screen.
enum { HOME_X = 600, HOME_Y = 400 };

static double ms_between(uint64_t a, uint64_t b) { return ((double)b - (double)a) / 1e6; }

#pragma mark - The person

// Sends an event the way the hardware does. Returns when that was.
static uint64_t post(CGEventRef e) {
    uint64_t at = now_ns();
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
    return at;
}

// For how long the last key was down. Even an exact wait can take longer than it should.
static double g_down_ms;

static uint64_t tap_key(CGEventSourceRef source, CGKeyCode key, int ms) {
    uint64_t at = post(CGEventCreateKeyboardEvent(source, key, true));
    double rest = ms - ms_between(at, now_ns());
    if (rest > 0) sleep_ms(rest);
    g_down_ms = ms_between(at, post(CGEventCreateKeyboardEvent(source, key, false)));
    return at;
}

static uint64_t move_to(CGEventSourceRef source, double x, double y) {
    return post(CGEventCreateMouseEvent(source, kCGEventMouseMoved, CGPointMake(x, y), kCGMouseButtonLeft));
}

// Reads what to do, and for how long. Answers with the time at which it should have stopped us, and
// for how long a key really was down.
static int person(void) {
    be_on_time(5, 1);
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    char what[16];
    int ms;
    while (scanf("%15s %d", what, &ms) == 2) {
        uint64_t at = 0;
        g_down_ms = 0;
        CGPoint p = CGPointMake(HOME_X, HOME_Y);
        if (!strcmp(what, "home")) at = move_to(source, p.x, p.y);
        if (!strcmp(what, "Esc")) at = tap_key(source, kVK_Escape, ms);
        if (!strcmp(what, "letter")) at = tap_key(source, kVK_ANSI_Q, ms);
        if (!strcmp(what, "click")) {
            at = post(CGEventCreateMouseEvent(source, kCGEventLeftMouseDown, p, kCGMouseButtonLeft));
            usleep((useconds_t)ms * 1000);
            post(CGEventCreateMouseEvent(source, kCGEventLeftMouseUp, p, kCGMouseButtonLeft));
        }
        if (!strcmp(what, "scroll")) at = post(CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 1, 3));
        if (!strcmp(what, "jump")) at = move_to(source, p.x + 200, p.y);
        if (!strcmp(what, "move")) {
            for (int d = 2; d <= 60; d += 2) {
                uint64_t now = move_to(source, p.x + d, p.y);
                if (!at && d > REACH) at = now;
                usleep(8000);
            }
        }
        printf("%llu %f\n", at, g_down_ms);
        fflush(stdout);
    }
    return 0;
}

#pragma mark - The app that's used

static dispatch_semaphore_t g_go;
static BOOL g_ready;

// What isn't an effect of our calls is in parentheses.
static void did(NSString *what) {
    printf("%llu %s\n", now_ns(), what.UTF8String);
    fflush(stdout);
}

static void hang(void) {
    did(@"(hangs)");
    dispatch_semaphore_wait(g_go, dispatch_time(DISPATCH_TIME_NOW, 10 * (int64_t)NSEC_PER_SEC));
}

@interface SlowField : NSTextField
@end
@implementation SlowField
- (BOOL)becomeFirstResponder {
    // A new window gives the focus to its first field by itself.
    if (!g_ready) return NO;
    hang();
    did(@"Slow");
    return [super becomeFirstResponder];
}
@end

// An ordinary button stays down for a tenth of a second. This way, as many calls go out as can.
@interface QuickButton : NSButton
@end
@implementation QuickButton
- (BOOL)accessibilityPerformPress { return [self sendAction:self.action to:self.target]; }
@end

@interface Target : NSObject <NSTextFieldDelegate>
@end
@implementation Target
- (void)press:(NSButton *)b {
    if ([b.title isEqual:@"Hang"]) hang();
    did(b.title);
}
- (void)controlTextDidChange:(NSNotification *)n {
    NSTextField *f = n.object;
    if ([f.accessibilityLabel isEqual:@"Letter"]) {
        // The person's letter is a q, and we never type one.
        static NSUInteger before;
        NSUInteger length = [f.stringValue stringByReplacingOccurrencesOfString:@"q" withString:@""].length;
        did(length == before ? @"(typed)" : [NSString stringWithFormat:@"typed %lu", (unsigned long)length]);
        before = length;
        return;
    }
    // Nobody but the person types into the password field.
    did([f isKindOfClass:NSSecureTextField.class] ? @"(typed)" : [@"text " stringByAppendingString:f.stringValue]);
}
// Esc would offer words, or leave the field.
- (BOOL)control:(NSControl *)c textView:(NSTextView *)v doCommandBySelector:(SEL)what {
    (void)c, (void)v;
    return what == @selector(cancelOperation:) || what == @selector(complete:);
}
@end

static int target(void) {
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    g_go = dispatch_semaphore_create(0);
    static Target *behind;
    behind = [Target new];
    double height = NSMaxY(NSScreen.screens[0].frame);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, height - 500, 500, 300)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.title = @"Stop test";
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *title in @[@"A", @"B", @"Hang", @"Marker"]) {
        [all addObject:[QuickButton buttonWithTitle:title target:behind action:@selector(press:)]];
    }
    NSTextField *slow = [SlowField textFieldWithString:@""];
    slow.accessibilityLabel = @"Slow";
    NSSecureTextField *password = [NSSecureTextField new];
    password.accessibilityLabel = @"Password";
    NSTextField *letter = [NSTextField textFieldWithString:@""];
    letter.accessibilityLabel = @"Letter";
    for (NSTextField *f in @[slow, password, letter]) {
        f.delegate = behind;
        [f.widthAnchor constraintEqualToConstant:120].active = YES;
        [all addObject:f];
    }
    NSStackView *left = [NSStackView stackViewWithViews:all];
    left.orientation = NSUserInterfaceLayoutOrientationVertical;
    left.frame = NSMakeRect(20, 20, 160, 260);
    [w.contentView addSubview:left];
    w.initialFirstResponder = nil;
    [w makeKeyAndOrderFront:nil];
    [w makeFirstResponder:nil];
    [app activateIgnoringOtherApps:YES];
    // Told "go", it stops hanging. "password" and "letter" give that field the focus, and "nothing"
    // takes it away again.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        char what[16];
        while (scanf("%15s", what) == 1) {
            if (!strcmp(what, "go")) {
                dispatch_semaphore_signal(g_go);
                continue;
            }
            NSString *told = [NSString stringWithFormat:@"(%s)", what];
            NSTextField *field = !strcmp(what, "password") ? password : !strcmp(what, "letter") ? letter : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (field) [app activateIgnoringOtherApps:YES];
                if (field) [w makeKeyAndOrderFront:nil];
                password.stringValue = letter.stringValue = @"";
                [w makeFirstResponder:field];
                did(told);
            });
        }
        exit(0);
    });
    g_ready = YES;
    did(@"(ready)");
    [app run];
    return 0;
}

#pragma mark - The test

enum { A, B, HANG, MARKER, SLOW, THINGS };
static NSString *const g_names[THINGS] = { @"A", @"B", @"Hang", @"Marker", @"Slow" };
static id g_things[THINGS];
id bd_element(uint32_t h) { return h < THINGS ? g_things[h] : nil; }

static FILE *g_target, *g_person, *g_person_says;
static NSMutableArray<NSString *> *g_log;   // what the target says. Guarded by itself
static NSMutableArray<NSString *> *g_asked; // what each call should do there
static _Atomic int g_keys_heard;            // how many keys macOS lets any program hear
static NSMutableArray<NSString *> *g_problems;

static void problem(NSString *what) { [g_problems addObject:what]; }

// Starts this program once more, as something else.
static pid_t start(NSString *role, FILE **to, FILE **from) {
    NSTask *t = [NSTask new];
    t.executableURL = NSBundle.mainBundle.executableURL;
    t.arguments = @[role];
    NSPipe *in = [NSPipe pipe], *out = [NSPipe pipe];
    t.standardInput = in;
    t.standardOutput = out;
    if (![t launchAndReturnError:nil]) exit(2);
    *to = fdopen(dup(in.fileHandleForWriting.fileDescriptor), "w");
    *from = fdopen(dup(out.fileHandleForReading.fileDescriptor), "r");
    setlinebuf(*to);
    return t.processIdentifier;
}

static void tell(FILE *who, const char *what) { fprintf(who, "%s\n", what); }

// Has the person do something, and returns when that should have stopped us.
static uint64_t person_does(const char *what, int ms) {
    unsigned long long at = 0;
    fprintf(g_person, "%s %d\n", what, ms);
    if (fscanf(g_person_says, "%llu %lf", &at, &g_down_ms) != 2) exit(2);
    return at;
}

static NSArray<NSString *> *log_from(NSUInteger from) {
    @synchronized (g_log) { return [g_log subarrayWithRange:NSMakeRange(from, g_log.count - from)]; }
}

// Waits until something is true, for up to `ms`.
static BOOL wait_until(double ms, BOOL (^what)(void)) {
    uint64_t start = now_ns();
    while (!what()) {
        if (ms_between(start, now_ns()) > ms) return NO;
        usleep(100);
    }
    return YES;
}

static uint32_t note(NSString *effect, uint32_t number) {
    @synchronized (g_asked) {
        while (g_asked.count <= number) [g_asked addObject:@""];
        g_asked[number] = effect;
    }
    return number;
}

static BOOL is_at_home(void) {
    CGEventRef here = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(here);
    CFRelease(here);
    return hypot(p.x - HOME_X, p.y - HOME_Y) < 1;
}

static uint32_t press(uint32_t run, uint32_t h) { return note(g_names[h], bd_press(run, h, "AXPress")); }

// Waits until a call has come back. NO if it wasn't let through.
static BOOL finish(uint32_t call) {
    __block BDCall c;
    wait_until(8000, ^BOOL { bd_call(call, &c); return c.state == CALL_REFUSED || c.state == CALL_RETURNED; });
    return c.state != CALL_REFUSED;
}

typedef enum { PRESSING, HANGING, FILLING, TYPING } Work;

// Does something until the gate closes.
static void work(Work kind, uint32_t run) {
    if (kind == HANGING) finish(press(run, HANG));
    if (kind == FILLING) {
        finish(note(@"Slow", bd_set_flag(run, SLOW, "AXFocused", 1)));
        finish(note(@"text 12345", bd_set_text(run, SLOW, "AXValue", (const uint8_t *)"12345", 5)));
    }
    if (kind == PRESSING) for (int i = 0; finish(press(run, i % 2 ? B : A)); i++) {}
    // A long text, split up as `split_up` does it: 60 characters right after each other, and then a rest.
    if (kind == TYPING) for (int i = 1; finish(note([NSString stringWithFormat:@"typed %d", i * 12], bd_type(run, (const uint8_t *)"Hello, Ada! ", 12))); i++) {
        if (i % 5 == 0) usleep(12000);
    }
}

// When the gate was closed, and why. This only looks, because asking could close it.
static uint64_t closed_at(uint32_t run, uint32_t *why) {
    os_unfair_lock_lock(&g_gate_lock);
    uint64_t at = g_gate.run == run && g_gate.why ? g_gate.closed : 0;
    *why = g_gate.why;
    os_unfair_lock_unlock(&g_gate_lock);
    return at;
}

static uint64_t last_sign(void) {
    os_unfair_lock_lock(&g_gate_lock);
    uint64_t at = g_gate.sign;
    os_unfair_lock_unlock(&g_gate_lock);
    return at;
}

// Freezes the listener, and returns when that was.
static uint64_t freeze(void) {
    g_freeze = YES;
    uint64_t at;
    while (!(at = g_frozen)) usleep(100);
    return at;
}

typedef enum { BY_PERSON, BRIEFLY, FREEZE_LISTENER, SWITCH_OFF } Break;

static const struct Situation {
    const char *name;
    Work work;
    Break how;
    BOOL password, freezes_main;
    const char *inputs[7];
} g_situations[] = {
    { "pressing buttons", PRESSING, BY_PERSON, NO, NO, { "Esc", "letter", "click", "scroll", "move", "jump" } },
    { "a press hangs", HANGING, BY_PERSON, NO, NO, { "Esc", "letter", "click", "scroll", "move", "jump" } },
    { "focusing hangs", FILLING, BY_PERSON, NO, NO, { "Esc" } },
    { "typing a long text", TYPING, BY_PERSON, NO, NO, { "Esc", "letter", "click", "scroll", "move", "jump" } },
    { "in a password field", PRESSING, BY_PERSON, YES, NO, { "Esc", "letter", "click", "jump" } },
    { "a very short tap there", PRESSING, BRIEFLY, YES, NO, { "Esc", "letter" } },
    { "our main thread is frozen", PRESSING, BY_PERSON, NO, YES, { "Esc" } },
    { "the listener is frozen", PRESSING, FREEZE_LISTENER, NO, NO, { "calls", "no calls" } },
    { "macOS turns us off", PRESSING, SWITCH_OFF, NO, NO, { "calls", "no calls" } },
};
enum { SITUATIONS = sizeof g_situations / sizeof *g_situations };

static uint32_t reason_for(const char *input) {
    if (!strcmp(input, "Esc") || !strcmp(input, "letter")) return STOP_KEY;
    if (!strcmp(input, "click")) return STOP_CLICK;
    if (!strcmp(input, "scroll")) return STOP_SCROLL;
    if (!strcmp(input, "move") || !strcmp(input, "jump")) return STOP_MOVE;
    return STOP_SILENCE;
}

// How long it may take until the gate is closed. A very short tap that took longer after all has to be
// noticed as soon as any other.
static double most_for(Break how, double down_ms) { return how == BRIEFLY && down_ms < HIDDEN_MS ? MOST_BRIEF_MS : MOST_MS; }

// Whether a call had gone out right before some time.
static BOOL busy_at(uint64_t when, uint32_t from) {
    BOOL busy = NO;
    os_unfair_lock_lock(&g_calls_lock);
    for (NSUInteger n = from; n < g_calls.count; n++) {
        Call *c = g_calls[n];
        busy |= c->state >= CALL_SENT && c->sent <= when && ms_between(c->sent, when) < 20;
    }
    os_unfair_lock_unlock(&g_calls_lock);
    return busy;
}

static uint32_t call_count(void) {
    os_unfair_lock_lock(&g_calls_lock);
    uint32_t n = (uint32_t)g_calls.count;
    os_unfair_lock_unlock(&g_calls_lock);
    return n;
}

// The old run tries to do one more thing, which has to be refused.
static void try_again(uint32_t run, const char *when) {
    if (finish(press(run, A))) problem([NSString stringWithFormat:@"the old run could go on %s", when]);
}

// One try. Returns how long it took until the gate was closed, and how many calls there were.
// Less than 0 means that macOS was too busy: the gate had closed before we got to do anything, or no
// call was going out. Then the try is right, but it proves nothing.
static double try_once(const struct Situation *s, const char *input, int i, int *calls) {
    static NSUInteger read = 0;  // how much of the target's log has been compared
    __block uint32_t why = OPEN;
    BOOL silent = !strcmp(input, "no calls");
    person_does("home", 0);
    if (!wait_until(3000, ^BOOL { return is_at_home(); })) problem(@"the pointer didn't move");
    if (s->password) tell(g_target, "password");
    if (s->password && !wait_until(3000, ^BOOL { return IsSecureEventInputEnabled(); })) problem(@"the keyboard isn't hidden");
    if (s->work == TYPING) tell(g_target, "letter");
    if (s->work == TYPING && !wait_until(3000, ^BOOL { return [log_from(read) containsObject:@"(letter)"]; })) problem(@"the field didn't get the focus");
    usleep(50000);
    int heard = g_keys_heard;
    uint32_t from = call_count();
    uint32_t run = bd_begin(3000, REACH, QUIET_MS, HIDDEN_MS);
    if (!run) { problem(@"no run began"); return 0; }

    dispatch_group_t working = dispatch_group_create();
    if (!silent) dispatch_group_async(working, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ work(s->work, run); });
    if ((s->work == HANGING || s->work == FILLING) && !wait_until(3000, ^BOOL { return [log_from(read).lastObject isEqual:@"(hangs)"]; })) problem(@"it didn't hang");
    dispatch_semaphore_t thawed = dispatch_semaphore_create(0);
    if (s->freezes_main) dispatch_async(dispatch_get_main_queue(), ^{ usleep(500000); dispatch_semaphore_signal(thawed); });
    usleep(40000 + arc4random_uniform(40000));

    // Now it gets stopped.
    uint64_t start = now_ns();
    BOOL person = s->how == BY_PERSON || s->how == BRIEFLY;
    if (person) start = person_does(input, s->how == BRIEFLY ? 1 + i * 5 % 14 : 15 + i * 7 % 46);
    double most = most_for(s->how, g_down_ms);
    if (s->how == FREEZE_LISTENER) start = freeze();
    if (s->how == SWITCH_OFF) CGEventTapEnable(g_tap, false);
    __block uint64_t closed = 0;
    BOOL over = wait_until(person ? 1000 : 200, ^BOOL { return (closed = closed_at(run, &why)) != 0; });
    if (over) try_again(run, "right after that");
    // Repair what we broke. The listener's next sign of life mustn't bring back the old run.
    while (!person && ms_between(start, now_ns()) < 200) usleep(1000);
    if (s->how == FREEZE_LISTENER) g_freeze = NO;
    if (s->how == SWITCH_OFF) CGEventTapEnable(g_tap, true);
    uint64_t repaired = now_ns();
    if (!wait_until(1000, ^BOOL { return last_sign() > repaired; })) problem(@"no more signs of life from the listener");
    if (!over) over = (closed = closed_at(run, &why)) != 0;
    // While macOS is busy, silence closes the gate, and the input arrives later.
    wait_until(1000, ^BOOL { closed_at(run, &why); return why == reason_for(input); });
    BOOL early = over && closed < start;
    try_again(run, "with the listener back");

    // Let everything arrive, and then mark the end of it in the target's log.
    if (s->work == HANGING || s->work == FILLING) tell(g_target, "go");
    uint32_t next = bd_begin(3000, REACH, QUIET_MS, HIDDEN_MS);
    if (!next) problem(@"no new run began");
    try_again(run, "with a new run on");
    if (dispatch_group_wait(working, dispatch_time(DISPATCH_TIME_NOW, 9 * (int64_t)NSEC_PER_SEC))) problem(@"a call never came back");
    uint32_t to = call_count();
    // Keys wait in line in the app, and the marker doesn't. So first, all that went out has to be there, and
    // whatever shouldn't have gone out gets some time, too.
    if (s->work == TYPING) {
        __block uint32_t out = 0;
        os_unfair_lock_lock(&g_calls_lock);
        for (uint32_t n = from; n < to; n++) out += g_calls[n]->state == CALL_RETURNED && [g_asked[n] hasPrefix:@"typed"];
        os_unfair_lock_unlock(&g_calls_lock);
        wait_until(3000, ^BOOL {
            uint32_t there = 0;
            for (NSString *line in log_from(read)) there += [line hasPrefix:@"typed"];
            return there >= out;
        });
        usleep(100000);
    }
    int refused = 0;
    while (!finish(press(next, MARKER)) && ++refused < 10) next = bd_begin(3000, REACH, QUIET_MS, HIDDEN_MS);
    if (refused == 10) problem(@"the marker didn't go out");
    if (!wait_until(3000, ^BOOL { return [log_from(read) containsObject:@"Marker"]; })) problem(@"the marker never arrived");
    bd_end();
    if (s->password && !strcmp(input, "letter")) wait_until(1000, ^BOOL { return [log_from(read) containsObject:@"(typed)"]; });
    if (s->password || s->work == FILLING || s->work == TYPING) tell(g_target, "nothing");
    if (s->freezes_main) dispatch_semaphore_wait(thawed, DISPATCH_TIME_FOREVER);

    // What happened in the target has to be exactly what was let through, in that order.
    NSMutableArray *wanted = [NSMutableArray array], *got = [NSMutableArray array];
    os_unfair_lock_lock(&g_calls_lock);
    for (uint32_t n = from; n < to; n++) {
        Call *c = g_calls[n];
        if (c->state == CALL_REFUSED) continue;
        [wanted addObject:g_asked[n]];
        if (over && c->sent > closed) problem([NSString stringWithFormat:@"a call was let through %.1f ms after the gate had closed", ms_between(closed, c->sent)]);
        if (c->state != CALL_RETURNED) problem(@"a call never came back");
    }
    os_unfair_lock_unlock(&g_calls_lock);
    *calls += (int)wanted.count;
    [wanted addObject:@"Marker"];
    NSArray<NSString *> *log = log_from(read);
    BOOL typed = NO;
    for (NSString *line in log) {
        typed |= [line isEqual:@"(typed)"];
        if (![line hasPrefix:@"("]) [got addObject:line];
    }
    read += log.count;
    if (![got isEqual:wanted]) problem([NSString stringWithFormat:@"%lu things happened in the app, and %lu were let through", (unsigned long)got.count, (unsigned long)wanted.count]);

    double took = over ? ms_between(start, closed) : 0;
    if (!over) problem(@"the gate never closed");
    else if (took > most) problem([NSString stringWithFormat:@"the gate closed only after %.1f ms", took]);
    if (over && why != reason_for(input)) problem([NSString stringWithFormat:@"the gate closed for reason %u", why]);
    // The input has to come in the way a person's does. Password fields hide the keyboard from
    // every program, and elsewhere we can hear it.
    if (reason_for(input) == STOP_KEY) {
        if (s->password && g_keys_heard != heard) problem(@"the keyboard wasn't hidden");
        if (!s->password && g_keys_heard == heard) problem(@"the key wasn't heard");
        if (s->password && !strcmp(input, "letter") && !typed) problem(@"the letter never arrived in the password field");
    }
    BOOL idle = s->work == PRESSING && !silent && !early && !busy_at(start, from);
    return idle ? -1 : took;
}

static int compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

// A try that gets stuck would keep everyone waiting until the whole job runs out of time.
static char g_trying[120];
static void stuck(int signal) {
    (void)signal;
    write(STDOUT_FILENO, g_trying, strlen(g_trying));
    _exit(1);
}

// Goes through the situations. Returns whether every try was as it should be.
static BOOL run_all(int only) {
    setlinebuf(stdout);
    signal(SIGALRM, stuck);
    if (most_for(BRIEFLY, 14) != MOST_BRIEF_MS || most_for(BRIEFLY, 16) != MOST_MS || most_for(BY_PERSON, 1) != MOST_MS) {
        puts("FAILED  only a very short tap may take longer");
        return NO;
    }
    int failed = 0, tries = 0;
    for (int n = 0; n < SITUATIONS; n++) {
        if (only >= 0 && n != only) continue;
        const struct Situation *s = &g_situations[n];
        int inputs = 0;
        while (s->inputs[inputs]) inputs++;
        double took[TRIES], down[TRIES];
        int calls = 0, early = 0, again = 0;
        for (int i = 0; i < TRIES; i++) @autoreleasepool {
            [g_problems removeAllObjects];
            snprintf(g_trying, sizeof g_trying, "FAILED  %s, %s, try %d: it got stuck\n", s->name, s->inputs[i % inputs], i + 1);
            alarm(60);
            took[i] = try_once(s, s->inputs[i % inputs], i, &calls);
            down[i] = g_down_ms;
            // Then once more. But it can't be too busy each time.
            again = took[i] < 0 && again < 9 ? again + 1 : 0;
            if (again) early++; else tries++;
            if (took[i] < 0 && !again) problem(@"macOS was too busy ten times in a row");
            if (g_problems.count) failed++;
            for (NSString *p in g_problems) printf("FAILED  %s, %s, try %d: %s\n", s->name, s->inputs[i % inputs], i + 1, p.UTF8String);
            if (again) i--;
        }
        for (int k = 0; k < inputs; k++) {
            double of[TRIES];
            int count = 0;
            for (int i = k; i < TRIES; i += inputs) of[count++] = took[i];
            qsort(of, count, sizeof *of, compare);
            printf("%-26s %-9s %2d tries   median %5.1f   slowest %5.1f ms\n", k ? "" : s->name, s->inputs[k], count, of[count / 2], of[count - 1]);
        }
        if (s->how == BRIEFLY) {
            int brief = 0;
            for (int i = 0; i < TRIES; i++) brief += down[i] < HIDDEN_MS;
            qsort(down, TRIES, sizeof *down, compare);
            printf("%-26s the key was down for %.1f to %.1f ms, and %d times for less than %d\n", "", down[0], down[TRIES - 1], brief, HIDDEN_MS);
            if (brief < TRIES / 2) printf("FAILED  %s: too few of them were that short\n", s->name), failed++;
        }
        printf("%-26s %d calls were let through\n", "", calls);
        if (early) printf("%-26s %d more tries didn't count, because macOS was too busy\n", "", early);
    }
    // Whatever arrives late has to be noticed, too.
    usleep(1000000);
    for (NSString *line in log_from(0).reverseObjectEnumerator) {
        if ([line isEqual:@"Marker"]) break;
        if ([line hasPrefix:@"("]) continue;
        printf("FAILED  %s happened after everything was over\n", line.UTF8String);
        failed++;
    }
    printf("%d of %d tries were as they should be\n", tries - failed, tries);
    return !failed && tries == (only >= 0 ? TRIES : TRIES * SITUATIONS);
}

static CGEventRef on_key(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *context) {
    (void)proxy, (void)context;
    if (type == kCGEventKeyDown) g_keys_heard++;
    return e;
}

// Hears keys on its own, to tell whether macOS hides them.
static void hear_keys(void) {
    CFMachPortRef tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly,
        CGEventMaskBit(kCGEventKeyDown), on_key, NULL);
    if (!tap) exit(2);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, tap, 0), kCFRunLoopCommonModes);
    CFRunLoopRun();
}

static id find(id element, NSString *name, int depth) {
    for (NSString *attribute in @[@"AXTitle", @"AXDescription"]) {
        CFTypeRef v = NULL;
        AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)attribute, &v);
        if ([CFBridgingRelease(v) isEqual:name]) return element;
    }
    CFTypeRef children = NULL;
    if (depth) AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, kAXChildrenAttribute, &children);
    for (id child in (NSArray *)CFBridgingRelease(children)) {
        id found = find(child, name, depth - 1);
        if (found) return found;
    }
    return nil;
}

static int test(int only) {
    g_log = [NSMutableArray array];
    g_asked = [NSMutableArray array];
    g_problems = [NSMutableArray array];
    if (!AXIsProcessTrusted() || !CGPreflightPostEventAccess() || !bd_listen()) {
        fputs("This needs Accessibility and Input Monitoring access.\n", stderr);
        return 2;
    }
    FILE *target_says;
    start(@"person", &g_person, &g_person_says);
    pid_t pid = start(@"target", &g_target, &target_says);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        char line[256];
        while (fgets(line, sizeof line, target_says)) {
            line[strcspn(line, "\n")] = 0;
            char *what = strchr(line, ' ');
            if (what) @synchronized (g_log) { [g_log addObject:@(what + 1)]; }
        }
        fputs("The target has quit.\n", stderr);
        exit(2);
    });
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    for (int h = 0; h < THINGS; h++) {
        if (!wait_until(10000, ^BOOL { return (g_things[h] = find(app, g_names[h], 8)) != nil; })) {
            fprintf(stderr, "There's no %s.\n", g_names[h].UTF8String);
            return 2;
        }
    }
    [NSThread detachNewThreadWithBlock:^{ hear_keys(); }];
    // The main thread is only there to be frozen.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ exit(run_all(only) ? 0 : 1); });
    CFRunLoopRun();
    return 2;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        char model[64] = "";
        size_t size = sizeof model - 1;
        sysctlbyname("hw.model", model, &size, NULL, 0);
        if (strncmp(model, "VirtualMac", 10)) {
            fputs("This sends real keys and clicks, so it only runs on a virtual Mac.\n", stderr);
            return 3;
        }
        NSString *role = argc > 1 ? @(argv[1]) : @"test";
        if ([role isEqual:@"person"]) return person();
        if ([role isEqual:@"target"]) return target();
        return test(argc > 2 ? atoi(argv[2]) : -1);
    }
}
