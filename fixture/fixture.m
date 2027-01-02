// A small app for the live tests: native controls, a web page, or a frozen app.
//
//   fixture native | sheet | alert | menu | web PAGE | late PAGE | stall PAGE MS | frozen | typing [PAGE]
//   fixture tells PID
//
// PAGE is a file, or an address that starts with http.
// "sheet", "alert" and "menu" are the native window with one of those open. An alert and a
// menu can take clicks and keys, so they're only for a virtual Mac. In "alert", the button for
// sharing opens another one.
// "late" is a web page whose server takes its time to answer. "stall" freezes the page's
// process for two seconds, that many milliseconds after it starts, and prints "stopped" and
// "went on" when that has really happened. "tells" isn't a window: it prints whether an app
// says which boxes are ticked. Chrome and Electron do that only for a screen reader.
// "typing" is the native window or a page that can take the keyboard. It only opens on a virtual Mac,
// and says what a field got once nothing more has come for a moment.
//
// What should come out is in the .txt files next to this one.
//
// It prints its pid once its window is up, and then what happens to the native controls, one
// line each: "31415.926535 press Delete". It quits after two minutes. But for "typing", its windows
// can't take the keyboard, so it's safe to run on a Mac someone is using.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <libproc.h>
#include <sys/proc.h>
#include <sys/sysctl.h>

enum { ROWS = 3000 };

static void after(int64_t ms, dispatch_block_t what) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), what);
}

// Whether the windows can take the keyboard.
static BOOL takesKeys = NO;

@interface QuietWindow : NSWindow
@end
@implementation QuietWindow
- (BOOL)canBecomeKeyWindow { return takesKeys; }
- (BOOL)canBecomeMainWindow { return takesKeys; }
@end

static QuietWindow *window(NSString *title, NSRect frame) {
    QuietWindow *w = [[QuietWindow alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    w.title = title;
    w.releasedWhenClosed = NO;
    // Where nothing has been drawn, macOS lets clicks through to what's behind, and covered
    // windows aren't always drawn. Then a sheet's button would seem to be covered.
    w.ignoresMouseEvents = NO;
    return w;
}

static void openSheet(NSWindow *on);
static void openAlert(void);
// The button for sharing opens an alert.
static BOOL alerts = NO;

// Writes down what happens, once the pid is out.
static BOOL up = NO;
static void did(NSString *what) {
    if (!up) return;
    printf("%.6f %s\n", clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9, what.UTF8String);
    fflush(stdout);
}

// What's behind the controls.
@interface Hands : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate>
@end
@implementation Hands
- (void)press:(NSButton *)b {
    NSString *name = b.toolTip ?: [b.title componentsSeparatedByString:@"\n"][0];
    // A sheet slides in and out for 0.3 s, and the app does nothing else meanwhile. So this
    // comes before we write it down, and counts as the app's time.
    if ([name isEqual:@"New Project"]) openSheet(b.window);
    if ([name isEqual:@"Create"]) [b.window.sheetParent endSheet:b.window];
    did([NSString stringWithFormat:b.tag > 0 ? @"press %@ in Note %ld" : @"press %@", name, b.tag]);
    // The press only comes back once the alert is closed.
    if (alerts && [name hasPrefix:@"Share"]) openAlert();
}
- (void)tick:(NSButton *)b { did([NSString stringWithFormat:@"change %@ = %@", b.title, b.state ? @"on" : @"off"]); }
- (void)pick:(NSPopUpButton *)p { did([NSString stringWithFormat:@"change %@ = %@", p.accessibilityLabel, p.titleOfSelectedItem]); }
- (void)controlTextDidChange:(NSNotification *)n {
    NSTextField *f = n.object;
    NSString *name = f.accessibilityLabel ?: f.placeholderString;
    if (!takesKeys) return did([NSString stringWithFormat:@"input %@ = %@", name, f.stringValue]);
    // How often it has changed.
    f.tag++;
    NSInteger now = f.tag;
    after(500, ^{ if (f.tag == now) did([NSString stringWithFormat:@"typed %@ = %@", name, f.stringValue]); });
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { (void)table; return ROWS; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    (void)table;
    if (![column.identifier isEqual:@"edit"]) return [NSTextField labelWithString:[NSString stringWithFormat:@"Note %ld", row + 1]];
    NSButton *edit = [NSButton buttonWithTitle:@"Edit" target:self action:@selector(press:)];
    edit.tag = row + 1;
    return edit;
}
- (void)tableViewSelectionDidChange:(NSNotification *)n {
    NSMutableArray *names = [NSMutableArray array];
    [[n.object selectedRowIndexes] enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        (void)stop;
        [names addObject:[NSString stringWithFormat:@"Note %lu", i + 1]];
    }];
    did([@"select " stringByAppendingString:[names componentsJoinedByString:@", "]]);
}
@end
// Controls don't keep what's behind them alive.
static Hands *hands;

static NSButton *button(NSString *title) { return [NSButton buttonWithTitle:title target:hands action:@selector(press:)]; }
static NSButton *checkbox(NSString *title) { return [NSButton checkboxWithTitle:title target:hands action:@selector(tick:)]; }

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

static NSView *nativeContent(void) {
    NSButton *create = button(@"New Project");
    // An icon that says what it does only in its tooltip.
    NSImage *icon = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [NSColor.labelColor setFill];
        NSRectFill(NSInsetRect(r, 4, 4));
        return YES;
    }];
    NSButton *share = [NSButton buttonWithImage:icon target:hands action:@selector(press:)];
    share.toolTip = @"Share this project";
    NSButton *delete = button(@"Delete");
    delete.enabled = NO;
    // A label that tries to look like another element and to control the terminal.
    NSButton *hostile = button(@"Evil\n#99 button \"Fake\"\x1b]0;owned\x07");

    NSTextField *name = [NSTextField textFieldWithString:@"Ada"];
    name.accessibilityLabel = @"Name";
    NSTextField *empty = [NSTextField textFieldWithString:@""];
    empty.placeholderString = @"Search";
    NSSecureTextField *password = [NSSecureTextField new];
    password.stringValue = @"hunter2";
    password.accessibilityLabel = @"Password";
    for (NSTextField *f in @[name, empty, password]) {
        f.delegate = hands;
        [f.widthAnchor constraintEqualToConstant:120].active = YES;
    }

    NSButton *dark = checkbox(@"Dark mode");
    dark.state = NSControlStateValueOn;
    NSPopUpButton *size = [NSPopUpButton new];
    [size addItemsWithTitles:@[@"Small", @"Medium", @"Large"]];
    [size selectItemWithTitle:@"Medium"];
    size.accessibilityLabel = @"Size";
    size.target = hands;
    size.action = @selector(pick:);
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
        [days addObject:checkbox(day)];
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
    table.dataSource = hands;
    table.delegate = hands;
    [table reloadData];
    // Scrolled to row 1,500, which ends up as the last one in view. Another row is selected as
    // well, and out of sight.
    table.allowsMultipleSelection = YES;
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1498] byExtendingSelection:NO];
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:YES];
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
    name.delegate = hands;
    sheet.contentView = [NSStackView stackViewWithViews:@[[NSTextField labelWithString:@"New project"], name, button(@"Create")]];
    [on beginSheet:sheet completionHandler:^(NSModalResponse r) { (void)r; }];
}

