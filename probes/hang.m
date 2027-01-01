// hang PID SECONDS NAME: asks an app for its role every 20 ms. Once it doesn't answer within
// 300 ms, takes a sample of what it's doing, and says how long it took to come back.
#import <ApplicationServices/ApplicationServices.h>
#import <Foundation/Foundation.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 4) return 2;
        int pid = atoi(argv[1]), n = 0;
        AXUIElementRef app = AXUIElementCreateApplication(pid);
        AXUIElementSetMessagingTimeout(app, 0.3);
        double start = now(), until = start + atof(argv[2]), worst = 0;
        while (now() < until) {
            CFTypeRef role = NULL;
            double t = now();
            AXError e = AXUIElementCopyAttributeValue(app, kAXRoleAttribute, &role);
            if (role) CFRelease(role);
            double took = now() - t;
            if (took > worst) worst = took;
            if (e == kAXErrorCannotComplete && took > 0.25) {
                printf("%.2f s: no answer\n", t - start); fflush(stdout);
                NSString *cmd = [NSString stringWithFormat:@"sample %d 1 1 -mayDie -file out/hang-%s-%d.txt >/dev/null 2>&1", pid, argv[3], n++];
                system(cmd.UTF8String);
                while (now() < until + 10) {
                    role = NULL;
                    e = AXUIElementCopyAttributeValue(app, kAXRoleAttribute, &role);
                    if (role) CFRelease(role);
                    if (e != kAXErrorCannotComplete) break;
                }
                printf("%.2f s: answers again after %.2f s (error %d)\n", now() - start, now() - t, e); fflush(stdout);
            }
            usleep(20000);
        }
        printf("slowest answer %.0f ms\n", worst * 1000);
    }
    return 0;
}
