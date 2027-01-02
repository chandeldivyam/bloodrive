#!/bin/bash
# What apps say about their focus while they're in the background. Only on a virtual Mac.
cd "$(dirname "$0")"
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
out=out; mkdir -p $out
xcrun clang -fobjc-arc -framework Cocoa -framework Carbon focus.m -o focus || exit 1
xcrun clang -fobjc-arc -framework Cocoa native.m -o native || exit 1
electron=$(../scripts/electron.sh) || exit 1
first() { for _ in $(seq 400); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done; echo 1; }
probe() { echo "######## $1"; ./focus "$2" "$3" "$4" 2>&1 | tee "$out/$1.txt"; screencapture -x "$out/$1.png"; }
page="file://$PWD/page.html"
./native > $out/native.log & pid=$(first $out/native.log); sleep 2
echo "######## who has the keyboard, asked by a new program"; for m in 0 1 2 3 4 5 7 8 6 0; do ./focus who $m; done
probe native "$pid" AXTextField Message; probe native-box "$pid" AXTextArea Notes; kill "$pid"
"$electron" main.js "$page" > $out/electron.pid 2> /dev/null & pid=$(first $out/electron.pid); sleep 3
echo "######## the same with Electron in front"; for m in 0 1 2 3; do ./focus who $m; done
probe electron "$pid" AXTextField Message; probe electron-rich "$pid" AXTextArea Rich; kill "$pid"
open -a Safari "$page"; sleep 6; probe safari "$(pgrep -x Safari)" AXTextField Message; probe safari-rich "$(pgrep -x Safari)" AXTextArea Rich; pkill -x Safari
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/chrome.data" "$page" > /dev/null 2>&1 & chrome=$!
sleep 7; probe chrome $chrome AXTextField Message; kill $chrome
echo "one" > "$out/a.txt"; echo "two" > "$out/b.txt"; open -a TextEdit "$out/a.txt"; sleep 3; open -a TextEdit "$out/b.txt"; sleep 3
./focus "$(pgrep -x TextEdit)" AXTextArea "*" 2>&1 | tee "$out/textedit.txt"; pkill -x TextEdit
exit 0
