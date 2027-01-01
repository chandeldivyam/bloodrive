// rows PID MOST [NAME]: everything inside the first visible rows of the app's first outline or table.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
static id attr(AXUIElementRef e, NSString *k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static CGRect frame(AXUIElementRef e) { CGRect r = CGRectZero; id f = attr(e, @"AXFrame"); if (f) AXValueGetValue((__bridge AXValueRef)f, kAXValueTypeCGRect, &r); return r; }
static NSString *wanted; static id find(AXUIElementRef e, int d) { NSString *r = attr(e, @"AXRole"); if (([r isEqual:@"AXOutline"] || [r isEqual:@"AXTable"]) && (!wanted || [attr(e, @"AXDescription") isEqual:wanted])) return (__bridge id)e; if (d > 12) return nil; for (id k in attr(e, @"AXChildren")) { id f = find((__bridge AXUIElementRef)k, d + 1); if (f) return f; } return nil; }
static void show(AXUIElementRef e, int d) { CGRect r = frame(e); printf("  %*s%s", d * 2, "", [attr(e, @"AXRole") UTF8String]);
  for (NSString *k in @[@"AXSubrole", @"AXTitle", @"AXDescription", @"AXValue", @"AXHelp", @"AXIdentifier", @"AXRoleDescription", @"AXDisclosureLevel", @"AXIndex"]) { id v = attr(e, k); NSString *s = [v description]; if (s.length) printf(" %s=\"%s\"", [k substringFromIndex:2].UTF8String, [[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] UTF8String]); }
  id t = attr(e, @"AXTitleUIElement"); if (t) printf(" titled by \"%s\"", [[attr((__bridge AXUIElementRef)t, @"AXValue") description] UTF8String]);
  printf(" [%.0f,%.0f %.0fx%.0f]\n", r.origin.x, r.origin.y, r.size.width, r.size.height);
  if (d < 9) for (id k in attr(e, @"AXChildren")) show((__bridge AXUIElementRef)k, d + 1); }
int main(int c, char **v) { @autoreleasepool { if (c > 3) wanted = @(v[3]); AXUIElementRef app = AXUIElementCreateApplication(atoi(v[1])); AXUIElementSetMessagingTimeout(app, 2); attr(app, @"AXRole");
  id w = attr(app, @"AXFocusedWindow") ?: attr(app, @"AXMainWindow") ?: [attr(app, @"AXWindows") firstObject]; if (!w) { puts("no window"); return 1; }
  id o = find((__bridge AXUIElementRef)w, 0); if (!o) { puts("no rows"); return 1; }
  int n = 0; for (id r in attr((__bridge AXUIElementRef)o, @"AXVisibleRows")) { if (n++ >= atoi(v[2])) break; show((__bridge AXUIElementRef)r, 0); } } }
