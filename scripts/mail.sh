#!/usr/bin/env bash
# A throwaway: whether Mail opens a new message without an account, and what editable pages say about themselves.
set -u
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This types into real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")/.."
out=$PWD/.build/mail
mkdir -p "$out"
xcrun clang -fobjc-arc -O1 -framework Cocoa scripts/webarea.m -o "$out/webarea" || exit 1
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive || exit 1
go() {
    echo "::group::$1"
    [ -n "$2" ] && /usr/bin/python3 scripts/explore.py .build/bloodrive "$2" "$out/$1" 2>&1 | tee "$out/$1.txt"
    echo "::endgroup::"
}
tree() { echo "::group::tree of $1"; "$out/webarea" "$2" 2>&1 | tee "$out/$1.tree.txt"; echo "::endgroup::"; screencapture -x "$out/$1.tree.png"; }
pid() { for _ in $(seq 100); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.1; done; }

open -a Mail; p=$(pid Mail); sleep 8
tree mail.start "$p"
open "mailto:ada@example.com?subject=Hi&body=Dear%20Ada"; sleep 6
tree mail.link "$p"
go mail "$p" <<'EOF'
key cmd+n
wait 2
type "Dear Ada"
EOF
tree mail.new "$p"
osascript -e 'with timeout of 8 seconds' -e 'tell application "Mail" to make new outgoing message with properties {visible:true, subject:"Hi", content:"Dear Ada"}' -e 'end timeout' 2>&1 | tail -1
sleep 2; tree mail.script "$p"
printf 'To: ada@example.com\nSubject: Hi\nX-Unsent: 1\nContent-Type: text/html; charset=utf-8\n\n<p>Dear Ada,</p><p>see <a href="https://example.com">this</a>.</p>\n' > "$out/draft.eml"
open -a Mail "$out/draft.eml"; sleep 5; tree mail.eml "$p"
go mail.eml "$p" <<'EOF'
key shift+cmd+d
wait 2
EOF
tree mail.again "$p"
kill "$p"

/usr/bin/python3 scripts/act.py serve "$out/web.log" > "$out/web.port" & sleep 1
address=http://127.0.0.1:$(cat "$out/web.port")
pages() {
    tree "$1.old" "$2"
    go "$1.old" "$2" <<'EOF'
key tab
key tab
type " and Bob"
EOF
    tree "$1.old.after" "$2"
}
echo "== Safari" >> "$out/web.log"; open -a Safari "$address/old.html"; p=$(pid Safari); sleep 6; pages safari "$p"; open -a Safari "$address/whole.html"; sleep 4; tree safari.whole "$p"; kill "$p"
for page in old whole; do
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --guest --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$out/chrome.$page" "$address/$page.html" > /dev/null 2>&1 &
    p=$!; sleep 6; echo "== Chrome" >> "$out/web.log"
    echo "wait 3" | go "chrome.$page.look" "$p"
    if [ $page = old ]; then pages chrome "$p"; else tree chrome.whole "$p"; fi
    kill "$p"
done
cat "$out/web.log"
