// errs PID LABEL: which single attributes fail inside a batch that succeeds, and how?
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
static NSArray *names; static NSCountedSet *fails; static int seen, whole; static NSMutableDictionary *example;
static void walk(AXUIElementRef e, int d) { if (d > 40 || seen > 3000) return; seen++; CFArrayRef f = NULL; AXError er = AXUIElementCopyMultipleAttributeValues(e, (__bridge CFArrayRef)names, 0, &f); NSArray *v = CFBridgingRelease(f); if (er) { whole++; [fails addObject:[NSString stringWithFormat:@"everything: %d", er]]; return; }
  for (NSUInteger i = 0; i < v.count; i++) { AXError x; if (CFGetTypeID((__bridge CFTypeRef)v[i]) == AXValueGetTypeID() && AXValueGetValue((__bridge AXValueRef)v[i], kAXValueTypeAXError, &x)) { NSString *k = [NSString stringWithFormat:@"%@ %d", names[i], x]; [fails addObject:k]; if (!example[k]) example[k] = [v[0] isKindOfClass:NSString.class] ? v[0] : @"?"; } }
  CFTypeRef kids = NULL; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute, &kids); int n = 0; for (id k in CFBridgingRelease(kids)) { if (n++ > 80) break; walk((__bridge AXUIElementRef)k, d + 1); } }
int main(int c, char **v) { @autoreleasepool { AXUIElementRef app = AXUIElementCreateApplication(atoi(v[1])); CFTypeRef r = NULL; AXUIElementCopyAttributeValue(app, CFSTR("AXRole"), &r); usleep(700000);
  names = @[@"AXRole", @"AXSubrole", @"AXTitle", @"AXDescription", @"AXPlaceholderValue", @"AXHelp", @"AXFrame", @"AXEnabled", @"AXSelected", @"AXExpanded", @"AXNumberOfCharacters", @"AXParent", @"AXDisclosureLevel", @"AXValue"]; fails = [NSCountedSet set]; example = [NSMutableDictionary dictionary];
  CFTypeRef w = NULL; AXUIElementCopyAttributeValue(app, CFSTR("AXWindows"), &w); id win = [(NSArray *)CFBridgingRelease(w) firstObject]; if (win) walk((__bridge AXUIElementRef)win, 0);
  printf("%s: %d elements, %d failed completely\n", c > 2 ? v[2] : "", seen, whole);
  for (NSString *k in [fails.allObjects sortedArrayUsingSelector:@selector(compare:)]) if (![k hasSuffix:@"-25205"] && ![k hasSuffix:@"-25212"]) printf("   %-28s %5lu times, for example %s\n", k.UTF8String, [fails countForObject:k], [example[k] UTF8String]);
  unsigned long a = 0, b = 0; for (NSString *k in fails) { if ([k hasSuffix:@"-25205"]) a += [fails countForObject:k]; if ([k hasSuffix:@"-25212"]) b += [fails countForObject:k]; } printf("   not supported: %lu, no value: %lu\n", a, b); } }
