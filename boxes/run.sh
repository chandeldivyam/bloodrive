#!/bin/bash
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This presses keys in real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")" && mkdir -p out
xcrun clang -fobjc-arc -O1 -Wall -framework Cocoa -framework Carbon probe.m -o out/probe || exit 1
pid() { for _ in $(seq 100); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.1; done; }
/usr/bin/python3 -m http.server 8765 --bind 127.0.0.1 > /dev/null 2>&1 &
names=(Area Paragraphs Breaks Lines "Last line empty" Empty "Empty paragraph" Bold "No role" Chat Mail)
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/out/chrome.data" http://127.0.0.1:8765/boxes.html > /dev/null 2>&1 &
p=$!; sleep 6; echo "################ Chrome"; out/probe $p "${names[@]}"; kill $p; sleep 1
open -a Safari http://127.0.0.1:8765/boxes.html; p=$(pid Safari); sleep 6; echo "################ Safari"; out/probe $p "${names[@]}"; kill $p
