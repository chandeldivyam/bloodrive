// While a password field hides the keyboard, can any key still stop us? Looks at every key's
// state every 5 ms, the way the stop thread would.   anykey SECURE_APP
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <mach/mach.h>
#import <pthread.h>
#import <mach/thread_policy.h>
#import <mach/mach_time.h>
#import <spawn.h>
#import <stdatomic.h>
#import "vm_only.h"
extern char **environ;
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
static bool base[128]; static _Atomic double seen_at; static _Atomic int seen_key; static _Atomic bool armed; static _Atomic double worst_gap; static _Atomic long polls;
static bool down(int k) { return CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, k); }
static void *watch(void *rt) {
  if (rt) { mach_timebase_info_data_t t; mach_timebase_info(&t); double ms = 1e6 * t.denom / t.numer; thread_time_constraint_policy_data_t p = { .period = 5 * ms, .computation = 1 * ms, .constraint = 3 * ms, .preemptible = 1 };
    kern_return_t r = thread_policy_set(mach_thread_self(), THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&p, THREAD_TIME_CONSTRAINT_POLICY_COUNT); printf("real-time thread: %s\n", r ? "no" : "yes"); }
  else pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
  double last = now(); while (1) { double t = now(); if (t - last > worst_gap) worst_gap = t - last; last = t; polls++;
    if (armed && seen_at == 0) for (int k = 0; k < 128; k++) if (!base[k] && down(k)) { seen_key = k; seen_at = now(); break; }
    usleep(5000); } return NULL; }
static void post(CGEventSourceRef s, int key, bool d, CGEventTapLocation at) { CGEventRef e = CGEventCreateKeyboardEvent(s, key, d); CGEventPost(at, e); CFRelease(e); }
static void taps(int hold, int n) { CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStateHIDSystemState); int keys[] = {53, 0, 11, 49, 36, 123, 48, 18, 40, 111}; double v[200]; int got = 0, right = 0;
  for (int i = 0; i < n; i++) { usleep(60000 + arc4random_uniform(9000)); for (int k = 0; k < 128; k++) base[k] = down(k); seen_at = 0; armed = true; int key = keys[i % 10]; double t = now(); post(s, key, true, kCGHIDEventTap); usleep(hold * 1000); post(s, key, false, kCGHIDEventTap);
    while (seen_at == 0 && now() - t < 150) usleep(1000); armed = false; if (seen_at > 0) { v[got++] = seen_at - t; right += seen_key == key; } }
  qsort(v, got, sizeof(double), cmp); printf("  held %2d ms: noticed %d of %d, as the right key %d", hold, got, n, right); if (got) printf(", median %.0f ms, p95 %.0f, slowest %.0f", v[got / 2], v[(int)(got * .95)], v[got - 1]); printf("\n"); fflush(stdout); CFRelease(s); }
static void ours(int n) { CGEventSourceRef s = CGEventSourceCreate(kCGEventSourceStatePrivate); usleep(300000); for (int k = 0; k < 128; k++) base[k] = down(k); seen_at = 0; armed = true; for (int i = 0; i < n; i++) { int key = i % 48; if (key == 36 || key == 10) continue; post(s, key, true, kCGSessionEventTap); usleep(8000); post(s, key, false, kCGSessionEventTap); usleep(4000); }
  usleep(200000); armed = false; printf("  our own typing, %d keys: %s\n", n, seen_at > 0 ? "taken for a person" : "never taken for a person"); if (seen_at > 0) printf("    key %d\n", seen_key); CFRelease(s); }
int main(int c, char **v) { setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool {
  double t = now(); int x = 0; for (int i = 0; i < 300; i++) for (int k = 0; k < 128; k++) x += down(k); printf("looking at all 128 keys costs %.3f ms (%d)\n", (now() - t) / 300, x);
  pid_t pid; char *args[] = {v[1], NULL}; posix_spawn(&pid, v[1], NULL, NULL, args, environ); for (int i = 0; i < 100 && !IsSecureEventInputEnabled(); i++) usleep(50000); usleep(500000);
  pthread_t th; long rt = c > 2 && strcmp(v[2], "realtime") == 0; printf("-- %s, keyboard hidden: %d\n", rt ? "real-time thread" : "ordinary thread", IsSecureEventInputEnabled()); pthread_create(&th, NULL, watch, (void *)rt); usleep(100000); taps(15, 50); taps(30, 50); taps(60, 50); ours(200); printf("  longest gap between two looks %.1f ms, %ld looks\n", worst_gap, polls);
  printf("-- still hidden: %d\n", IsSecureEventInputEnabled()); kill(pid, SIGKILL); } }
