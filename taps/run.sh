#!/bin/bash
# When does macOS show a key that's tapped while a password field hides the keyboard? Only on a virtual Mac.
cd "$(dirname "$0")/.."
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
mkdir -p taps/out
xcrun clang -fobjc-arc -O1 -framework Cocoa -framework ApplicationServices -framework Carbon -DHANDS="\"$PWD/mac/hands.m\"" fixture/stop.m -o taps/stop || exit 1
xcrun clang -fobjc-arc -O1 -framework Cocoa -framework ApplicationServices -framework Carbon taps/taps.m -o taps/taps || exit 1
taps/taps taps/stop | tee taps/out/taps.txt
