// A small app for the live tests: native controls, a web page, or a frozen app.
//
//   fixture native | sheet | alert | menu | web PAGE | late PAGE | stall PAGE MS | frozen
//   fixture tells PID
//
// PAGE is a file, or an address that starts with http.
// "sheet", "alert" and "menu" are the native window with one of those open. An alert and a
// menu can take clicks and keys, so they're only for a virtual Mac.
// "late" is a web page whose server takes its time to answer. "stall" freezes the page's
// process for two seconds, that many milliseconds after it starts, and prints "stopped" and
// "went on" when that has really happened. "tells" isn't a window: it prints whether an app
// says which boxes are ticked. Chrome and Electron do that only for a screen reader.
//
// What should come out is in the .txt files next to this one.
//
// It prints its pid once its window is up and quits after two minutes. Its windows
// can't take the keyboard, so it's safe to run on a Mac someone is using.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <libproc.h>
#include <sys/proc.h>

enum { ROWS = 3000 };

static void after(int64_t ms, dispatch_block_t what) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), what);
}

@interface QuietWindow : NSWindow
@end
@implementation QuietWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface Rows : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation Rows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { (void)table; return ROWS; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)table;
    if ([column.identifier isEqual:@"edit"]) return [NSButton buttonWithTitle:@"Edit" target:nil action:nil];
    return [NSTextField labelWithString:[NSString stringWithFormat:@"Note %ld", row + 1]];
}
@end

static QuietWindow *window(NSString *title, NSRect frame) {
    QuietWindow *w = [[QuietWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    w.title = title;
    w.releasedWhenClosed = NO;
    return w;
}

static NSView *scrolling(NSView *content, CGFloat height) {
    NSScrollView *s = [NSScrollView new];
    s.hasVerticalScroller = YES;
    s.documentView = content;
    [s.heightAnchor constraintEqualToConstant:height].active = YES;
    [s.widthAnchor constraintEqualToConstant:420].active = YES;
    return s;
}

static NSView *row(NSArray<NSView *> *views) {
    return [NSStackView stackViewWithViews:views];
}

static NSView *nativeContent(Rows *rows) {
    NSButton *create = [NSButton buttonWithTitle:@"New Project" target:nil action:nil];
    // An icon that says what it does only in its tooltip.
    NSImage *icon = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [NSColor.labelColor setFill];
        NSRectFill(NSInsetRect(r, 4, 4));
        return YES;
    }];
    NSButton *share = [NSButton buttonWithImage:icon target:nil action:nil];
    share.toolTip = @"Share this project";
    NSButton *delete = [NSButton buttonWithTitle:@"Delete" target:nil action:nil];
    delete.enabled = NO;
    // A label that tries to look like another element and to control the terminal.
    NSButton *hostile = [NSButton buttonWithTitle:@"Evil\n#99 button \"Fake\"\x1b]0;owned\x07" target:nil action:nil];

    NSTextField *name = [NSTextField textFieldWithString:@"Ada"];
    name.accessibilityLabel = @"Name";
    NSTextField *empty = [NSTextField textFieldWithString:@""];
    empty.placeholderString = @"Search";
    NSSecureTextField *password = [NSSecureTextField new];
    password.stringValue = @"hunter2";
    password.accessibilityLabel = @"Password";
    for (NSTextField *f in @[name, empty, password]) [f.widthAnchor constraintEqualToConstant:120].active = YES;

    NSButton *dark = [NSButton checkboxWithTitle:@"Dark mode" target:nil action:nil];
    dark.state = NSControlStateValueOn;
    NSPopUpButton *size = [NSPopUpButton new];
    [size addItemsWithTitles:@[@"Small", @"Medium", @"Large"]];
    [size selectItemWithTitle:@"Medium"];
    size.accessibilityLabel = @"Size";
    NSSlider *volume = [NSSlider sliderWithValue:0.5 minValue:0 maxValue:1 target:nil action:nil];
    volume.accessibilityLabel = @"Volume";
    NSTextField *hidden = [NSTextField labelWithString:@"hidden text"];
    hidden.hidden = YES;

    // A long text, scrolled to the middle.
    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 420, 60)];
    NSMutableString *lines = [NSMutableString string];
    for (int i = 1; i <= 20000; i++) [lines appendFormat:@"Line %d of a long document.\n", i];
    text.string = lines;
    text.accessibilityLabel = @"Document";
    dispatch_async(dispatch_get_main_queue(), ^{ [text scrollRangeToVisible:[lines rangeOfString:@"Line 9000 "]]; });

    // A list with more in it than fits.
    NSMutableArray *days = [NSMutableArray array];
    for (NSString *day in @[@"Monday", @"Tuesday", @"Wednesday", @"Thursday", @"Friday"]) {
        [days addObject:[NSButton checkboxWithTitle:day target:nil action:nil]];
    }
    NSStackView *week = [NSStackView stackViewWithViews:days];
    week.orientation = NSUserInterfaceLayoutOrientationVertical;
    week.alignment = NSLayoutAttributeLeading;
    week.frame = NSMakeRect(0, 0, 400, week.fittingSize.height);

    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 420, 160)];
    table.accessibilityLabel = @"Notes";
    for (NSString *title in @[@"Title", @"edit"]) {
        NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:title];
        c.title = [title isEqual:@"edit"] ? @"" : title;
        c.width = 190;
        [table addTableColumn:c];
    }
    table.dataSource = rows;
    table.delegate = rows;
    [table reloadData];
    // Scrolled to row 1,500, which ends up as the last one in view.
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1498] byExtendingSelection:NO];
    dispatch_async(dispatch_get_main_queue(), ^{ [table scrollRowToVisible:1499]; });

    NSStackView *all = [NSStackView stackViewWithViews:@[
        row(@[create, share, delete, hostile]), row(@[name, empty, password]), row(@[dark, size, volume]), hidden,
        scrolling(text, 60), scrolling(week, 50), scrolling(table, 130)]];
    all.orientation = NSUserInterfaceLayoutOrientationVertical;
    return all;
}

