#!/bin/bash
# Types and clicks in five apps. Only on a virtual Mac.
cd "$(dirname "$0")"
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
out=out; mkdir -p $out
xcrun clang -fobjc-arc -framework Cocoa -framework Carbon typer3.m -o typer3 || exit 1
xcrun clang -fobjc-arc -framework Cocoa native.m -o native || exit 1
electron=$(../scripts/electron.sh) || exit 1
first() { for _ in $(seq 400); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done; echo 1; }
probe() { # NAME PID WHAT ADDRESS
    echo "######## $1"
    ./typer3 "$2" "$3" "$4" > "$out/$1.txt" 2>&1; cat "$out/$1.txt"
    screencapture -x "$out/$1.png"
    if [ -s "$out/$1.log" ]; then echo "---- what the app noticed"; cat "$out/$1.log"; fi
    sleep 1
}
./native > $out/native.log & pid=$(first $out/native.log)
probe native "$pid" page; kill "$pid"
serve() { : > "$out/$1.log"; /usr/bin/python3 ../scripts/act.py serve "$PWD/$out/$1.log" > "$out/$1.port" & address="http://127.0.0.1:$(first "$out/$1.port")/typing3.html"; }
serve electron; "$electron" main.js "$address" > $out/electron.pid 2> /dev/null &
probe electron "$(first $out/electron.pid)" page; kill "$(first $out/electron.pid)"
serve safari; open -a Safari "$address"; first $out/safari.log > /dev/null; sleep 3
probe safari "$(pgrep -x Safari)" page "${address#http://}?typed"; pkill -x Safari
serve chrome; "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/chrome.data" "$address" > /dev/null 2>&1 & chrome=$!
first $out/chrome.log > /dev/null; sleep 5
probe chrome $chrome page "${address#http://}?typed"; kill $chrome
open -a Terminal; sleep 4; probe terminal "$(pgrep -x Terminal)" terminal; pkill -x Terminal
echo > "$out/new.txt"; open -a TextEdit "$out/new.txt"; sleep 4; probe textedit "$(pgrep -x TextEdit)" textedit
pkill -x TextEdit; printf '{\\rtf1 }' > "$out/new.rtf"; open -a TextEdit "$out/new.rtf"; sleep 4; probe rich "$(pgrep -x TextEdit)" textedit; pkill -x TextEdit
