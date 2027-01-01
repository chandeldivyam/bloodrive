// Chromium leaves out whether a box is ticked until it's in full mode. What does full mode
// cost, what does it change, and does it go back?
//   states PID. Built with -DPRESS it also presses a checkbox, and then runs only on a virtual Mac.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#ifdef PRESS
#include "vm_only.h"
enum { PRESSES = 1 };
#else
enum { PRESSES = 0 };
#endif
static double now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static id attr(AXUIElementRef e, NSString *k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, (__bridge CFStringRef)k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static id web; static void find(AXUIElementRef e, int d) { if (web || d > 30) return; if ([attr(e, @"AXRole") isEqual:@"AXWebArea"]) { web = (__bridge id)e; return; } for (id k in attr(e, @"AXChildren")) find((__bridge AXUIElementRef)k, d + 1); }
static NSArray *hits(void) { NSDictionary *q = @{@"AXSearchKey": @"AXAnyTypeSearchKey", @"AXDirection": @"AXDirectionNext", @"AXResultsLimit": @500, @"AXImmediateDescendantsOnly": @NO, @"AXVisibleOnly": @YES}; CFTypeRef o = NULL; AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)web, CFSTR("AXUIElementsForSearchPredicate"), (__bridge CFTypeRef)q, &o); return CFBridgingRelease(o); }
static NSString *boxes(void) { NSMutableString *s = [NSMutableString string]; for (id e in hits()) { NSString *r = attr((__bridge AXUIElementRef)e, @"AXRole"); if ([r isEqual:@"AXCheckBox"] || [r isEqual:@"AXRadioButton"]) { id v = attr((__bridge AXUIElementRef)e, @"AXValue"); [s appendFormat:@"%@=%@ ", attr((__bridge AXUIElementRef)e, @"AXTitle"), [v isKindOfClass:NSNumber.class] ? v : @"?"]; } } return s; }
static void timing(const char *what) { double best = 1e9, sb = 1e9; NSUInteger n = 0; for (int i = 0; i < 6; i++) { double t = now(); NSArray *h = hits(); sb = MIN(sb, now() - t); t = now(); n = h.count; for (id e in h) { CFArrayRef o = NULL; AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)e, (__bridge CFArrayRef)@[@"AXRole", @"AXTitle", @"AXDescription", @"AXValue", @"AXFrame", @"AXParent"], 0, &o); if (o) CFRelease(o); } best = MIN(best, now() - t); } printf("  %s: %lu elements, search %.1f ms, reading %.1f ms\n", what, n, sb, best); }
static NSString *win(AXUIElementRef app) { NSArray *ws = attr(app, @"AXWindows"); id f = ws.count ? attr((__bridge AXUIElementRef)ws[0], @"AXFrame") : nil; CGRect r = CGRectZero; if (f) AXValueGetValue((__bridge AXValueRef)f, kAXValueTypeCGRect, &r); return NSStringFromRect(r); }
int main(int c, char **v) { setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool { AXUIElementRef app = AXUIElementCreateApplication(atoi(v[1])); AXUIElementSetMessagingTimeout(app, 3); double t = now();
  while (now() - t < 9000 && !web) { attr(app, @"AXRole"); NSArray *w = attr(app, @"AXWindows"); if (w.count) find((__bridge AXUIElementRef)w[0], 0); if (web && !hits().count) web = nil; if (!web) usleep(50000); } if (!web) { puts("  no page"); return 1; }
  printf("  page after %.0f ms, window %s\n  light mode: %s\n", now() - t, win(app).UTF8String, boxes().UTF8String); timing("light mode");
  for (NSString *k in @[@"AXManualAccessibility", @"AXEnhancedUserInterface"]) { id was = attr(app, k); AXError e = AXUIElementSetAttributeValue(app, (__bridge CFStringRef)k, kCFBooleanTrue); printf("  %s was %s, set %d\n", k.UTF8String, [[was description] UTF8String], e); if (e == 0 || [attr(app, k) boolValue]) { t = now(); NSString *b = @"?"; while (now() - t < 6000 && [(b = boxes()) containsString:@"?"]) usleep(30000); printf("  after %.0f ms: %s| window %s\n", now() - t, b.UTF8String, win(app).UTF8String); timing("full mode");
      if (PRESSES) { for (id x in hits()) if ([attr((__bridge AXUIElementRef)x, @"AXTitle") isEqual:@"Gift wrap"]) { t = now(); AXError pe = AXUIElementPerformAction((__bridge AXUIElementRef)x, kAXPressAction); NSString *was2 = b; while (now() - t < 3000 && [(b = boxes()) isEqual:was2]) usleep(5000); printf("  pressed Gift wrap (%d): %s after %.0f ms\n", pe, b.UTF8String, now() - t); break; } }
      AXUIElementSetAttributeValue(app, (__bridge CFStringRef)k, kCFBooleanFalse); t = now(); while (now() - t < 4000 && ![(b = boxes()) containsString:@"?"]) usleep(50000); printf("  switched back off: %s after %.0f ms, reads %s\n", b.UTF8String, now() - t, [[attr(app, k) description] UTF8String]); break; } } } }