static void openSheet(NSWindow *on) {
    QuietWindow *sheet = window(@"", NSMakeRect(0, 0, 260, 90));
    NSTextField *name = [NSTextField textFieldWithString:@"Untitled"];
    name.accessibilityLabel = @"Project name";
    sheet.contentView = [NSStackView stackViewWithViews:@[
        [NSTextField labelWithString:@"New project"], name, [NSButton buttonWithTitle:@"Create" target:nil action:nil]]];
    [on beginSheet:sheet completionHandler:^(NSModalResponse r) { (void)r; }];
}

static void openAlert(void) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Delete this project?";
    alert.informativeText = @"You can't undo this.";
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert runModal];
}

static NSPopUpButton *popupIn(NSView *view) {
    if ([view isKindOfClass:NSPopUpButton.class]) return (NSPopUpButton *)view;
    for (NSView *v in view.subviews) {
        NSPopUpButton *found = popupIn(v);
        if (found) return found;
    }
    return nil;
}

// Stands in for a slow server: answers late://PATH with that file, after 1.3 seconds.
@interface SlowServer : NSObject <WKURLSchemeHandler>
@end
@implementation SlowServer
- (void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
    (void)web;
    after(1300, ^{
        NSURL *url = task.request.URL;
        NSData *page = [NSData dataWithContentsOfFile:url.path];
        [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:url MIMEType:@"text/html"
            expectedContentLength:(NSInteger)page.length textEncodingName:@"utf-8"]];
        [task didReceiveData:page];
        [task didFinish];
    });
}
- (void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task { (void)web, (void)task; }
@end

@interface WKWebView (Private)
- (pid_t)_webProcessIdentifier;
@end

// Stops or continues a process, and says so once it's true.
static void freeze(pid_t page, BOOL on) {
    struct proc_bsdinfo info;
    kill(page, on ? SIGSTOP : SIGCONT);
    for (int i = 0; i < 100; i++) {
        if (proc_pidinfo(page, PROC_PIDTBSDINFO, 0, &info, sizeof info) != sizeof info) return;
        if ((info.pbi_status == SSTOP) == on) {
            puts(on ? "stopped" : "went on");
            fflush(stdout);
            return;
        }
        usleep(1000);
    }
}

static void stall(WKWebView *web, int64_t ms) {
    after(ms, ^{
        pid_t page = web._webProcessIdentifier;
        // The page's process may not have started yet.
        if (page <= 1) return stall(web, 5);
        freeze(page, YES);
        after(2000, ^{ freeze(page, NO); });
    });
}

static WKWebView *webContent(NSString *path, NSRect frame, BOOL late) {
    WKWebViewConfiguration *setup = [WKWebViewConfiguration new];
    [setup setURLSchemeHandler:[SlowServer new] forURLScheme:@"late"];
    WKWebView *web = [[WKWebView alloc] initWithFrame:frame configuration:setup];
    NSURL *page = [NSURL fileURLWithPath:path];
    if ([path hasPrefix:@"http"]) {
        [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:path]]];
    } else if (late) {
        [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[@"late://" stringByAppendingString:page.path]]]];
    } else {
        [web loadFileURL:page allowingReadAccessToURL:page.URLByDeletingLastPathComponent];
    }
    return web;
}

