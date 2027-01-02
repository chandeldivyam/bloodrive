#!/bin/bash
# Which window would get a click at a point? Only on a virtual Mac.
cd "$(dirname "$0")"
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
mkdir -p out
xcrun clang -fobjc-arc -framework Cocoa top.m -o top || exit 1
xcrun clang -fobjc-arc -framework Cocoa native.m -o native || exit 1
./native > out/native.log & sleep 3
./top test "$(head -1 out/native.log)" 2>&1 | tee out/top.txt
screencapture -x out/top.png
echo "---- what the app noticed"; cat out/native.log
