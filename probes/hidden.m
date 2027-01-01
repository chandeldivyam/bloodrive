// A password field hides the keyboard from event taps. What still tells us that a person pressed a key?
//   hidden SECURE_APP
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <spawn.h>
#import "vm_only.h"
extern char **environ;
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
enum { COUNT, STATE, SINCE, SIGNALS };
static const char *names[] = {"count of key presses", "is this key down", "time since a key press"};
static void post(CGEventSourceRef s, int key, bool down, CGEventTapLocation at) { CGEventRef e = CGEventCreateKeyboardEvent(s, key, down); CGEventPost(at, e); CFRelease(e); }
static void round_(const char *who, bool person, int key, int hold, int n) {
  CGEventSourceRef s = CGEventSourceCreate(person ? kCGEventSourceStateHIDSystemState : kCGEventSourceStatePrivate); CGEventTapLocation at = person ? kCGHIDEventTap : kCGSessionEventTap;
  double v[SIGNALS][64]; int seen[SIGNALS] = {0};
  for (int i = 0; i < n; i++) { usleep(40000 + arc4random_uniform(9000));
    uint32_t c0 = CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown); double t0 = now(); bool up = false, got[SIGNALS] = {false};
    post(s, key, true, at);
    // Look every 5 ms, as the stop thread would.
    while (now() - t0 < 160) { double t = now();
      if (!up && t - t0 >= hold) { post(s, key, false, at); up = true; }
      bool is[SIGNALS] = { CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown) != c0, CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, key),
        CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown) * 1000 < now() - t0 + 1 };
      for (int k = 0; k < SIGNALS; k++) if (is[k] && !got[k]) { got[k] = true; v[k][seen[k]++] = now() - t0; }
      double next = up ? 5 : MIN(5, hold - (now() - t0)); if (next > 0) usleep(next * 1000); }
    if (!up) post(s, key, false, at); }
  printf("%-7s %-4s held %2d ms:", who, key == 53 ? "Esc" : "a", hold);
  for (int k = 0; k < SIGNALS; k++) { qsort(v[k], seen[k], sizeof(double), cmp); printf("  %s %2d/%d", names[k], seen[k], n); if (seen[k]) printf(" (median %.0f, slowest %.0f ms)", v[k][seen[k] / 2], v[k][seen[k] - 1]); }
  printf("\n"); fflush(stdout); CFRelease(s); }
int main(int c, char **v) { (void)c; @autoreleasepool {
  double t = now(); for (int i = 0; i < 1000; i++) { CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown); CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, 53); } printf("asking for both costs %.4f ms\n", (now() - t) / 1000);
  puts("-- keyboard visible"); round_("person", true, 53, 20, 15);
  pid_t pid; char *args[] = {v[1], NULL}; posix_spawn(&pid, v[1], NULL, NULL, args, environ); for (int i = 0; i < 100 && !IsSecureEventInputEnabled(); i++) usleep(50000); usleep(400000);
  printf("-- keyboard hidden: %d\n", IsSecureEventInputEnabled());
  int holds[] = {2, 10, 20, 60}; for (int h = 0; h < 4; h++) { round_("person", true, 53, holds[h], 20); round_("person", true, 0, holds[h], 20); }
  round_("us", false, 53, 20, 20); round_("us", false, 0, 20, 20); printf("-- still hidden: %d\n", IsSecureEventInputEnabled()); kill(pid, SIGKILL); } }
