#!/usr/bin/env bash
# A throwaway: which letters get lost in Chrome, and which flags our keys have, with the old build and the new one.
set -u
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This types into real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")/.."
out=$PWD/.build/lost
mkdir -p "$out"
xcrun clang -fobjc-arc -O1 -framework Cocoa scripts/flags.m -o "$out/flags" || exit 1
b=$(./scripts/bootstrap.sh)
BLOOD_TOOLCHAIN=local "$b" build bloodrive.main -o .build/new || exit 1
cp scripts/hands.old.m mac/hands.m
BLOOD_TOOLCHAIN=local "$b" build bloodrive.main -o .build/old || exit 1
/usr/bin/python3 scripts/act.py serve "$out/web.log" > "$out/web.port" &
for _ in $(seq 100); do [ -s "$out/web.port" ] && break; sleep 0.1; done
echo "the page is at port $(cat "$out/web.port")"
address=http://127.0.0.1:$(cat "$out/web.port")
chrome() { "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$out/$1" "$address/$2" > /dev/null 2>&1 & p=$!; sleep 6; }
for build in old new; do
    chrome $build events.html
    "$out/flags" > "$out/$build.flags.txt" & tap=$!
    : > "$out/web.log"
    /usr/bin/python3 scripts/explore.py .build/$build "$p" "$out/$build" > "$out/$build.act.txt" 2>&1 <<'EOF'
type {P1} "Bye"
type {P3} "\nBye"
type {P4} "\nSee you\nBob"
type {P5} "def"
type {D2} "\nSee you soon, my friend, in the town by the sea.\nYours, Bob"
key down
type "Bye"
EOF
    kill "$p"; cp "$out/web.log" "$out/$build.web.log"; sleep 2
    chrome $build.letters type.html
    /usr/bin/python3 scripts/explore.py .build/$build "$p" "$out/$build.letters" > "$out/$build.letters.txt" 2>&1 <<'EOF'
type {Letter} "def"
type {Mail} "\n\nSee you\nBob"
type {Mail} "\nBye"
key down
type "Bye"
type {Title} "def"
EOF
    kill "$p" $tap; sleep 2
    for f in act letters; do echo "######## $build $f"; grep -A1 "^##### >" "$out/$build.$f.txt" | grep -v "^--" | cut -c1-200; done
done
