// A throwaway: writes down every key event that goes to the apps, with its flags. It only listens.
#import <Cocoa/Cocoa.h>
static CGEventRef seen(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *info) {
    (void)proxy; (void)info;
    UniChar units[32]; UniCharCount n = 0;
    CGEventKeyboardGetUnicodeString(e, 32, &n, units);
    printf("%.1f %s place %lld flags %llx \"%s\" from %lld\n", clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6,
        type == kCGEventKeyDown ? "down" : type == kCGEventKeyUp ? "up" : type == kCGEventFlagsChanged ? "flags" : "other",
        CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode), (unsigned long long)CGEventGetFlags(e),
        [[NSString stringWithCharacters:units length:n] stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"].UTF8String,
        CGEventGetIntegerValueField(e, kCGEventSourceUnixProcessID));
    fflush(stdout);
    return e;
}
int main(void) {
    CFMachPortRef tap = CGEventTapCreate(kCGAnnotatedSessionEventTap, kCGTailAppendEventTap, kCGEventTapOptionListenOnly,
        CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventFlagsChanged), seen, NULL);
    if (!tap) { puts("no tap"); return 1; }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, tap, 0), kCFRunLoopCommonModes);
    CGEventTapEnable(tap, true);
    CFRunLoopRun();
}
