// Buttons that open things, and a list whose rows shift.
#import <AppKit/AppKit.h>
@interface D : NSObject <NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate> @property NSWindow *w; @property NSMutableArray *rows; @property NSTableView *t; @property NSTextField *count; @property int n; @end
@implementation D
- (void)add:(NSString *)title sel:(SEL)s x:(int)x { NSButton *b = [NSButton buttonWithTitle:title target:self action:s]; b.frame = NSMakeRect(x, 20, 130, 30); [self.w.contentView addSubview:b]; }
- (void)bump { self.n++; self.count.stringValue = [NSString stringWithFormat:@"presses %d", self.n]; }
- (void)alert { [self bump]; NSAlert *a = [NSAlert new]; a.messageText = @"Modal alert"; [a runModal]; }
- (void)sheet { [self bump]; NSAlert *a = [NSAlert new]; a.messageText = @"Sheet"; [a beginSheetModalForWindow:self.w completionHandler:^(NSModalResponse r) {}]; }
- (void)addSmall { NSButton *b = [NSButton buttonWithTitle:@"Bump" target:self action:@selector(bump)]; b.frame = NSMakeRect(580, 2, 80, 24); [self.w.contentView addSubview:b]; }
- (void)slow { [self bump]; usleep(1500000); }
- (void)removeFirst { [self.rows removeObjectAtIndex:0]; [self.t reloadData]; }
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return self.rows.count; }
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)r {
  NSTextField *f = [t makeViewWithIdentifier:@"c" owner:self]; if (!f) { f = [NSTextField labelWithString:@""]; f.identifier = @"c"; } f.stringValue = self.rows[r]; return f; }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  self.w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 700, 400) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO]; self.w.title = @"Modal probe";
  self.rows = [NSMutableArray array]; for (int i = 0; i < 300; i++) [self.rows addObject:[NSString stringWithFormat:@"Item %d", i]];
  [self add:@"Alert" sel:@selector(alert) x:20]; [self add:@"Sheet" sel:@selector(sheet) x:160]; [self add:@"Slow" sel:@selector(slow) x:300]; [self add:@"Remove first" sel:@selector(removeFirst) x:440]; [self addSmall];
  self.count = [NSTextField labelWithString:@"presses 0"]; self.count.frame = NSMakeRect(580, 25, 100, 20); [self.w.contentView addSubview:self.count];
  NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 70, 660, 300)]; self.t = [[NSTableView alloc] initWithFrame:s.bounds]; NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"c"]; c.width = 600; [self.t addTableColumn:c]; self.t.dataSource = self; self.t.delegate = self; s.documentView = self.t; [self.w.contentView addSubview:s];
  [self.w makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
@end
int main(void) { @autoreleasepool { NSApplication *a = NSApplication.sharedApplication; [a setActivationPolicy:NSApplicationActivationPolicyRegular]; D *d = [D new]; a.delegate = d; [a run]; } }
