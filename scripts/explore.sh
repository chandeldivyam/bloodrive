#!/usr/bin/env bash
# A throwaway: everyday things in the apps that come with a Mac.
set -u
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This types into real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")/.."
out=$PWD/.build/explore
mkdir -p "$out/folder"
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive || exit 1
go() {
    echo "::group::$1"
    [ -n "$2" ] && /usr/bin/python3 scripts/explore.py .build/bloodrive "$2" "$out/$1" 2>&1 | tee "$out/$1.txt"
    echo "::endgroup::"
}
pid() { for _ in $(seq 100); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.1; done; }

: > "$out/first.txt"
open -a TextEdit "$out/first.txt"; p=$(pid TextEdit); sleep 3
go textedit "$p" <<'EOF'
key cmd+n
type "Groceries\n\n- eggs\n- milk\n"
key cmd+s
type "groceries"
key return
wait 1
EOF
kill "$p"

open "$out/folder"; sleep 3
go finder "$(pid Finder)" <<'EOF'
key shift+cmd+n
type "Trip to Rome"
key return
key shift+cmd+n
type "Photos\n"
wait 1
EOF
ls "$out/folder"

open -a Calculator; p=$(pid Calculator); sleep 3
go calculator "$p" <<'EOF'
key 1
key 2
key plus
key 3
key return
key cmd+c
type "4*5="
key escape
key 9
EOF
kill "$p"

open -a Notes; p=$(pid Notes); sleep 6
go notes "$p" <<'EOF'
press {Continue}
wait 2
press {Cancel}
wait 1
key cmd+n
type "Packing\nSocks\nPassport"
wait 1
key return
type "- Tickets"
EOF
kill "$p"

open -a Reminders; p=$(pid Reminders); sleep 6
go reminders "$p" <<'EOF'
key cmd+n
type "Buy milk"
key return
wait 1
EOF
kill "$p"

open -a Stickies; p=$(pid Stickies); sleep 3
go stickies "$p" <<'EOF'
key cmd+n
type "Call Ada"
key cmd+a
type "Call Bob"
EOF
kill "$p"

/usr/bin/python3 scripts/act.py serve "$out/web.log" > "$out/web.port" & sleep 1
address=http://127.0.0.1:$(cat "$out/web.port")
boxes() {
    for b in Input Area Paragraphs Breaks Lines "Last line empty" Empty "Empty paragraph" Bold "No role"; do echo "type {$b} \" and Bob\""; done
    for b in Area Paragraphs Breaks Lines "Last line empty" "Empty paragraph" "No role"; do echo "type {$b} \"\\nBye\""; done
    echo "wait 1"
    echo "type {$1} \"${address#http://}/type.html\n\""
    echo "wait 2"
    echo "set {$1} \"${address#http://}/explore.html\n\""
    echo "wait 2"
}
echo "== Safari" >> "$out/web.log"; open -a Safari "$address/explore.html"; p=$(pid Safari); sleep 6; boxes "smart search field" | go safari "$p"; kill "$p"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$out/chrome.data" "$address/explore.html" > /dev/null 2>&1 &
p=$!; sleep 6; echo "== Chrome" >> "$out/web.log"; boxes "Address and search bar" | go chrome "$p"; kill "$p"

mkdir -p "$out/firefox.data"
cat > "$out/firefox.data/user.js" <<'EOF'
user_pref("browser.aboutwelcome.enabled", false);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("termsofuse.bypassNotification", true);
user_pref("browser.startup.homepage_override.mstone", "ignore");
EOF
/Applications/Firefox.app/Contents/MacOS/firefox --no-remote --profile "$out/firefox.data" "$address/type.html" > /dev/null 2>&1 &
p=$!; sleep 10; echo "== Firefox" >> "$out/web.log"
go firefox "$p" <<'EOF'
type {Title} "Trip"
set {Title} "Journey"
type {Title} " to Rome"
key tab
type "hunter2"
key tab
type "Dear Ada,\n\nHow are you?\nSee you soon!"
key tab
type "Hi Eve\nAre you there?"
type "Are you there?\n"
key tab
type "123456"
type {Mail} "\n\nSee you\nBob"
key cmd+s
EOF
kill "$p"
cat "$out/web.log"
