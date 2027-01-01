// Can we read and fill a web page through accessibility, and how long does it take?
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import "vm_only.h"
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
static id attr(AXUIElementRef e, CFStringRef k) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue(e, k, &v) == 0 ? CFBridgingRelease(v) : nil; }
static int seen; static id webArea;
static NSMutableDictionary *names;
static void walk(AXUIElementRef e, int d) { if (d > 60 || seen > 20000) return; seen++;
  NSArray *k = @[@"AXRole", @"AXTitle", @"AXDescription", @"AXValue", @"AXChildren"]; CFArrayRef out = NULL; if (AXUIElementCopyMultipleAttributeValues(e, (__bridge CFArrayRef)k, 0, &out) || !out) return; NSArray *a = CFBridgingRelease(out);
  NSString *r = a[0]; if (!webArea && [r isEqual:@"AXWebArea"]) webArea = (__bridge id)e;
  for (int i = 1; i < 4; i++) if ([a[i] isKindOfClass:NSString.class] && [a[i] length]) { NSString *key = [NSString stringWithFormat:@"%@|%@", r, a[i]]; if (!names[key]) names[key] = (__bridge id)e; }
  if ([a[4] isKindOfClass:NSArray.class]) for (id c in a[4]) walk((__bridge AXUIElementRef)c, d + 1); }
static double scan(AXUIElementRef app) { seen = 0; webArea = nil; names = [NSMutableDictionary dictionary]; double t = now(); walk(app, 0); return now() - t; }
static bool has(NSString *s) { for (NSString *k in names) if ([k hasSuffix:s]) return true; return false; }
int main(int c, char **v) { setvbuf(stdout, NULL, _IONBF, 0); @autoreleasepool { pid_t pid = atoi(v[1]); const char *name = v[2]; AXUIElementRef app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 3);
  double ms = scan(app); printf("%s: as launched %d elements in %.0f ms, page %s\n", name, seen, ms, has(@"Submit order") ? "readable" : "NOT readable");
  if (!has(@"Submit order")) { int e = AXUIElementSetAttributeValue(app, CFSTR("AXManualAccessibility"), kCFBooleanTrue); double t = now(); bool ok = false; while (now() - t < 5000) { scan(app); if (has(@"Submit order")) { ok = true; break; } usleep(50000); } printf("  AXManualAccessibility: result %d, %s after %.0f ms\n", e, ok ? "readable" : "still not readable", now() - t);
    if (!ok) { e = AXUIElementSetAttributeValue(app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue); t = now(); while (now() - t < 5000) { scan(app); if (has(@"Submit order")) { ok = true; break; } usleep(50000); } printf("  AXEnhancedUserInterface: result %d, %s after %.0f ms\n", e, ok ? "readable" : "still not readable", now() - t); } }
  ms = scan(app); printf("  full read: %d elements in %.0f ms\n", seen, ms); if (!webArea) { printf("  no web area\n"); return 0; }
  for (NSString *key in @[@"AXAnyTypeSearchKey", @"AXControlSearchKey"]) for (int vis = 0; vis < 2; vis++) { NSDictionary *q = @{@"AXSearchKey": key, @"AXDirection": @"AXDirectionNext", @"AXResultsLimit": @400, @"AXImmediateDescendantsOnly": @NO, @"AXVisibleOnly": @(vis)}; CFTypeRef out = NULL; double t = now(); int e = AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)webArea, CFSTR("AXUIElementsForSearchPredicate"), (__bridge CFTypeRef)q, &out); double d = now() - t; printf("  search %s visible-only %d: result %d, %ld found in %.0f ms\n", key.UTF8String, vis, e, e ? 0 : CFArrayGetCount(out), d); }
  id n = names[@"AXTextField|Name"] ?: names[@"AXTextField|Name "], s = names[@"AXTextField|Secret"] ?: names[@"AXTextField|Secret "], b = names[@"AXButton|Submit order"], g = names[@"AXCheckBox|Gift wrap"] ?: names[@"AXCheckBox| Gift wrap"];
  printf("  found: name %d, secret %d, button %d, checkbox %d\n", n != nil, s != nil, b != nil, g != nil);
  __attribute__((unused)) id keep = @[n ?: @0, s ?: @0, b ?: @0, g ?: @0]; AXUIElementRef nf = (__bridge AXUIElementRef)n, sf = (__bridge AXUIElementRef)s; if (!n || !s || !b || !g) return 0;
  #define SAW(tag) usleep(400000); scan(app); printf("  %-38s page noticed: name %s, secret %s\n", tag, has(@"mirror: Blue Harbor") ? "yes" : has(@"mirror: empty") ? "no" : "other", has(@"secret length 8") ? "yes" : has(@"secret length 0") ? "no" : "other");
  double t = now(); int e1 = AXUIElementSetAttributeValue(nf, kAXValueAttribute, CFSTR("Blue Harbor")), e2 = AXUIElementSetAttributeValue(sf, kAXValueAttribute, CFSTR("hunter22")); printf("  set without focus: results %d %d in %.0f ms\n", e1, e2, now() - t); SAW("set without focus")
  t = now(); AXUIElementSetAttributeValue(nf, kAXFocusedAttribute, kCFBooleanTrue); usleep(50000); AXUIElementSetAttributeValue(nf, kAXValueAttribute, CFSTR("Blue Harbor")); AXUIElementSetAttributeValue(sf, kAXFocusedAttribute, kCFBooleanTrue); usleep(50000); AXUIElementSetAttributeValue(sf, kAXValueAttribute, CFSTR("hunter22")); printf("  focus then set took %.0f ms\n", now() - t); SAW("focus, then set")
  t = now(); AXUIElementSetAttributeValue(sf, kAXFocusedAttribute, kCFBooleanTrue); usleep(50000); AXUIElementSetAttributeValue(sf, kAXValueAttribute, CFSTR("")); CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStatePrivate); UniChar u[8]; [@"hunter22" getCharacters:u range:NSMakeRange(0, 8)]; for (int d = 1; d >= 0; d--) { CGEventRef e = CGEventCreateKeyboardEvent(src, 0, d); CGEventKeyboardSetUnicodeString(e, 8, u); CGEventPost(kCGSessionEventTap, e); CFRelease(e); } printf("  typed the secret in %.0f ms\n", now() - t); SAW("secret typed with real keystrokes")
  int e3 = AXUIElementPerformAction((__bridge AXUIElementRef)b, kAXPressAction), e4 = AXUIElementPerformAction((__bridge AXUIElementRef)g, kAXPressAction); usleep(400000); scan(app); printf("  press %d, check %d -> click %s, checkbox %s\n", e3, e4, has(@"clicked 1") ? "yes" : "NO", has(@"gift on") ? "yes" : "NO"); } }
