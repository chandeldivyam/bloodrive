#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <sys/sysctl.h>
int main(void) { @autoreleasepool {
  char model[64] = {0}; size_t n = sizeof model; sysctlbyname("hw.model", model, &n, 0, 0);
  NSDictionary *s = CFBridgingRelease(CGSessionCopyCurrentDictionary());
  printf("macOS %s on %s\n", NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String, model);
  printf("desktop session: %s, on console: %s, locked: %s\n", s ? "yes" : "no", [s[@"kCGSSessionOnConsoleKey"] boolValue] ? "yes" : "no", [s[@"CGSSessionScreenIsLocked"] boolValue] ? "yes" : "no");
  printf("accessibility: %d, listen: %d, post: %d, capture: %d\n", AXIsProcessTrusted(), CGPreflightListenEventAccess(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess());
  printf("frontmost: %s, screen %.0fx%.0f\n", NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier.UTF8String ?: "none", NSScreen.mainScreen.frame.size.width, NSScreen.mainScreen.frame.size.height);
} }
