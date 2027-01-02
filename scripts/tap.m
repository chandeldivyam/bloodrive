// tap.m PID ID: a throwaway that clicks on the element with this identifier. Only on a virtual Mac.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <sys/sysctl.h>

static id get(id e, NSString *name) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &v) == kAXErrorSuccess ? CFBridgingRelease(v) : nil; }
static id find(id e, NSString *wanted, int depth) {
    if ([get(e, @"AXIdentifier") isEqual:wanted]) return e;
    if (depth > 30) return nil;
    for (id c in get(e, @"AXChildren")) { id found = find(c, wanted, depth + 1); if (found) return found; }
    return nil;
}
int main(int argc, char **argv) { @autoreleasepool {
    int vm = 0; size_t size = sizeof vm; sysctlbyname("kern.hv_vmm_present", &vm, &size, NULL, 0);
    if (!vm || argc < 3) { fprintf(stderr, "only on a virtual Mac\n"); return 1; }
    id app = CFBridgingRelease(AXUIElementCreateApplication(atoi(argv[1]))), e = find(app, @(argv[2]), 0);
    if (!e) { printf("no %s\n", argv[2]); return 1; }
    CGPoint p; CGSize s;
    AXValueGetValue((__bridge AXValueRef)get(e, @"AXPosition"), kAXValueTypeCGPoint, &p); AXValueGetValue((__bridge AXValueRef)get(e, @"AXSize"), kAXValueTypeCGSize, &s);
    p.x += s.width / 2; p.y += s.height / 2;
    printf("%s is %.0f x %.0f, enabled %s, clicking at %.0f, %.0f\n", argv[2], s.width, s.height, [[get(e, @"AXEnabled") description] UTF8String], p.x, p.y);
    CGEventType kinds[] = { kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp };
    for (int i = 0; i < 3; i++) { CGEventRef c = CGEventCreateMouseEvent(NULL, kinds[i], p, kCGMouseButtonLeft); CGEventPost(kCGSessionEventTap, c); CFRelease(c); usleep(60000); }
    return 0;
} }
