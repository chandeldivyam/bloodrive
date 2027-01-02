#!/bin/bash
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This presses keys in real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")" && mkdir -p out
xcrun clang -fobjc-arc -O1 -Wall -Wno-unused-function -framework Cocoa -framework Carbon probe.m -o out/probe || exit 1
(cd ../boxes && exec /usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 > /dev/null 2>&1) &
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/out/chrome.data" http://127.0.0.1:8765/boxes.html > /dev/null 2>&1 &
p=$!; sleep 6; echo "################ Chrome"; out/probe $p Empty Area; kill $p
