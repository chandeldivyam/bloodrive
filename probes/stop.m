// Which ways of noticing a person survive macOS secure input? "person" events use the hardware source state.
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <stdatomic.h>
#import <spawn.h>
#import <pthread.h>
#import "vm_only.h"
extern char **environ;
static _Atomic int sess[64], hid[64], hotDown[4], hotUp[4], tapOff, lastPid, ownSeen;
static CGEventRef onSess(CGEventTapProxy p, CGEventType t, CGEventRef e, void *u) {
  if (t == kCGEventTapDisabledByTimeout || t == kCGEventTapDisabledByUserInput) { tapOff++; return e; }
  if (t < 64) sess[t]++;
  lastPid = (int)CGEventGetIntegerValueField(e, kCGEventSourceUnixProcessID);
  if (CGEventGetIntegerValueField(e, kCGEventSourceUserData) == 0xB10D) ownSeen++;
  return e; }
static CGEventRef onHid(CGEventTapProxy p, CGEventType t, CGEventRef e, void *u) { if (t < 64) hid[t]++; return e; }
static OSStatus onHot(EventHandlerCallRef c, EventRef e, void *u) {
  EventHotKeyID i; GetEventParameter(e, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof i, NULL, &i);
  if (i.id < 4) { if (GetEventKind(e) == kEventHotKeyPressed) hotDown[i.id]++; else hotUp[i.id]++; } return noErr; }
static void *tapThread(void *u) { @autoreleasepool {
  CGEventMask m = CGEventMaskBit(kCGEventKeyDown)|CGEventMaskBit(kCGEventKeyUp)|CGEventMaskBit(kCGEventFlagsChanged)|CGEventMaskBit(kCGEventMouseMoved)|CGEventMaskBit(kCGEventLeftMouseDown)|CGEventMaskBit(kCGEventScrollWheel);
  CFMachPortRef a = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, m, onSess, NULL);
  CFMachPortRef b = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, m, onHid, NULL);
  printf("taps: session %s, hid %s\n", a ? "ok" : "REFUSED", b ? "ok" : "REFUSED"); fflush(stdout);
  if (a) CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, a, 0), kCFRunLoopCommonModes);
  if (b) CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, b, 0), kCFRunLoopCommonModes);
  CFRunLoopRun(); } return NULL; }
typedef struct { const char *name; CGEventType type; int key; } Ev;
static const Ev evs[] = {{"letter a", kCGEventKeyDown, 0}, {"Esc", kCGEventKeyDown, 53}, {"F18 hold", kCGEventKeyDown, 79}, {"right option", kCGEventFlagsChanged, 61}, {"mouse move", kCGEventMouseMoved, -1}, {"click", kCGEventLeftMouseDown, -1}, {"scroll", kCGEventScrollWheel, -1}};
static void post(CGEventSourceRef s, const Ev *ev, bool down, bool own, int step) {
  CGPoint p = {600 + step, 330}; CGEventRef e = NULL;
  if (ev->type == kCGEventKeyDown) e = CGEventCreateKeyboardEvent(s, ev->key, down);
  else if (ev->type == kCGEventFlagsChanged) { e = CGEventCreateKeyboardEvent(s, ev->key, down); CGEventSetType(e, kCGEventFlagsChanged); CGEventSetFlags(e, down ? kCGEventFlagMaskAlternate | 0x40 : 0); }
  else if (ev->type == kCGEventMouseMoved) { if (!down) return; e = CGEventCreateMouseEvent(s, kCGEventMouseMoved, p, 0); }
  else if (ev->type == kCGEventLeftMouseDown) e = CGEventCreateMouseEvent(s, down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, (CGPoint){600, 330}, kCGMouseButtonLeft);
  else { if (!down) return; e = CGEventCreateScrollWheelEvent(s, kCGScrollEventUnitPixel, 1, 3); }
  if (own) CGEventSetIntegerValueField(e, kCGEventSourceUserData, 0xB10D);
  CGEventPost(own ? kCGSessionEventTap : kCGHIDEventTap, e); CFRelease(e); }
static void round_(bool secure) {
  for (int own = 0; own < 2; own++) {
    CGEventSourceRef s = CGEventSourceCreate(own ? kCGEventSourceStatePrivate : kCGEventSourceStateHIDSystemState);
    for (size_t i = 0; i < sizeof evs / sizeof *evs; i++) { const Ev *ev = &evs[i];
      int s0 = sess[ev->type], h0 = hid[ev->type], d0 = hotDown[1] + hotDown[2], u0 = hotUp[1] + hotUp[2], o0 = ownSeen; lastPid = -1;
      uint32_t c0 = CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, ev->type), b0 = CGEventSourceCounterForEventType(kCGEventSourceStateCombinedSessionState, ev->type);
      post(s, ev, true, own, (int)i * 7 + own); usleep(120000);
      int held = ev->key >= 0 ? CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, ev->key) : -1, heldC = ev->key >= 0 ? CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, ev->key) : -1;
      post(s, ev, false, own, 0); usleep(120000);
      printf("secure=%d(%d) from=%-6s %-13s | session tap %d  hid tap %d | hotkey down %d up %d | hid count +%u  session count +%u | held: hid %d session %d | source pid %s, tagged %d\n", secure, IsSecureEventInputEnabled(), own ? "us" : "person", ev->name, sess[ev->type] - s0, hid[ev->type] - h0, hotDown[1] + hotDown[2] - d0, hotUp[1] + hotUp[2] - u0,
        CGEventSourceCounterForEventType(kCGEventSourceStateHIDSystemState, ev->type) - c0, CGEventSourceCounterForEventType(kCGEventSourceStateCombinedSessionState, ev->type) - b0, held, heldC, lastPid == -1 ? "none" : lastPid == getpid() ? "ours" : lastPid == 0 ? "0" : "other", ownSeen - o0); fflush(stdout); }
    CFRelease(s); } }
int main(int c, char **v) { @autoreleasepool {
  NSApplication *app = NSApplication.sharedApplication; [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
  EventTypeSpec k[] = {{kEventClassKeyboard, kEventHotKeyPressed}, {kEventClassKeyboard, kEventHotKeyReleased}};
  InstallEventHandler(GetEventDispatcherTarget(), onHot, 2, k, NULL, NULL);
  EventHotKeyRef r1, r2; OSStatus a = RegisterEventHotKey(kVK_Escape, 0, (EventHotKeyID){'blud', 1}, GetEventDispatcherTarget(), 0, &r1), b = RegisterEventHotKey(kVK_F18, 0, (EventHotKeyID){'blud', 2}, GetEventDispatcherTarget(), 0, &r2);
  printf("hotkeys: Esc %d, F18 %d (0 is ok)\n", (int)a, (int)b); fflush(stdout);
  pthread_t t; pthread_create(&t, NULL, tapThread, NULL);
  const char *child = v[1];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    usleep(700000); round_(false);
    pid_t pid; char *args[] = {(char *)child, NULL}; posix_spawn(&pid, child, NULL, NULL, args, environ);
    for (int i = 0; i < 100 && !IsSecureEventInputEnabled(); i++) usleep(50000);
    printf("secure input on: %d\n", IsSecureEventInputEnabled()); usleep(500000); round_(true);
    printf("taps switched off by macOS: %d\n", tapOff); fflush(stdout); kill(pid, SIGKILL); exit(0); });
  [app run]; } }
