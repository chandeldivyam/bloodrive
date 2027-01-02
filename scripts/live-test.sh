#!/usr/bin/env bash
# Reads real windows and compares the result, line by line, with the .txt files in fixture/.
#
#   live-test.sh            our own test windows. They can't take the keyboard, so this is
#                           safe on a Mac someone is using.
#   live-test.sh electron   also our pages in Electron, which is just as safe. It's
#                           downloaded the first time.
#   live-test.sh apps       also Safari, Chrome and some of Apple's apps. Those open in front
#                           of everything, so this only runs on a virtual Mac.
#
# Needs a desktop session, and Accessibility access for the app you run it from. The
# lists and the times end up in .build/live/.
set -uo pipefail
cd "$(dirname "$0")/.."
virtual=$(sysctl -n kern.hv_vmm_present)
if [ "${1:-}" = apps ] && [ "$virtual" != 1 ]; then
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

# show FILE: on a virtual Mac, prints it without control characters. On yours it only says
# where the file is: if something went wrong, it could hold text from your own windows.
show() {
    if [ "$virtual" = 1 ]; then LC_ALL=C tr -d '\001-\010\013-\037\177' < "$1"; else echo "see $1"; fi
}

# pid_in FILE: waits for an app to write its pid, which comes first.
pid_in() {
    for _ in $(seq 200); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done
    echo "$1 never got a pid" >&2
    echo 1
}

# How the program reports later looks. Only what matches this gets printed.
later='[0-9]+ more( \([0-9a-z, ]+\))?: median [0-9.]+, p95 [0-9.]+, slowest [0-9.]+ ms'

# look NAME PID TIMES: reads the app's window as soon as there is one (NAME.first.txt), and
# then TIMES more (NAME.txt) to see how long that takes. No look may be incomplete.
look() {
    local tries=1 end=$((SECONDS + 20))
    # While an app is still starting, its window isn't there, or not all of it.
    until .build/bloodrive see --pid "$2" > "$out/$1.first.txt" 2> "$out/$1.first.time" &&
        head -1 "$out/$1.first.txt" | grep -q '· everything visible$'; do
        [ $SECONDS -lt $end ] || { fail "$1" "never complete"; show "$out/$1.first.txt"; show "$out/$1.first.time"; break; }
        tries=$((tries + 1))
        sleep 0.5
    done
    local again
    for again in once twice; do
        .build/bloodrive see --pid "$2" --times "$3" > "$out/$1.txt" 2> "$out/$1.time" || { fail "$1" "couldn't be read"; show "$out/$1.time"; break; }
        if head -1 "$out/$1.txt" | grep -q '· everything visible$' && ! grep -q incomplete "$out/$1.time"; then break; fi
        # An app can be too busy to answer for a moment. If that's so again, it's our fault.
        if [ $again = once ]; then echo "$1: a later look was incomplete, so once more. $(head -1 "$out/$1.time")"
        else fail "$1" "a later look was incomplete, twice"; fi
    done
    printf '%-14s first %7.1f ms (try %d), then %s\n' "$1" \
        "$(grep -oE '[0-9.]+ ms' "$out/$1.first.time" | head -1 | tr -d ' ms')" "$tries" \
        "$(grep -oE "$later" "$out/$1.time")" | tee -a "$out/times.txt"
}

# steady NAME: nothing changes in our own windows, so every look has to give the same list.
steady() { ! grep -q 'unlike the first' "$out/$1.time" || fail "$1" "the window didn't change, and the list did"; }

# same NAME EXPECTED GOT
same() { diff -u "$2" "$3" > "$out/$1.diff" || { fail "$1" "the list isn't what it should be"; show "$out/$1.diff"; }; }

# same_page NAME EXPECTED: compares only the page, and without the numbers, because every
# browser has its own buttons around it.
same_page() {
    local at
    sed -E 's/^( *)#[0-9]+ /\1/' "$out/$1.txt" > "$out/$1.page"
    at=$(grep -nxF -m1 -- "$(head -1 "$2")" "$out/$1.page" | cut -d: -f1)
    tail -n "+${at:-1}" "$out/$1.page" | head -n "$(wc -l < "$2")" > "$out/$1.part"
    same "$1" "$2" "$out/$1.part"
}

