// These probes send real key presses and mouse events to whatever has the focus.
// They run only on Apple's virtual Macs, never on a Mac someone is using.
#import <sys/sysctl.h>
__attribute__((constructor)) static void vm_only(void) {
  char m[64] = ""; size_t n = sizeof m - 1;
  if (sysctlbyname("hw.model", m, &n, NULL, 0) != 0 || strncmp(m, "VirtualMac", 10) != 0) {
    fprintf(stderr, "refused: this sends real input, so it runs only inside a virtual Mac\n"); _exit(3); } }
