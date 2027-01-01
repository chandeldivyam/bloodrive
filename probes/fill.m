// How a window fills in: prints a line whenever something changes.
//   fill PID SECONDS [role] [manual]
// "role" asks for the app's own role first, "manual" sets Electron's switch. "blank" is a
// large element with no name and nothing inside, which is what an unready page might be.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id attr(AXUIElementRef e, NSString *k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static CGRect frame(AXUIElementRef e) { CGRect r = CGRectZero; id f = attr(e, @"AXFrame"); if (f) AXValueGetValue((__bridge AXValueRef)f, kAXValueTypeCGRect, &r); return r; }
static int nodes, webs, leaves; static double area; static NSMutableArray *blanks;
static void walk(AXUIElementRef e, int d) {
  if (d > 40 || nodes > 1500) return;
  nodes++;
  NSString *role = attr(e, @"AXRole"); CFTypeRef v = NULL; AXError er = AXUIElementCopyAttributeValue(e, kAXChildrenAttribute, &v); NSArray *kids = CFBridgingRelease(v);
  if ([role isEqual:@"AXWebArea"]) { webs++; CGRect r = frame(e); [blanks addObject:[NSString stringWithFormat:@"WEB d%d %.0fx%.0f kids=%lu loaded=%@ progress=%@", d, r.size.width, r.size.height, kids.count, attr(e, @"AXLoaded"), attr(e, @"AXLoadingProgress")]]; return; }
  if (!kids.count) { leaves++; CGRect r = frame(e); NSString *name = [NSString stringWithFormat:@"%@%@", attr(e, @"AXTitle") ?: @"", attr(e, @"AXDescription") ?: @""];
    if (r.size.width * r.size.height > area * 0.1) [blanks addObject:[NSString stringWithFormat:@"%@ d%d [%.0f,%.0f %.0fx%.0f] \"%@\" err%d", role, d, r.origin.x, r.origin.y, r.size.width, r.size.height, name, er]]; }
  for (id k in kids) walk((__bridge AXUIElementRef)k, d + 1); }
int main(int c, char **v) { setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool {
  pid_t pid = atoi(v[1]); double limit = atof(v[2]) * 1000; AXUIElementRef app = AXUIElementCreateApplication(pid); double t0 = now(); AXUIElementSetMessagingTimeout(app, 2);
  for (int i = 3; i < c; i++) { if (!strcmp(v[i], "role")) { id r = attr(app, @"AXRole"); printf("  asked for the app's role: %s in %.0f ms\n", [[r description] UTF8String], now() - t0); } else { id was = attr(app, @"AXManualAccessibility"); AXError er = AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue); printf("  switch was %s, set %d\n", [[was description] UTF8String], er); } }
  NSString *prev = @""; int looks = 0; bool done = false; while (now() - t0 < limit && !done) { @autoreleasepool { double t = now(); nodes = webs = leaves = 0; blanks = [NSMutableArray array]; NSArray *ws = attr(app, @"AXWindows"); id w = attr(app, @"AXFocusedWindow") ?: attr(app, @"AXMainWindow") ?: ws.firstObject; looks++; CGRect r = CGRectZero; if (w) { r = frame((__bridge AXUIElementRef)w); area = r.size.width * r.size.height; walk((__bridge AXUIElementRef)w, 0); }
    NSString *s = [NSString stringWithFormat:@"windows %lu, \"%@\" %.0fx%.0f, %d nodes, %d leaves, %d web | %@", ws.count, w ? attr((__bridge AXUIElementRef)w, @"AXTitle") : nil, r.size.width, r.size.height, nodes, leaves, webs, [blanks componentsJoinedByString:@" ; "]];
    if (![s isEqual:prev]) printf("  %5.0f ms (look %d, %.0f ms): %s\n", t - t0, looks, now() - t, s.UTF8String); prev = s; usleep(100000); } }
  printf("  stopped at %.0f ms after %d looks\n", now() - t0, looks); } }
