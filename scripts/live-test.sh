#!/usr/bin/env bash
# Reads real windows and compares the result, line by line, with the .txt files in fixture/.
#
#   live-test.sh         our own test windows. They can't take the keyboard, so this is
#                        safe on a Mac someone is using.
#   live-test.sh apps    also Safari, Chrome, Electron and some of Apple's apps. Those open
#                        in front of everything, so this only runs on a virtual Mac.
#
# Needs a desktop session, and Accessibility access for the app you run it from. The
# lists and the times end up in .build/live/.
set -uo pipefail
cd "$(dirname "$0")/.."
if [ "${1:-}" = apps ] && [ "$(sysctl -n kern.hv_vmm_present)" != 1 ]; then
    echo "This would open apps in front of your work, so it only runs on a virtual Mac." >&2
    exit 1
fi
out=.build/live
rm -rf "$out" && mkdir -p "$out"
trap 'kill $(jobs -p) 2>/dev/null' EXIT
xcrun clang -fobjc-arc -O1 -Wall -Wextra -Werror -framework Cocoa -framework WebKit \
    fixture/fixture.m -o .build/fixture || exit 1
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive || exit 1

failed=0
fail() { echo "FAILED  $1: $2"; failed=1; }

# pid_in FILE: waits for an app to write its pid.
pid_in() {
    for _ in $(seq 200); do [ -s "$1" ] && { cat "$1"; return; }; sleep 0.05; done
    echo "$1 never got a pid" >&2
    echo 1
}

# look NAME PID TIMES: reads the app's window, and says how long that took.
look() {
    local ok tries=0 end=$((SECONDS + 20))
    while :; do
        .build/bloodrive see --pid "$2" --times "$3" > "$out/$1.txt" 2> "$out/$1.time"
        ok=$?
        tries=$((tries + 1))
        # An app that's still starting has no window yet, or no page in it.
        cat "$out/$1.time" "$out/$1.txt" | grep -qE 'no window to read|· page (not ready|is empty)$' && [ $SECONDS -lt $end ] || break
        sleep 0.5
    done
    [ "$ok" = 0 ] || fail "$1" "$(cat "$out/$1.time")"
    [ $tries = 1 ] || echo " (ready at try $tries)" >> "$out/$1.time"
    printf '%-16s %s\n' "$1" "$(cat "$out/$1.time")" | tee -a "$out/times.txt"
    grep -q 'unlike the first' "$out/$1.time" && fail "$1" "the window didn't change, and the list did"
}

# compare EXPECTED GOT: shows the differences without control characters. If one ever got
# into a list, it shouldn't reach the terminal too.
compare() { diff -u "$1" "$2" > "$out/diff" || { LC_ALL=C tr -d '\001-\010\013-\037\177' < "$out/diff"; return 1; }; }

same() { compare "$2" "$3" || fail "$1" "the list isn't what it should be"; }

# same_page NAME EXPECTED: compares only the page, and without the numbers, because every
# browser has its own buttons around it.
same_page() {
    local at
    sed -E 's/^( *)#[0-9]+ /\1/' "$out/$1.txt" > "$out/$1.page"
    at=$(grep -nxF -m1 -- "$(head -1 "$2")" "$out/$1.page" | cut -d: -f1)
    tail -n "+${at:-1}" "$out/$1.page" | head -n "$(wc -l < "$2")" > "$out/$1.part"
    compare "$2" "$out/$1.part" || fail "$1" "the page isn't what it should be"
}

# Each window opens right before it's read. They open behind everything else, and browsers
# stop describing a page that has been covered for a few seconds.
.build/fixture native > "$out/native.pid" &
look native "$(pid_in "$out/native.pid")" 100
same native fixture/native.txt "$out/native.txt"
for page in form mail; do
    .build/fixture web "fixture/$page.html" > "$out/$page.pid" &
    look "$page" "$(pid_in "$out/$page.pid")" 30
    same_page "$page" "fixture/$page.safari.txt"
done

