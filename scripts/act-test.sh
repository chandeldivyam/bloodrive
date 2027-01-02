#!/usr/bin/env bash
# Uses windows through `bloodrive act`, and compares what came of each command with the act*.txt
# files in fixture/: what it said, and what the app itself noticed, each time it noticed it.
# Then it measures how long commands take.
#
#   act-test.sh            our own test windows. Nothing goes through the keyboard or the
#                          mouse, and the windows can't take them, so this is safe on a Mac
#                          someone is using. But touching it stops a command, as it should.
#   act-test.sh electron   also our page in Electron, which is just as safe
#   act-test.sh apps       also Safari, Chrome, popups and an alert, and typing. All of that
#                          comes in front of everything, so this only runs on a virtual Mac.
#
# Needs what live-test.sh needs. What came of it and the times end up in .build/act/.
set -uo pipefail
cd "$(dirname "$0")/.."
apps="native webkit" all=
case ${1:-} in
    "") ;;
    electron) apps="$apps electron" ;;
    apps)
        if [ "$(sysctl -n kern.hv_vmm_present)" != 1 ]; then
            echo "This would open apps in front of your work, so it only runs on a virtual Mac." >&2
            exit 1
        fi
        apps="$apps electron alert chrome safari" all=all
        ;;
    *) echo "There's no \"$1\"." >&2; exit 1 ;;
esac
out=$PWD/.build/act
rm -rf "$out" && mkdir -p "$out"
trap 'kill $(jobs -p) 2>/dev/null' EXIT
xcrun clang -fobjc-arc -O1 -Wall -Wextra -Werror -framework Cocoa -framework WebKit \
    fixture/fixture.m -o .build/fixture || exit 1
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive || exit 1
[ "${1:-}" = "" ] || electron=$(./scripts/electron.sh) || exit 1

# fail NAME WHY: this can also happen in a part of the test that runs on its own.
fail() { echo "FAILED  $1: $2"; touch "$out/failed"; }

# first FILE: waits for the first line of a file.
first() {
    for _ in $(seq 400); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done
    echo "$1 is still empty" >&2
    echo 1
}

# start APP NAME [PAGE]: opens a window, and sets `pid`. What happens in it gets written to
# NAME.log. Only type.html can take the keyboard, and the native window in its place.
start() {
    local log=$out/$2.log address typing=
    [ "${3:-}" != type.html ] || typing=typing
    if [ "$1" = native ] || [ "$1" = alert ]; then
        .build/fixture "${typing:-$1}" > "$log" &
        pid=$(first "$log")
        return
    fi
    if [ "$1" = textedit ]; then
        : > "$out/letter.txt"
        open -a TextEdit "$out/letter.txt"
        for _ in $(seq 100); do pid=$(pgrep -x TextEdit) && break; sleep 0.1; done
        sleep 2
        return
    fi
    : > "$log"
    /usr/bin/python3 scripts/act.py serve "$log" > "$out/$2.port" &
    address="http://127.0.0.1:$(first "$out/$2.port")/${3:-act.html}"
    case $1 in
        webkit) .build/fixture "${typing:-web}" "$address" > "$out/$2.pid" & ;;
        electron) "$electron" fixture/electron.js $typing "$address" > "$out/$2.pid" 2> /dev/null & ;;
        chrome)
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run \
                --no-default-browser-check --use-mock-keychain --password-store=basic \
                --user-data-dir="$out/$2.data" "$address" > /dev/null 2>&1 &
            echo $! > "$out/$2.pid"
            ;;
        safari) open -a Safari "$address" ;;
    esac
    # The page says when it's there.
    first "$log" > /dev/null
    [ "$1" != safari ] || pgrep -x Safari > "$out/$2.pid"
    pid=$(first "$out/$2.pid")
}

# steps NAME PID FILE KIND: gives every command in a file.
steps() {
    if /usr/bin/python3 scripts/act.py steps .build/bloodrive "$2" "$out/$1.log" "fixture/$3" "$4" $all > "$out/$1.diff" 2>&1; then
        echo "$1: every command did what it should, and only once"
        cat "$out/$1.diff"
    else
        fail "$1" "something went differently"
        cat "$out/$1.diff"
        ! grep -q 'Stopped, because you' "$out/$1.diff" || echo "Someone used this Mac meanwhile. Please try again."
    fi
}

# times APP PID WHAT COUNT COMMAND...
times() {
    /usr/bin/python3 scripts/act.py times .build/bloodrive "$2" "$out/$1-times.log" "$1 $3" "${@:4}" > "$out/$1.$3" 2>&1 ||
        fail "$1 $3" "couldn't be timed"
    tee -a "$out/times.txt" < "$out/$1.$3"
}

# Keys go to whatever is in front, so one at a time.
if [ -n "$all" ]; then
    for app in native webkit electron chrome safari textedit; do
        file=type.txt kind=Chrome
        case $app in
            native | textedit) file=type.$app.txt ;;
            webkit | safari) kind=Safari ;;
        esac
        start $app $app-type type.html
        steps $app-type "$pid" $file $kind
        screencapture -x "$out/$app-type.png"
        kill "$pid"
    done
fi

# On GitHub, show the times on the run's page.
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '```'; cat /dev/null; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
[ -e "$out/failed" ] && exit 1
echo "act test passed"