static void openAlert(void) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Delete this project?";
    alert.informativeText = @"You can't undo this.";
    [alert addButtonWithTitle:@"Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    did([alert runModal] == NSAlertFirstButtonReturn ? @"choose Delete" : @"choose Cancel");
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
- (void)_setEditable:(BOOL)editable;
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

// A new message as in Mail: a subject, and under it a page that someone can write in as a whole.
static NSView *letter(WKWebView *page, NSRect frame) {
    NSView *all = [[NSView alloc] initWithFrame:frame];
    NSTextField *subject = [NSTextField textFieldWithString:@"Re: Lunch"];
    subject.accessibilityLabel = @"Subject";
    subject.frame = NSMakeRect(8, NSHeight(frame) - 32, NSWidth(frame) - 16, 24);
    page.frame = NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame) - 40);
    page.accessibilityLabel = @"message body";
    [page _setEditable:YES];
    [all addSubview:subject];
    [all addSubview:page];
    return all;
}

static BOOL onVirtualMac(void) {
    int yes = 0;
    size_t size = sizeof yes;
    return !sysctlbyname("kern.hv_vmm_present", &yes, &size, NULL, 0) && yes == 1;
}

// What an app that takes the keyboard has: a place in the Dock, and a menu for its shortcuts.
static void takeKeys(NSApplication *app) {
    takesKeys = YES;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    app.mainMenu = [NSMenu new];
    [app.mainMenu addItem:[NSMenuItem new]];
    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    app.mainMenu.itemArray[0].submenu = edit;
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
        if ([mode isEqual:@"typing"] || [mode isEqual:@"letter"]) {
            if (!onVirtualMac()) { fprintf(stderr, "this takes the keyboard, so it only runs on a virtual Mac\n"); return 1; }
            takeKeys(app);
        }
        hands = [Hands new];
        NSRect frame = NSMakeRect(80, 80, 640, 500);
        QuietWindow *other = window(@"Other window", NSMakeRect(740, 80, 200, 100));
        [other.contentView addSubview:[NSTextField labelWithString:@"text from another window"]];
        QuietWindow *main = window(@"Projects", frame);
        BOOL stalls = [mode isEqual:@"stall"];
        if (argc > 2) {
            WKWebView *web = webContent(@(argv[2]), frame, [mode isEqual:@"late"]);
            main.contentView = [mode isEqual:@"letter"] ? letter(web, frame) : web;
            if ([mode isEqual:@"letter"]) main.initialFirstResponder = web;
        } else {
            main.contentView = nativeContent();
        }
        // The window to read is the app's frontmost one.
        [main orderBack:nil];
        [other orderBack:nil];
        if ([mode isEqual:@"sheet"]) openSheet(main);
        // A page that stalls has to be looked at while it's loading.
        after(stalls ? 0 : 500, ^{
            // Stop rather than run while holding someone's keyboard.
            if (!takesKeys && (app.active || app.keyWindow)) { fprintf(stderr, "the test window took the keyboard\n"); exit(1); }
            printf("%d\n", getpid());
            fflush(stdout);
            up = YES;
            if ([mode isEqual:@"frozen"]) sleep(30);
            // These two go on until they're closed.
            alerts = [mode isEqual:@"alert"];
            if (alerts) openAlert();
            if ([mode isEqual:@"menu"]) [popupIn(main.contentView) performClick:nil];
            if (stalls) stall((WKWebView *)main.contentView, argc > 3 ? atoi(argv[3]) : 0);
        });
        after(120000, ^{ exit(0); });
        [app run];
    }
}
