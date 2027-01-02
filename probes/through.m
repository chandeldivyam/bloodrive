// Does a hit test look through a sheet that has just opened?   through PID ROUNDS MODE
// MODE: 0 no hit test before the press, 1 one at the button, 2 one where the sheet will be, 3 both, 4 as 3 and then wait 100 ms
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id attr(id e, NSString *k) { if (!e) return nil; CFTypeRef v = NULL; return AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static id find(id e, NSString *t, int d) { if ([attr(e, @"AXRole") isEqual:@"AXButton"] && [attr(e, @"AXTitle") isEqual:t]) return e; if (d < 8) for (id k in attr(e, @"AXChildren")) { if ([attr(k, @"AXRole") isEqual:@"AXTable"]) continue; id f = find(k, t, d + 1); if (f) return f; } return nil; }
static CGPoint middle(id e) { CGRect r = CGRectZero; id f = attr(e, @"AXFrame"); if (f) AXValueGetValue((__bridge AXValueRef)f, kAXValueTypeCGRect, &r); return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)); }
static id at(id e, CGPoint p) { AXUIElementRef h = NULL; AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)e, p.x, p.y, &h); return CFBridgingRelease(h); }
static id mainWindow(id app) { for (id x in attr(app, @"AXWindows")) if ([attr(x, @"AXTitle") isEqual:@"Projects"]) return x; return nil; }
static BOOL same(id a, id b) { return a && b && CFEqual((__bridge CFTypeRef)a, (__bridge CFTypeRef)b); }
int main(int c, char **v) { (void)c; setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool { pid_t pid = atoi(v[1]); id app = CFBridgingRelease(AXUIElementCreateApplication(pid)); int mode = atoi(v[3]); int wrong = 0, wrongInSheet = 0; double longest = 0; CGPoint there = { 497, 636 }; NSMutableString *what = [NSMutableString string];
  for (int round = 0; round < atoi(v[2]); round++) { id n = find(mainWindow(app), @"New Project", 0); if (mode == 1 || mode >= 3) at(app, middle(n)); if (mode >= 2) at(app, there); if (mode == 4) usleep(100000);
    AXUIElementPerformAction((__bridge AXUIElementRef)n, kAXPressAction); double t0 = now(); id b = nil, sheet = nil; while (!b && now() - t0 < 2000) { sheet = nil; for (id k in attr(mainWindow(app), @"AXChildren")) if ([attr(k, @"AXRole") isEqual:@"AXSheet"]) sheet = k; b = find(sheet, @"Create", 0); }
    CGPoint p = middle(b); double t1 = now(); id first = at(app, p); id inSheet = at(sheet, p); if (!same(inSheet, b)) wrongInSheet++; if (!same(first, b)) { wrong++; if (c > 4) fprintf(stderr, "  ^ wrong in round %d\n", round); while (!same(at(app, p), b) && now() - t1 < 200) usleep(5000); double took = now() - t1; if (took > longest) longest = took; [what appendFormat:@" %d:%@ for %.0f ms;", round, attr(first, @"AXTitle") ?: attr(first, @"AXRole"), took]; }
    AXUIElementPerformAction((__bridge AXUIElementRef)b, kAXPressAction); usleep(20000); }
  printf("mode %d: wrong in %d of %s rounds, through the sheet itself in %d.%s\n", mode, wrong, v[2], wrongInSheet, what.UTF8String); } }