static id attribute(id element, NSString *name) {
    CFTypeRef v = NULL;
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)name, &v);
    return CFBridgingRelease(v);
}

static id firstCheckbox(id element, int depth) {
    if ([attribute(element, @"AXRole") isEqual:@"AXCheckBox"]) return element;
    if (depth == 0) return nil;
    for (id child in attribute(element, @"AXChildren")) {
        id found = firstCheckbox(child, depth - 1);
        if (found) return found;
    }
    return nil;
}

static int tells(pid_t pid) {
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    id box = firstCheckbox([attribute(app, @"AXWindows") firstObject], 40);
    puts(!box ? "no checkbox" : [attribute(box, @"AXValue") isKindOfClass:NSNumber.class] ? "yes" : "no");
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 3 && strcmp(argv[1], "tells") == 0) return tells(atoi(argv[2]));
        NSString *mode = argc > 1 ? @(argv[1]) : @"native";
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        Rows *rows = [Rows new];
        NSRect frame = NSMakeRect(80, 80, 640, 500);
        QuietWindow *other = window(@"Other window", NSMakeRect(740, 80, 200, 100));
        [other.contentView addSubview:[NSTextField labelWithString:@"text from another window"]];
        QuietWindow *main = window(@"Projects", frame);
        BOOL stalls = [mode isEqual:@"stall"];
        if (argc > 2) {
            WKWebView *web = webContent(@(argv[2]), frame, [mode isEqual:@"late"]);
            main.contentView = web;
        } else {
            main.contentView = nativeContent(rows);
        }
        // The window to read is the app's frontmost one.
        [main orderBack:nil];
        [other orderBack:nil];
        if ([mode isEqual:@"sheet"]) openSheet(main);
        // A page that stalls has to be looked at while it's loading.
        after(stalls ? 0 : 500, ^{
            // Stop rather than run while holding someone's keyboard.
            if (app.active || app.keyWindow) { fprintf(stderr, "the test window took the keyboard\n"); exit(1); }
            printf("%d\n", getpid());
            fflush(stdout);
            if ([mode isEqual:@"frozen"]) sleep(30);
            // These two go on until they're closed.
            if ([mode isEqual:@"alert"]) openAlert();
            if ([mode isEqual:@"menu"]) [popupIn(main.contentView) performClick:nil];
            if (stalls) stall((WKWebView *)main.contentView, argc > 3 ? atoi(argv[3]) : 0);
        });
        after(120000, ^{ exit(0); });
        [app run];
    }
}
