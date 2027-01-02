// A throwaway: what the web pages in an app's windows say about themselves, and whether they can be edited. It only reads.
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>

static id get(id e, NSString *name) { CFTypeRef v = NULL; return AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &v) == kAXErrorSuccess ? CFBridgingRelease(v) : nil; }
static id ask(id e, NSString *name, id with, AXError *err) { CFTypeRef v = NULL; *err = AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, (__bridge CFTypeRef)with, &v); return *err == kAXErrorSuccess ? CFBridgingRelease(v) : nil; }
static NSString *settable(id e, NSString *name) { Boolean yes = 0; AXError err = AXUIElementIsAttributeSettable((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &yes); return err ? [NSString stringWithFormat:@"error %d", err] : yes ? @"yes" : @"no"; }
static NSString *shown(id v) {
    if (!v) return @"nothing";
    NSString *s = [v isKindOfClass:[NSString class]] ? v : [v isKindOfClass:[NSAttributedString class]] ? [v string] : [v description];
    s = [[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] stringByReplacingOccurrencesOfString:@"\ufffc" withString:@"<object>"];
    return [NSString stringWithFormat:@"\"%@\"", s.length > 300 ? [[s substringToIndex:300] stringByAppendingString:@"…"] : s];
}
static void page(id e, NSString *pad) {
    printf("%s  value %s, count %s, value settable %s, focused %s (settable %s)\n", pad.UTF8String, shown(get(e, @"AXValue")).UTF8String, shown(get(e, @"AXNumberOfCharacters")).UTF8String, settable(e, @"AXValue").UTF8String, shown(get(e, @"AXFocused")).UTF8String, settable(e, @"AXFocused").UTF8String);
    id a = get(e, @"AXEditableAncestor"), h = get(e, @"AXHighestEditableAncestor");
    printf("%s  editable ancestor %s%s, highest %s, selected range %s (settable %s), selected markers settable %s\n", pad.UTF8String, a ? [get(a, @"AXRole") UTF8String] : "none", a && CFEqual((__bridge CFTypeRef)a, (__bridge CFTypeRef)e) ? " (itself)" : "", h ? [get(h, @"AXRole") UTF8String] : "none", shown(get(e, @"AXSelectedTextRange")).UTF8String, settable(e, @"AXSelectedTextRange").UTF8String, settable(e, @"AXSelectedTextMarkerRange").UTF8String);
    AXError err; id range = ask(e, @"AXTextMarkerRangeForUIElement", e, &err);
    if (!range) printf("%s  no marker range: %d\n", pad.UTF8String, err);
    else { id text = ask(e, @"AXStringForTextMarkerRange", range, &err); printf("%s  text by markers %s (%d)", pad.UTF8String, shown(text).UTF8String, err); id n = ask(e, @"AXLengthForTextMarkerRange", range, &err); printf(", length %s (%d)\n", shown(n).UTF8String, err); }
    CFArrayRef names = NULL; AXUIElementCopyAttributeNames((__bridge AXUIElementRef)e, &names);
    printf("%s  attributes: %s\n", pad.UTF8String, [[CFBridgingRelease(names) componentsJoinedByString:@" "] UTF8String]);
}
static int left = 900;
static void walk(id e, int depth) {
    if (left-- <= 0 || depth > 30) return;
    NSString *pad = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0], *role = get(e, @"AXRole");
    printf("%s%s%s%s title %s, description %s, id %s%s\n", pad.UTF8String, role.UTF8String, get(e, @"AXSubrole") ? "/" : "", get(e, @"AXSubrole") ? [get(e, @"AXSubrole") UTF8String] : "", shown(get(e, @"AXTitle")).UTF8String, shown(get(e, @"AXDescription")).UTF8String, shown(get(e, @"AXIdentifier")).UTF8String, [role isEqual:@"AXStaticText"] || [role isEqual:@"AXTextField"] || [role isEqual:@"AXTextArea"] ? [[@", value " stringByAppendingString:shown(get(e, @"AXValue"))] UTF8String] : "");
    if ([role isEqual:@"AXWebArea"]) page(e, pad);
    if ([role isEqual:@"AXMenuBar"]) return;
    for (id c in get(e, @"AXChildren")) walk(c, depth + 1);
}
int main(int argc, char **argv) { @autoreleasepool {
    AXUIElementRef a = AXUIElementCreateApplication(atoi(argv[1])); AXUIElementSetMessagingTimeout(a, 2); id app = CFBridgingRelease(a);
    id f = get(app, @"AXFocusedUIElement");
    printf("focused: %s %s %s\n", [get(f, @"AXRole") UTF8String] ?: "nothing", shown(get(f, @"AXTitle")).UTF8String, shown(get(f, @"AXDescription")).UTF8String);
    for (id w in get(app, @"AXWindows")) walk(w, 0);
} }
