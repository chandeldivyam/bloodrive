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
# NAME.log. Only type.html and letter.html can take the keyboard, and the native window in their place.
start() {
    local log=$out/$2.log address typing=
    case ${3:-} in type.html) typing=typing ;; letter.html) typing=letter ;; esac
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
        webkit | mail) .build/fixture "${typing:-web}" "$address" > "$out/$2.pid" & ;;
        electron) "$electron" fixture/electron.js $typing "$address" > "$out/$2.pid" 2> /dev/null & ;;
        chrome)
            # It doesn't offer a guest to save a password or to sign in.
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run \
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

# The windows can be used side by side. But a menu comes in front of everything, and a page in
# Safari goes to sleep once another window covers it.
running=()
for app in chrome; do
    file=act.txt kind=Chrome
    case $app in
        native | alert) file=act.$app.txt ;;
        webkit | safari) kind=Safari ;;
    esac
    start $app $app
    { steps $app "$pid" $file $kind; kill "$pid"; } &
    running+=($!)
    [ -z "$all" ] || wait $!
done
wait "${running[@]}"

# Which messages are new, in every way that a page can build a chat? Ten windows of Safari's
# engine at once are too many for a virtual Mac. Then their pages don't answer in time.
for app in; do
    running=()
    for way in keep long anew table upside feed near sight reuse recycle; do
        case $way in
            sight | reuse) kind=Sparse ;;
            recycle) kind=Recycled ;;
            *) kind=Whole ;;
        esac
        start $app "$app-$way" "chat.html?$way"
        { steps "$app-$way" "$pid" chat.txt $kind; kill "$pid"; } &
        running+=($!)
        [ -z "$all" ] || [ $app != webkit ] || wait $!
    done
    wait "${running[@]}"
done

# Keys go to whatever is in front, so one at a time.
if [ -n "$all" ]; then
    for app in native webkit mail electron chrome safari textedit; do
        file=type.txt kind=Chrome page=type.html
        case $app in
            native | textedit) file=type.$app.txt ;;
            mail) file=type.$app.txt page=letter.html ;;
            webkit | safari) kind=Safari ;;
        esac
        start $app $app-type $page
        steps $app-type "$pid" $file $kind
        screencapture -x "$out/$app-type.png"
        [ $app != textedit ] || cmp fixture/type.letter.txt "$out/letter.txt" || fail $app-type "it has saved something else"
        kill "$pid"
    done
fi

# For the times nothing else may go on. In Chromium, nothing tells us that the page has answered
# if the box had the focus already, so two boxes take turns.
for app in chrome; do
    start $app $app-times
    if [ $app = native ]; then
        times $app "$pid" checkbox 40 'set {Dark mode} off' 'set {Friday} on' 'set {Dark mode} on' 'set {Friday} off'
        times $app "$pid" field 40 'set {Name} "Grace"' 'set {Name} "Ada"'
        times $app "$pid" sheet 20 'press {New Project} expect "New project"' 'press {Create} expect no "New project"'
    else
        times $app "$pid" checkbox 40 'set {Gift wrap} off' 'set {Wi-Fi} off' 'set {Gift wrap} on' 'set {Wi-Fi} on'
        times $app "$pid" field 40 'set {Name} "Grace"' 'set {Name} "Ada"'
        times $app "$pid" dialog 20 'press {New project} expect "Create a project"' 'press {Create} expect no "Create a project"'
    fi
    kill "$pid"
done

# On GitHub, show the times on the run's page.
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '```'; cat "$out/times.txt"; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
[ -e "$out/failed" ] && exit 1
echo "act test passed"
