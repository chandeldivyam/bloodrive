// chain PID MS: follows the largest child down from the window, and prints that path whenever it changes.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id attr(AXUIElementRef e, NSString *k, AXError *er) { CFTypeRef v = NULL; AXError r = AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)k, &v); if (er) *er = r; return r == 0 ? CFBridgingRelease(v) : nil; }
static CGRect frame(AXUIElementRef e) { CGRect r = CGRectZero; id f = attr(e, @"AXFrame", NULL); if (f) AXValueGetValue((__bridge AXValueRef)f, kAXValueTypeCGRect, &r); return r; }
int main(int c, char **v) { (void)c; setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool {
  AXUIElementRef app = AXUIElementCreateApplication(atoi(v[1])); double t0 = now(), limit = atof(v[2]); AXUIElementSetMessagingTimeout(app, 1);
  NSString *prev = @""; int looks = 0;
  while (now() - t0 < limit) { @autoreleasepool { looks++; attr(app, @"AXRole", NULL);
    id e = attr(app, @"AXFocusedWindow", NULL) ?: attr(app, @"AXMainWindow", NULL) ?: [attr(app, @"AXWindows", NULL) firstObject];
    NSMutableString *s = [NSMutableString string]; double t = now() - t0; int depth = 0;
    while (e && depth++ < 12) { AXUIElementRef x = (__bridge AXUIElementRef)e; AXError er, re; NSString *role = attr(x, @"AXRole", &re); NSArray *kids = attr(x, @"AXChildren", &er); CGRect r = frame(x);
      CFArrayRef names = NULL; AXUIElementCopyAttributeNames(x, &names); bool web = names && [(__bridge NSArray *)names containsObject:@"AXDOMIdentifier"]; if (names) CFRelease(names);
      [s appendFormat:@"\n      %@(%d) %.0fx%.0f kids=%lu/%d%s%@", role, re, r.size.width, r.size.height, kids.count, er, web ? " WEB" : "", [role isEqual:@"AXWebArea"] ? [NSString stringWithFormat:@" loaded=%@ busy=%@ progress=%@", attr(x, @"AXLoaded", NULL), attr(x, @"AXElementBusy", NULL), attr(x, @"AXLoadingProgress", NULL)] : @""];
      if ([role isEqual:@"AXWebArea"]) break;
      id best = nil; double area = 0; for (id k in kids) { CGRect q = frame((__bridge AXUIElementRef)k); if (q.size.width * q.size.height > area) { area = q.size.width * q.size.height; best = k; } } if (!best && kids.count) { AXError kr, kc; id k = kids[0]; id role2 = attr((__bridge AXUIElementRef)k, @"AXRole", &kr); attr((__bridge AXUIElementRef)k, @"AXChildren", &kc); CGRect q = frame((__bridge AXUIElementRef)k); [s appendFormat:@"\n      first child: %@ role %d, children %d, %.0fx%.0f", role2, kr, kc, q.size.width, q.size.height]; }
      e = best; }
    if (![s isEqual:prev]) printf("  %6.1f ms:%s\n", t, s.length ? s.UTF8String : " no window"); prev = s; usleep(1000); } }
  printf("  %d looks\n", looks); } }
