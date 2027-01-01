// How fast does a person's input stop the agent? The main thread is stuck for the whole test, on purpose.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <stdatomic.h>
#import <pthread.h>
#import <spawn.h>
#import "vm_only.h"
extern char **environ;
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER; static bool latched = true; static double latchedAt, lastAdmit; static int admitted, refused; static const char *why = "";
static CFMachPortRef tap; static CGPoint from; static bool haveFrom;
static void latch(const char *w) { pthread_mutex_lock(&gate); if (!latched) { latched = true; latchedAt = now(); why = w; } pthread_mutex_unlock(&gate); }
static bool admit(void) { pthread_mutex_lock(&gate); bool ok = !latched; if (ok) { admitted++; lastAdmit = now(); } else refused++; pthread_mutex_unlock(&gate); return ok; }
static CGEventRef onEvent(CGEventTapProxy p, CGEventType t, CGEventRef e, void *u) {
  if (t == kCGEventTapDisabledByTimeout || t == kCGEventTapDisabledByUserInput) latch("tap off");
  else if (t == kCGEventKeyDown) { if (CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode) == kVK_Escape) latch("esc tap"); }
  else if (t == kCGEventMouseMoved) { CGPoint q = CGEventGetLocation(e); if (!haveFrom) { from = q; haveFrom = true; } else if (hypot(q.x - from.x, q.y - from.y) > 20) latch("mouse"); }
  else latch("button"); return e; }
static void tick(CFRunLoopTimerRef t, void *i) { if (!CGEventTapIsEnabled(tap)) latch("tap off"); if (IsSecureEventInputEnabled() && CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, kVK_Escape)) latch("esc key state"); }
static void *stopThread(void *u) { CGEventMask m = CGEventMaskBit(kCGEventKeyDown)|CGEventMaskBit(kCGEventMouseMoved)|CGEventMaskBit(kCGEventLeftMouseDown)|CGEventMaskBit(kCGEventRightMouseDown)|CGEventMaskBit(kCGEventScrollWheel);
  tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, m, onEvent, NULL); CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, tap, 0), kCFRunLoopCommonModes);
  CFRunLoopAddTimer(CFRunLoopGetCurrent(), CFRunLoopTimerCreate(NULL, 0, 0.010, 0, 0, tick, NULL), kCFRunLoopCommonModes); CFRunLoopRun(); return NULL; }
static id attr(AXUIElementRef e, CFStringRef k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static id button(AXUIElementRef e, NSString *t, int d) { if (d > 6) return nil; if ([attr(e, kAXTitleAttribute) isEqual:t] && [attr(e, kAXRoleAttribute) isEqual:@"AXButton"]) return (__bridge id)e; for (id k in attr(e, kAXChildrenAttribute)) { id r = button((__bridge AXUIElementRef)k, t, d + 1); if (r) return r; } return nil; }
static pid_t appPid;
static void *hands(void *u) { @autoreleasepool { AXUIElementRef app = AXUIElementCreateApplication(appPid); id b = button(app, @"Bump", 0); printf("hands: button %s\n", b ? "found" : "MISSING"); fflush(stdout);
  CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStatePrivate); int n = 0;
  while (1) { if (admit()) { if (++n % 5 == 0) { CGEventRef e = CGEventCreateMouseEvent(s, kCGEventMouseMoved, (CGPoint){300 + n % 300, 500}, 0); CGEventPost(kCGSessionEventTap, e); CFRelease(e); } else if (b) AXUIElementPerformAction((__bridge AXUIElementRef)b, kAXPressAction); } usleep(2000); } } }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
static void person(int kind, int i) { CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStateHIDSystemState); CGEventRef e;
  if (kind == 0) { e = CGEventCreateKeyboardEvent(s, kVK_Escape, true); CGEventPost(kCGHIDEventTap, e); CFRelease(e); usleep(70000); e = CGEventCreateKeyboardEvent(s, kVK_Escape, false); CGEventPost(kCGHIDEventTap, e); CFRelease(e); }
  else if (kind == 1) for (int k = 0; k < 6; k++) { e = CGEventCreateMouseEvent(s, kCGEventMouseMoved, (CGPoint){400 + k * 12 + i, 420}, 0); CGEventPost(kCGHIDEventTap, e); CFRelease(e); usleep(8000); }
  else if (kind == 2) CGEventTapEnable(tap, false);
  CFRelease(s); }
static void trial(const char *name, int kind, int n) { double v[100]; int got = 0, late = 0, missed = 0, acts = 0; const char *w = "";
  for (int i = 0; i < n; i++) { pthread_mutex_lock(&gate); admitted = 0; haveFrom = false; latchedAt = 0; lastAdmit = 0; latched = false; pthread_mutex_unlock(&gate); usleep(60000 + arc4random_uniform(60000));
    __block double t0 = now(); dispatch_async(dispatch_get_global_queue(0, 0), ^{ person(kind, i); });
    while (!latchedAt && now() - t0 < 1000) usleep(200);
    usleep(120000); if (!latchedAt) { missed++; latch("gave up"); } else { v[got++] = latchedAt - t0; if (lastAdmit > latchedAt) late++; w = why; } acts += admitted;
    if (kind == 2) { CGEventTapEnable(tap, true); usleep(30000); } }
  qsort(v, got, sizeof *v, cmp); printf("%-34s n=%d missed=%d | latch p50 %.1f ms, p95 %.1f, max %.1f | actions let through %d, after the latch %d | via %s | secure %d\n", name, n, missed, got ? v[got / 2] : -1, got ? v[(int)(got * .95)] : -1, got ? v[got - 1] : -1, acts, late, w, IsSecureEventInputEnabled()); fflush(stdout); }
int main(int c, char **v) { appPid = atoi(v[1]); const char *child = v[2]; pthread_t a, b, d; pthread_create(&a, NULL, stopThread, NULL); usleep(500000); pthread_create(&b, NULL, hands, NULL); usleep(500000);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ trial("Esc", 0, 30); trial("mouse move", 1, 30); trial("tap switched off", 2, 15);
    pid_t p; char *args[] = {(char *)child, NULL}; posix_spawn(&p, child, NULL, NULL, args, environ); for (int i = 0; i < 100 && !IsSecureEventInputEnabled(); i++) usleep(50000); usleep(500000);
    trial("Esc in a password field", 0, 30); trial("mouse move in a password field", 1, 30); kill(p, SIGKILL); exit(0); });
  (void)d; while (1) pause(); }