# Each window opens right before it's read. They open behind everything else, and browsers
# stop describing a page that has been covered for a few seconds.
.build/fixture native > "$out/native.pid" &
look native "$(pid_in "$out/native.pid")" 100
steady native
same native fixture/native.txt "$out/native.first.txt"
same native fixture/native.txt "$out/native.txt"
.build/fixture sheet > "$out/sheet.pid" &
look sheet "$(pid_in "$out/sheet.pid")" 30
steady sheet
same sheet fixture/sheet.txt "$out/sheet.txt"
for page in form mail; do
    .build/fixture web "fixture/$page.html" > "$out/$page.pid" &
    look "$page" "$(pid_in "$out/$page.pid")" 30
    steady "$page"
    same_page "$page.first" "fixture/$page.safari.txt"
    same_page "$page" "fixture/$page.safari.txt"
done

# A page that's slow to arrive has to be waited for, and not pass for an empty window.
.build/fixture late fixture/form.html > "$out/late.pid" &
.build/bloodrive see --pid "$(pid_in "$out/late.pid")" > "$out/late.txt" 2> "$out/late.time" || { fail late "couldn't be read"; show "$out/late.time"; }
same_page late fixture/form.safari.txt

# When a page stalls while it's loading, anything goes except passing a part for all of it.
moments="20 100 200 300 400"
readers=()
met=0
for at in $moments; do
    .build/fixture stall fixture/form.html "$at" > "$out/stall-$at.pid" &
    { .build/bloodrive see --pid "$(pid_in "$out/stall-$at.pid")" > "$out/stall-$at.txt" 2> "$out/stall-$at.time"; } &
    readers+=($!)
done
for at in $moments; do
    wait "${readers[0]}" || { fail "stall-$at" "couldn't be read"; show "$out/stall-$at.time"; }
    readers=("${readers[@]:1}")
    extent=$(head -1 "$out/stall-$at.txt" | grep -oE '(everything visible|cut short|still loading|page not ready|page is empty|[0-9]+ unreadable)$')
    took=$(grep -oE '[0-9]+' "$out/stall-$at.time" | head -1)
    echo "stalled at $at ms: ${extent:-?} after ${took:-?} ms"
    # A quick look at everything was over before the page stalled.
    if [ "$extent" != "everything visible" ] || [ "$took" -ge 1900 ]; then met=$((met + 1)); fi
    case $extent in
        "everything visible") same_page "stall-$at" fixture/form.safari.txt ;;
        "") fail "stall-$at" "doesn't say how much it saw" ;;
    esac
    # It only counts if the page really stood still, and then went on.
    for _ in $(seq 80); do [ "$(wc -l < "$out/stall-$at.pid")" -ge 3 ] && break; sleep 0.05; done
    [ "$(tail -n +2 "$out/stall-$at.pid" | tr '\n' ' ')" = "stopped went on " ] || fail "stall-$at" "the page never stalled"
done
[ "$met" -ge 3 ] || fail stall "only $met of the looks met a stalled page"

# A frozen app gets five seconds to go on. Then it has to be given up on, and named.
.build/fixture frozen > "$out/frozen.pid" &
pid=$(pid_in "$out/frozen.pid")
start=$(date +%s)
.build/bloodrive see --pid "$pid" > "$out/frozen.txt" 2> "$out/frozen.time"
[ "$(cat "$out/frozen.time")" = "fixture is not responding." ] || { fail frozen "isn't called that"; show "$out/frozen.time"; }
[ $(($(date +%s) - start)) -le 8 ] || fail frozen "took more than eight seconds"

# has NAME TEXT...: each text has to be a whole line of the list, apart from its number.
has() {
    local name=$1 text
    shift
    sed -E 's/^ *(#[0-9]+ )?//' "$out/$name.txt" > "$out/$name.plain"
    for text in "$@"; do grep -qxF -- "$text" "$out/$name.plain" || fail "$name" "missing: $text"; done
}

# left_alone NAME PID: we turn on screen reader mode in Chrome and Electron. Once we're done
# it has to be off again. That takes them about half a second.
left_alone() {
    for _ in $(seq 30); do [ "$(.build/fixture tells "$2")" = no ] && return; sleep 0.1; done
    fail "$1" "is still in screen reader mode"
}

