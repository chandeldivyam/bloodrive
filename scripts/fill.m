// A throwaway: fill PID WAY "field" "text" ["button"]: fills in a field in one way, and says what the app shows then.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
static id get(id e, NSString *n) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)n, &v) == kAXErrorSuccess ? CFBridgingRelease(v) : nil; }
static int set(id e, NSString *n, id v) { return AXUIElementSetAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)n, (__bridge CFTypeRef)v); }
static BOOL called(id e, NSString *name) { for (NSString *n in @[@"AXTitle", @"AXDescription", @"AXPlaceholderValue"]) if ([get(e, n) isKindOfClass:NSString.class] && [get(e, n) isEqual:name]) return YES; id t = get(e, @"AXTitleUIElement"); return t && [get(t, @"AXValue") isEqual:name]; }
static id find(id e, NSString *name, NSArray *roles, int depth) {
    if (depth > 25) return nil;
    if ([roles containsObject:get(e, @"AXRole") ?: @""] && called(e, name)) return e;
    for (id c in get(e, @"AXChildren")) { id f = find(c, name, roles, depth + 1); if (f) return f; }
    return nil;
}
int main(int argc, char **argv) { @autoreleasepool {
    AXUIElementRef a = AXUIElementCreateApplication(atoi(argv[1])); AXUIElementSetMessagingTimeout(a, 2); id app = CFBridgingRelease(a);
    NSString *way = @(argv[2]), *text = @(argv[4]);
    id field = find(app, @(argv[3]), @[@"AXTextField", @"AXTextArea", @"AXComboBox"], 0);
    if (!field) { printf("%s: no field called %s\n", argv[2], argv[3]); return 1; }
    int focus = 0, range = 0, err = 0;
    if (![way isEqual:@"value"]) { focus = set(field, @"AXFocused", @YES); usleep(150000); }
    if ([way containsString:@"insert"]) {
        CFRange all = CFRangeMake(0, [get(field, @"AXNumberOfCharacters") longValue]);
        range = set(field, @"AXSelectedTextRange", CFBridgingRelease(AXValueCreate(kAXValueTypeCFRange, &all)));
        err = set(field, @"AXSelectedText", text);
    } else err = set(field, @"AXValue", text);
    if ([way containsString:@"confirm"]) { usleep(50000); printf("confirm %d, ", AXUIElementPerformAction((__bridge AXUIElementRef)field, CFSTR("AXConfirm"))); }
    usleep(600000);
    id button = argc > 5 ? find(app, @(argv[5]), @[@"AXButton"], 0) : nil;
    printf("%s: focus %d, range %d, text %d, the field says \"%s\", %s is %s\n", argv[2], focus, range, err, [[get(field, @"AXValue") description] UTF8String],
        argc > 5 ? argv[5] : "no button", button ? [get(button, @"AXEnabled") boolValue] ? "enabled" : "disabled" : "not there");
} }
