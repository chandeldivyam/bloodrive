// How text boxes on a page end their text, and whether anything tells plain from rich ones. Sets values, and sends no input.
#import <Cocoa/Cocoa.h>
#include "vm_only.h"
static id get(id e, NSString *name) { CFTypeRef v = NULL; AXError err = AXUIElementCopyAttributeValue((__bridge AXUIElementRef)e, (__bridge CFStringRef)name, &v); return err ? nil : CFBridgingRelease(v); }
static NSString *flat(id v) { if (!v) return @"(none)"; NSString *s = [v isKindOfClass:NSString.class] ? v : [v description]; return [[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] stringByReplacingOccurrencesOfString:@"\u00a0" withString:@"~"]; }
static NSMutableArray *boxes;
static void visit(id e, int depth) {
    if (depth > 40) return;
    NSString *name = get(e, @"AXTitle"); if (![name length]) name = get(e, @"AXDescription");
    if ([@[@"AXTextArea", @"AXTextField", @"AXGroup"] containsObject:get(e, @"AXRole") ?: @""] && ([name hasPrefix:@"R"] || [name hasPrefix:@"T"]) && name.length > 3) { [boxes addObject:e]; return; }
    for (id k in get(e, @"AXChildren") ?: @[]) visit(k, depth + 1);
}
int main(int argc, char **argv) { @autoreleasepool {
    id app = CFBridgingRelease(AXUIElementCreateApplication(atoi(argv[1])));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 2);
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXManualAccessibility"), kCFBooleanTrue); AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);
    for (int i = 0; i < 40; i++) { boxes = [NSMutableArray array]; visit(app, 0); if (boxes.count >= 8) break; usleep(250000); }
    for (id b in boxes) {
        NSString *name = get(b, @"AXTitle"); if (![name length]) name = get(b, @"AXDescription");
        NSMutableArray *kinds = [NSMutableArray array]; for (id k in get(b, @"AXChildren") ?: @[]) [kinds addObject:get(k, @"AXRole") ?: @"?"];
        id up = get(b, @"AXEditableAncestor");
        printf("  %s: %s, value \"%s\", %s characters, inside: [%s], editable ancestor: %s\n", name.UTF8String, [get(b, @"AXRole") UTF8String], flat(get(b, @"AXValue")).UTF8String, [flat(get(b, @"AXNumberOfCharacters")) UTF8String],
            [kinds componentsJoinedByString:@" "].UTF8String, !up ? "none" : [up isEqual:b] ? "itself" : "another");
        for (NSString *t in @[@"Hi Ada", @"Hi\nAda", @"Hi Ada\n", @""]) {
            AXError e = AXUIElementSetAttributeValue((__bridge AXUIElementRef)b, CFSTR("AXFocused"), kCFBooleanTrue); usleep(100000);
            e = AXUIElementSetAttributeValue((__bridge AXUIElementRef)b, CFSTR("AXValue"), (__bridge CFStringRef)t); usleep(300000);
            NSMutableArray *now = [NSMutableArray array]; for (id k in get(b, @"AXChildren") ?: @[]) [now addObject:get(k, @"AXRole") ?: @"?"];
            printf("      set to \"%s\" (%d): \"%s\", inside: [%s]\n", flat(t).UTF8String, e, flat(get(b, @"AXValue")).UTF8String, [now componentsJoinedByString:@" "].UTF8String);
        }
    }
} return 0; }
