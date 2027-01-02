#!/usr/bin/env bash
# A throwaway: which letters get lost in Chrome after a line break, and what the page sees of them.
set -u
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This types into real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")/.."
out=$PWD/.build/lost
mkdir -p "$out"
cp "$(dirname "$0")/vm_only.h" "$out/" 2>/dev/null
xcrun clang -fobjc-arc -O1 -Wno-unused-function -framework Cocoa -framework Carbon scripts/lost.m -o "$out/lost" || exit 1
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive || exit 1
/usr/bin/python3 scripts/act.py serve "$out/web.log" > "$out/web.port" & sleep 1
address=http://127.0.0.1:$(cat "$out/web.port")
chrome() { "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$out/$1" "$address/events.html" > /dev/null 2>&1 & p=$!; sleep 6; }
chrome one
/usr/bin/python3 scripts/explore.py .build/bloodrive "$p" "$out/chrome" > "$out/act.txt" 2>&1 <<'EOF'
type {P1} "\nBye"
type {P2} "\nHello"
type {P3} "\nB"
type {P4} "\nSee you\nBob"
type {P5} "Bye"
type {P6} "\n123456"
type {D1} "\nBye"
type {D1} "\nBye"
type {D2} "\nSee you soon, my friend, in the town by the sea.\nYours, Bob"
type {D3} "Bye"
type {D3} "\nBye"
EOF
kill "$p"; cp "$out/web.log" "$out/act.log"; grep -A1 "^##### >" "$out/act.txt" | grep -v "^--"; cat "$out/act.log"
chrome two
"$out/lost" "$p" | tee "$out/probe.txt"; kill "$p"
