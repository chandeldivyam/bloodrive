// Prints the tree of an app's front window. Only on a virtual Mac.
#import <ApplicationServices/ApplicationServices.h>
#import <Foundation/Foundation.h>
#include <sys/sysctl.h>

static id get(AXUIElementRef e, NSString *name) {
    CFTypeRef v = NULL;
    AXError err = AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)name, &v);
    if (err) return [NSString stringWithFormat:@"<%d>", err];
    return CFBridgingRelease(v);
}
static NSString *frame(AXUIElementRef e) {
    id v = get(e, @"AXFrame");
    CGRect r = CGRectZero;
    if (CFGetTypeID((__bridge CFTypeRef)v) != AXValueGetTypeID() || !AXValueGetValue((__bridge AXValueRef)v, kAXValueCGRectType, &r)) return @"no frame";
    return [NSString stringWithFormat:@"%.0f,%.0f %.0fx%.0f", r.origin.x, r.origin.y, r.size.width, r.size.height];
}
static NSString *words(id v) { NSString *s = [v description]; return s.length > 40 ? [[s substringToIndex:40] stringByAppendingString:@"…"] : s; }
static int n = 0;
static void show(AXUIElementRef e, int depth) {
    if (n++ > 400 || depth > 14) return;
    id kids = get(e, @"AXChildren"), seen = get(e, @"AXVisibleChildren");
    printf("%*s%s/%s title=%s desc=%s [%s] children=%s visible=%s\n", depth * 2, "", [words(get(e, @"AXRole")) UTF8String], [words(get(e, @"AXSubrole")) UTF8String],
        [words(get(e, @"AXTitle")) UTF8String], [words(get(e, @"AXDescription")) UTF8String], frame(e).UTF8String,
        [kids isKindOfClass:NSArray.class] ? [NSString stringWithFormat:@"%lu", [kids count]].UTF8String : [words(kids) UTF8String],
        [seen isKindOfClass:NSArray.class] ? [NSString stringWithFormat:@"%lu", [seen count]].UTF8String : [words(seen) UTF8String]);
    if (![kids isKindOfClass:NSArray.class]) return;
    int shown = 0;
    for (id k in kids) { if (shown++ > 30) { printf("%*s…\n", depth * 2 + 2, ""); break; } show((__bridge AXUIElementRef)k, depth + 1); }
}
int main(int argc, char **argv) {
    int vm = 0; size_t size = sizeof vm;
    sysctlbyname("kern.hv_vmm_present", &vm, &size, NULL, 0);
    if (!vm) { fprintf(stderr, "only on a virtual Mac\n"); return 1; }
    AXUIElementRef app = AXUIElementCreateApplication(atoi(argv[1]));
    AXUIElementSetMessagingTimeout(app, 3);
    id w = get(app, @"AXFocusedWindow");
    if ([w isKindOfClass:NSString.class]) { id all = get(app, @"AXWindows"); w = [all isKindOfClass:NSArray.class] && [all count] ? all[0] : nil; }
    if (!w) { puts("no window"); return 1; }
    show((__bridge AXUIElementRef)w, 0);
    return 0;
}
