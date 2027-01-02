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
find ~ -name 'groceries*' -not -path '*/Library/Caches/*' 2>/dev/null | head; kill "$p"

open "$out/folder"; sleep 3
go finder "$(pid Finder)" <<'EOF'
key shift+cmd+n
type "Trip to Rome"
key return
wait 1
EOF
ls "$out/folder"

open -a Terminal; p=$(pid Terminal); sleep 4
go terminal "$p" <<EOF
type "echo 'it works' > $out/from-terminal.txt\n"
type "seq 3\n"
key up
key return
key ctrl+l
EOF
cat "$out/from-terminal.txt"; kill "$p"

open -a Notes; p=$(pid Notes); sleep 6
go notes "$p" <<'EOF'
key cmd+n
type "Packing\nSocks\nPassport"
wait 1
EOF
kill "$p"

open -a Contacts; p=$(pid Contacts); sleep 5
go contacts "$p" <<'EOF'
key cmd+n
type "Ada"
key tab
type "Lovelace"
key cmd+s
EOF
kill "$p"

open -a Calendar; p=$(pid Calendar); sleep 5
go calendar "$p" <<'EOF'
key cmd+n
type "Lunch with Ada"
key return
EOF
kill "$p"

open -a Calculator; p=$(pid Calculator); sleep 3
go calculator "$p" <<'EOF'
type "12+30"
key return
EOF
kill "$p"

open -a "System Settings"; p=$(pid "System Settings"); sleep 5
go settings "$p" <<'EOF'
key cmd+f
type "dock"
wait 1
EOF
kill "$p"

/usr/bin/python3 scripts/act.py serve "$out/web.log" > "$out/web.port" & sleep 1
address=http://127.0.0.1:$(cat "$out/web.port")
open -a Safari "$address/type.html"; p=$(pid Safari); sleep 5
go safari "$p" <<EOF
key cmd+l
type "$address/act.html"
key return
wait 2
set {smart search field} "$address/type.html"
key return
wait 2
key cmd+t
type "$address/act.html\n"
wait 2
EOF
kill "$p"

"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$out/chrome.data" "$address/type.html" > /dev/null 2>&1 &
p=$!; sleep 6
go chrome "$p" <<EOF
key cmd+l
type "$address/act.html"
key return
wait 2
set {Address and search bar} "$address/type.html"
key return
wait 2
key cmd+t
type "$address/act.html\n"
wait 2
EOF
kill "$p"

mkdir -p "$out/firefox.data"
/Applications/Firefox.app/Contents/MacOS/firefox --no-remote --profile "$out/firefox.data" "$address/type.html" > /dev/null 2>&1 &
p=$!; sleep 10
go firefox "$p" <<'EOF'
set {Title} "Trip"
type " to Rome"
key tab
type "hunter2"
key tab
type "Dear Ada,\n\nHow are you?\nSee you soon!"
key tab
type "Hi Eve\nAre you there?"
type "Are you there?\n"
key tab
type "123456"
key cmd+s
EOF
kill "$p"
cat "$out/web.log"