# A page that's slow to arrive has to be waited for, and not pass for an empty window.
.build/fixture late fixture/form.html > "$out/late.pid" &
.build/bloodrive see --pid "$(pid_in "$out/late.pid")" > "$out/late.txt" 2> "$out/late.time" || fail late "$(cat "$out/late.time")"
same_page late fixture/form.safari.txt

# A frozen app has to be given up on in time, and named.
.build/fixture frozen > "$out/frozen.pid" &
pid=$(pid_in "$out/frozen.pid")
start=$(date +%s)
.build/bloodrive see --pid "$pid" > "$out/frozen.txt" 2> "$out/frozen.time"
[ "$(cat "$out/frozen.time")" = "fixture is not responding." ] || fail frozen "$(cat "$out/frozen.time")"
[ $(($(date +%s) - start)) -le 3 ] || fail frozen "took more than three seconds"

# has NAME TEXT...: each text has to be a whole line of the list, apart from its number.
has() {
    local name=$1 text
    shift
    sed -E 's/^ *(#[0-9]+ )?//' "$out/$name.txt" > "$out/$name.plain"
    for text in "$@"; do grep -qxF -- "$text" "$out/$name.plain" || fail "$name" "missing: $text"; done
}

# pid_of PROGRAM: waits for an app to start.
pid_of() {
    for _ in $(seq 60); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.25; done
    echo 1
}

if [ "${1:-}" = apps ]; then
    chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    electron=$(./scripts/electron.sh) || exit 1
    for page in form mail; do
        "$chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic \
            --user-data-dir="$PWD/$out/chrome-$page" "file://$PWD/fixture/$page.html" > /dev/null 2>&1 &
        pid=$!
        sleep 4
        look "chrome-$page" "$pid" 30
        same_page "chrome-$page" "fixture/$page.chrome.txt"
        kill "$pid"

        "$electron" fixture/electron.js "$PWD/fixture/$page.html" > "$out/electron-$page.pid" 2> /dev/null &
        look "electron-$page" "$(pid_in "$out/electron-$page.pid")" 30
        same_page "electron-$page" "fixture/$page.chrome.txt"
        kill %%

        open -a Safari "fixture/$page.html"
        sleep 4
        look "safari-$page" "$(pid_of Safari)" 30
        same_page "safari-$page" "fixture/$page.safari.txt"
        pkill -x Safari
        sleep 1
    done

    printf 'Dear Ada,\nthank you.\n' > "$out/letter.txt"
    open -a TextEdit "$out/letter.txt"
    look textedit "$(pid_of TextEdit)" 30
    has textedit 'TextEdit · window "letter.txt" · everything visible' \
        'text box with no name = "Dear Ada,\nthank you.\n" · focused'
    open fixture
    sleep 2
    look finder "$(pid_of Finder)" 30
    has finder 'Finder · window "fixture" · everything visible' 'row "Applications"' 'image "form.html"' \
        'radio button "icon view" · on' 'button "back" · disabled'
    open -b com.apple.calculator
    look calculator "$(pid_of Calculator)" 30
    has calculator 'Calculator · window "Calculator" · everything visible' 'text "0"' 'button "7"' 'button "Equals"'
    open -b com.apple.Notes
    sleep 3
    look notes "$(pid_of Notes)" 30
    has notes 'Notes · unnamed window · everything visible' 'text "Welcome to Notes"' 'button "Continue"'
    open -b com.apple.systempreferences
    sleep 3
    look settings "$(pid_of "System Settings")" 30
    has settings 'System Settings · unnamed window · everything visible' 'search field "Search" · empty' \
        'row "General" · selected' 'button "About"'
    screencapture -x "$out/screen.png"
    for app in textedit finder calculator notes settings; do echo "=== $app"; cat "$out/$app.txt"; done
fi

# On GitHub, show the times on the run's page.
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '```'; cat "$out/times.txt"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
[ "$failed" = 0 ] && echo "live test passed"
exit "$failed"
