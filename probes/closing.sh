#!/bin/bash
# Opens our page or window in every app, one after the other, and follows its popup's menu.
mkdir -p .build && xcrun clang -fobjc-arc -O1 -framework Cocoa -framework WebKit fixture/fixture.m -o .build/fixture || exit 1
xcrun clang -fobjc-arc -O1 -framework Cocoa -framework ApplicationServices probes/closing.m -o .build/closing || exit 1
electron=$(./scripts/electron.sh) || exit 1
first() { for _ in $(seq 400); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done; echo 1; }
for app in native webkit electron chrome safari; do
    echo "== $app"
    : > .build/log; : > .build/pid; : > .build/port
    if [ $app = native ]; then .build/fixture native > .build/pid & else
        /usr/bin/python3 scripts/act.py serve "$PWD/.build/log" > .build/port &
        a="http://127.0.0.1:$(first .build/port)/act.html"
        case $app in
            webkit) .build/fixture web "$a" > .build/pid & ;;
            electron) "$electron" fixture/electron.js "$a" > .build/pid 2> /dev/null & ;;
            chrome) "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/.build/data" "$a" > /dev/null 2>&1 & echo $! > .build/pid ;;
            safari) open -a Safari "$a"; sleep 4; pgrep -x Safari > .build/pid ;;
        esac
        first .build/log > /dev/null
    fi
    sleep 2
    p=$(first .build/pid)
    .build/closing "$p" Size Large 4
    kill "$p"; sleep 1
done
