// A worker thread signals Blood's window loop through a pipe, as the model, voice and accessibility workers would.
#import <AppKit/AppKit.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
static int fds[2]; static _Atomic(double) sent; static double lat[256]; static int n, want, frontBad; static _Atomic int total;
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static void *work(void *u) { usleep(1500000); for (int i = 0; i < want; i++) { sent = now(); write(fds[1], "x", 1); total++; usleep(20000 + arc4random_uniform(60000)); } return NULL; }
int32_t wk_start(int32_t count) { want = count; pipe(fds); fcntl(fds[0], F_SETFL, O_NONBLOCK); pthread_t t; pthread_create(&t, NULL, work, NULL); return fds[0]; }
static int cmp(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return x < y ? -1 : x > y; }
int32_t wk_drain(void) { char b[64]; ssize_t k; int got = 0; while ((k = read(fds[0], b, sizeof b)) > 0) got += k; if (got && n < 256) lat[n++] = now() - sent; if ([NSApp isActive]) frontBad++; 
  if (n == want) { qsort(lat, n, sizeof *lat, cmp); printf("wake: %d signals, p50 %.2f ms, p95 %.2f, max %.2f | windows %lu, took keyboard focus %d times\n", n, lat[n/2], lat[(int)(n*.95)], lat[n-1], NSApp.windows.count, frontBad); fflush(stdout); } return n; }
