// What does an open popup menu look like?  menu PID NAME PICK
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import "vm_only.h"
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id attr(AXUIElementRef e, NSString *k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static CGRect frame(AXUIElementRef e) { CGRect r = CGRectZero; id f = attr(e, @"AXFrame"); if (f) AXValueGetValue((__bridge AXValueRef)f, kAXValueTypeCGRect, &r); return r; }
static NSString *say(id e) { if (!e) return @"none"; AXUIElementRef x = (__bridge AXUIElementRef)e; CGRect r = frame(x); return [NSString stringWithFormat:@"%@/%@ \"%@\" [%.0f,%.0f %.0fx%.0f]", attr(x, @"AXRole"), attr(x, @"AXSubrole"), attr(x, @"AXTitle") ?: attr(x, @"AXDescription"), r.origin.x, r.origin.y, r.size.width, r.size.height]; }
static id find(id e, NSString *role, NSString *name, int d) { AXUIElementRef x = (__bridge AXUIElementRef)e; if ([attr(x, @"AXRole") isEqual:role] && (!name || [attr(x, @"AXTitle") isEqual:name] || [attr(x, @"AXDescription") isEqual:name])) return e; if (d > 14) return nil; for (id k in attr(x, @"AXChildren")) { id f = find(k, role, name, d + 1); if (f) return f; } return nil; }
int main(int c, char **v) { (void)c; setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool { AXUIElementRef app = AXUIElementCreateApplication(atoi(v[1])); AXUIElementSetMessagingTimeout(app, 1); attr(app, @"AXRole");
  id pop = nil, w = nil; for (int i = 0; i < 60 && !pop; i++) { w = attr(app, @"AXFocusedWindow") ?: [attr(app, @"AXWindows") firstObject]; if (w) pop = find(w, @"AXPopUpButton", @(v[2]), 0); if (!pop) usleep(100000); }
  if (!pop) { printf("  no popup \"%s\" in %s\n", v[2], say(w).UTF8String); return 1; }
  AXUIElementRef p = (__bridge AXUIElementRef)pop; CFArrayRef acts = NULL; AXUIElementCopyActionNames(p, &acts); CFTypeRef before = NULL; AXUIElementCopyAttributeValue(p, CFSTR("AXValue"), &before);
  Boolean canSet = false; AXUIElementIsAttributeSettable(p, CFSTR("AXValue"), &canSet);
  printf("  popup %s = %s, actions %s, value can be set: %d\n", say(pop).UTF8String, [[(__bridge id)before description] UTF8String], [[(NSArray *)CFBridgingRelease(acts) componentsJoinedByString:@","] UTF8String], canSet);
  double t0 = now(); dispatch_async(dispatch_get_global_queue(0, 0), ^{ AXUIElementRef own = (__bridge AXUIElementRef)pop; AXUIElementSetMessagingTimeout(own, 4); AXError e = AXUIElementPerformAction(own, kAXPressAction); printf("  %5.0f ms: the press returned %d\n", now() - t0, e); });
  id menu = nil; NSString *where = nil; while (!menu && now() - t0 < 2500) { usleep(8000);
    for (id k in attr(p, @"AXChildren")) if ([attr((__bridge AXUIElementRef)k, @"AXRole") isEqual:@"AXMenu"] && !CGRectIsEmpty(frame((__bridge AXUIElementRef)k))) { menu = k; where = @"inside the popup"; }
    if (!menu) for (id k in attr(app, @"AXChildren")) if ([attr((__bridge AXUIElementRef)k, @"AXRole") isEqual:@"AXMenu"]) { menu = k; where = @"directly in the app"; }
    if (!menu) { id f = attr(app, @"AXFocusedUIElement"); if ([attr((__bridge AXUIElementRef)f, @"AXRole") hasPrefix:@"AXMenu"]) { menu = [attr((__bridge AXUIElementRef)f, @"AXRole") isEqual:@"AXMenu"] ? f : attr((__bridge AXUIElementRef)f, @"AXParent"); where = @"through the focus"; } } }
  printf("  %5.0f ms: menu %s, %s\n", now() - t0, say(menu).UTF8String, where.UTF8String);
  id fw = attr(app, @"AXFocusedWindow"), fe = attr(app, @"AXFocusedUIElement"); printf("          focused window %s, focus %s, windows %lu, app's children %lu\n", say(fw).UTF8String, say(fe).UTF8String, (unsigned long)[attr(app, @"AXWindows") count], (unsigned long)[attr(app, @"AXChildren") count]);
  if (!menu) return 1; id pick = nil; for (id i in attr((__bridge AXUIElementRef)menu, @"AXChildren")) { AXUIElementRef x = (__bridge AXUIElementRef)i; printf("          %s enabled=%s mark=%s value=%s\n", say(i).UTF8String, [[attr(x, @"AXEnabled") description] UTF8String], [[attr(x, @"AXMenuItemMarkChar") description] UTF8String], [[attr(x, @"AXValue") description] UTF8String]); if ([attr(x, @"AXTitle") isEqual:@(v[3])]) pick = i; }
  if (!pick) return 1; double t1 = now(); AXError e = AXUIElementPerformAction((__bridge AXUIElementRef)pick, kAXPressAction); printf("  pressed \"%s\": %d after %.0f ms\n", v[3], e, now() - t1);
  while (now() - t1 < 2000) { id val = attr(p, @"AXValue"); if (![val isEqual:(__bridge id)before]) { printf("  %5.0f ms later the popup says %s\n", now() - t1, [[val description] UTF8String]); usleep(300000); return 0; } usleep(5000); }
  printf("  the popup still says %s\n", [[attr(p, @"AXValue") description] UTF8String]); return 1; } }
