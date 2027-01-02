// Which text boxes say that they can be changed, and who has the focus in them. Sends no input.
#import <Cocoa/Cocoa.h>
#include "vm_only.h"
static id get(id e, NSString *name) { CFTypeRef v = NULL; AXError err = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &v); return err ? nil : CFBridgingRelease(v); }
static const char *can(id e, NSString *name) { Boolean b = false; AXError err = AXUIElementIsAttributeSettable((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &b); static char out[8][24]; static int n; char *s = out[n++ % 8]; if (err) snprintf(s, 24, "error %d", err); else snprintf(s, 24, "%s", b ? "yes" : "no"); return s; }
static int found;
static void visit(id e, id focus, int depth) {
    if (depth > 40 || found > 40) return;
    NSString *role = get(e, @"AXRole");
    if ([@[@"AXTextArea", @"AXTextField", @"AXComboBox"] containsObject:role]) {
        found++;
        id v = get(e, @"AXValue"); NSString *text = [v isKindOfClass:NSString.class] ? v : [v description]; text = [[text ?: @"(none)" stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] substringToIndex:MIN([text length], 40)];
        printf("  %s \"%s\" = \"%s\": value %s, selected text %s, range %s, focus %s, editable ancestor %s, enabled %s%s\n", role.UTF8String, [(get(e, @"AXDescription") ?: get(e, @"AXTitle") ?: @"") UTF8String], text.UTF8String,
            can(e, @"AXValue"), can(e, @"AXSelectedText"), can(e, @"AXSelectedTextRange"), can(e, @"AXFocused"), get(e, @"AXEditableAncestor") ? "yes" : "no", [[get(e, @"AXEnabled") description] UTF8String] ?: "unknown", [e isEqual:focus] ? ", has the focus" : "");
    }
    for (id k in get(e, @"AXChildren") ?: @[]) visit(k, focus, depth + 1);
}
int main(int argc, char **argv) { @autoreleasepool {
    vm_only();
    pid_t pid = atoi(argv[1]); id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 2);
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXManualAccessibility"), kCFBooleanTrue); AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);
    usleep(1500000);
    id focus = get(app, @"AXFocusedUIElement"); printf("  the focus: %s \"%s\"\n", [get(focus, @"AXRole") UTF8String] ?: "nothing", [(get(focus, @"AXDescription") ?: @"") UTF8String]);
    for (id w in get(app, @"AXWindows") ?: @[]) { printf("  window \"%s\"\n", [get(w, @"AXTitle") UTF8String] ?: ""); visit(w, focus, 0); }
    if (!found) printf("  no text boxes\n");
} return 0; }
