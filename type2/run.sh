#!/bin/bash
# Types and clicks in five apps. Only on a virtual Mac.
cd "$(dirname "$0")"
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
out=out; mkdir -p $out
xcrun clang -fobjc-arc -framework Cocoa -framework Carbon typer2.m -o typer2 || exit 1
xcrun clang -fobjc-arc -framework Cocoa native.m -o native || exit 1
electron=$(../scripts/electron.sh) || exit 1
first() { for _ in $(seq 400); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done; echo 1; }
probe() { # NAME PID
    echo "######## $1"
    ./typer2 "$2" front "$3" > "$out/$1.front.txt" 2>&1; cat "$out/$1.front.txt"
    # Now with something else in front.
    open -b com.apple.calculator; sleep 3
    ./typer2 "$2" behind > "$out/$1.behind.txt" 2>&1; cat "$out/$1.behind.txt"
    screencapture -x "$out/$1.png"
    pkill -x Calculator
    echo "---- what the app noticed"; cat "$out/$1.log"
    sleep 1
}
./native > $out/native.log & pid=$(first $out/native.log)
probe native "$pid"; kill "$pid"
serve() { : > "$out/$1.log"; /usr/bin/python3 ../scripts/act.py serve "$PWD/$out/$1.log" > "$out/$1.port" & address="http://127.0.0.1:$(first "$out/$1.port")/typing2.html"; }
serve electron; "$electron" main.js "$address" > $out/electron.pid 2> /dev/null &
probe electron "$(first $out/electron.pid)"; kill "$(first $out/electron.pid)"
serve safari; open -a Safari "$address"; first $out/safari.log > /dev/null; sleep 3
probe safari "$(pgrep -x Safari)" "${address#http://}?typed"; pkill -x Safari
serve chrome; "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/chrome.data" "$address" > /dev/null 2>&1 & chrome=$!
first $out/chrome.log > /dev/null; sleep 5
probe chrome $chrome "${address#http://}?typed"; kill $chrome