# interrupted NAME PID SIGNAL: the same when we're stopped halfway.
interrupted() {
    .build/bloodrive see --pid "$2" --times 1000 > /dev/null 2>&1 &
    local reader=$!
    for _ in $(seq 80); do [ "$(.build/fixture tells "$2")" = yes ] && break; sleep 0.1; done
    [ "$(.build/fixture tells "$2")" = yes ] || fail "$1" "never got into screen reader mode"
    kill -"$3" "$reader"
    wait "$reader" 2> /dev/null
    left_alone "$1 after SIG$3" "$2"
}

# pid_of PROGRAM: waits for an app to start.
pid_of() {
    for _ in $(seq 60); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.25; done
    echo 1
}

# in_electron PAGE
in_electron() {
    local pid
    "$electron" fixture/electron.js "$PWD/fixture/$1.html" > "$out/electron-$1.pid" 2> /dev/null &
    pid=$(pid_in "$out/electron-$1.pid")
    look "electron-$1" "$pid" 30
    steady "electron-$1"
    same_page "electron-$1.first" "fixture/$1.chrome.txt"
    same_page "electron-$1" "fixture/$1.chrome.txt"
    if [ "$1" = form ]; then left_alone electron "$pid"; interrupted electron "$pid" TERM; fi
    kill "$pid"
}

if [ -n "${1:-}" ]; then electron=$(./scripts/electron.sh) || exit 1; fi
if [ "${1:-}" = electron ]; then
    in_electron form
    in_electron mail
fi

if [ "${1:-}" = apps ]; then
    for front in alert menu; do
        .build/fixture "$front" > "$out/$front.pid" &
        pid=$(pid_in "$out/$front.pid")
        sleep 1
        look "$front" "$pid" 30
        steady "$front"
        same "$front" "fixture/$front.txt" "$out/$front.txt"
        kill "$pid"
    done
    chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    for page in form mail; do
        "$chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic \
            --user-data-dir="$PWD/$out/chrome-$page" "file://$PWD/fixture/$page.html" > /dev/null 2>&1 &
        pid=$!
        look "chrome-$page" "$pid" 30
        same_page "chrome-$page.first" "fixture/$page.chrome.txt"
        same_page "chrome-$page" "fixture/$page.chrome.txt"
        if [ "$page" = form ]; then left_alone chrome "$pid"; interrupted chrome "$pid" HUP; fi
        kill "$pid"

        in_electron "$page"

        open -a Safari "fixture/$page.html"
        look "safari-$page" "$(pid_of Safari)" 30
        same_page "safari-$page.first" "fixture/$page.safari.txt"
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
    # The same folder as a list. There, the name of a file is in a text field.
    defaults write com.apple.finder FXPreferredViewStyle Nlsv
    killall Finder
    sleep 2
    open fixture
    sleep 2
    look finder-list "$(pid_of Finder)" 30
    has finder-list 'Finder · window "fixture" · everything visible' 'radio button "list view" · on' \
        'column "Name"' 'field with no name = "form.html"'
    grep -q '^row "form.html · .* KB · HTML document"$' "$out/finder-list.plain" || fail finder-list "a row doesn't say which file it is"
    ! grep -q '^row "Name' "$out/finder-list.plain" || fail finder-list "the column titles are listed as a row"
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
    # Settings is in front now, so it's also what gets read when we don't say which app.
    .build/bloodrive see --delay 1 > "$out/front.txt" 2> "$out/front.time" || { fail front "couldn't be read"; show "$out/front.time"; }
    has front 'System Settings · unnamed window · everything visible' 'row "General" · selected' 'button "About"'
    screencapture -x "$out/screen.png"
    for app in textedit finder finder-list calculator notes settings; do echo "=== $app"; cat "$out/$app.txt"; done
    # Our own windows open behind all others, and Safari's engine puts a page to sleep once another
    # window covers it. So the next test needs these out of the way.
    pkill -x 'TextEdit|Calculator|Notes|System Settings'
fi

# On GitHub, show the times on the run's page.
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '```'; cat "$out/times.txt"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
[ "$failed" = 0 ] && echo "live test passed"
exit "$failed"
