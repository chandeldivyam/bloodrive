#!/usr/bin/env bash
# A throwaway: adds a made-up account to Mail, and writes an email.
set -u
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This types into real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")/.."
out=$PWD/.build/mail
mkdir -p "$out"
xcrun clang -fobjc-arc -O1 -framework Cocoa scripts/webarea.m -o "$out/webarea" || exit 1
xcrun clang -fobjc-arc -O1 -framework Cocoa scripts/tap.m -o "$out/tap" || exit 1
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive || exit 1
go() {
    echo "::group::$1"
    [ -n "$2" ] && /usr/bin/python3 scripts/explore.py .build/bloodrive "$2" "$out/$1" 2>&1 | tee "$out/$1.txt"
    echo "::endgroup::"
}
tree() { "$out/webarea" "$2" > "$out/$1.tree.txt" 2>&1; screencapture -x "$out/$1.tree.png"; }
pid() { for _ in $(seq 100); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.1; done; }

# A window of our own first.
xcrun clang -fobjc-arc -O1 -framework Cocoa -framework WebKit fixture/fixture.m -o .build/fixture || exit 1
/usr/bin/python3 scripts/act.py serve "$out/own.log" > "$out/own.port" &
for _ in $(seq 100); do [ -s "$out/own.port" ] && break; sleep 0.1; done
.build/fixture letter "http://127.0.0.1:$(cat "$out/own.port")/letter.html" > "$out/own.pid" &
sleep 5; o=$(head -1 "$out/own.pid"); echo "our window: $o"
tree own "$o"
/usr/bin/python3 scripts/act.py steps .build/bloodrive "$o" "$out/own.log" fixture/type.mail.txt Chrome all > "$out/own.diff" 2>&1; echo "own window: $?"; cat "$out/own.diff" "$out/own.log"
screencapture -x "$out/own.png"; kill "$o"; open -a Mail

./mailbox/cert.sh "$out/tls"
sudo security authorizationdb write com.apple.trust-settings.admin allow 2>&1 | tail -1
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$out/tls/cert.pem"; echo "trusting the certificate: $?"
echo "127.0.0.1 example.com mail.example.com imap.example.com smtp.example.com" | sudo tee -a /etc/hosts > /dev/null
: > "$out/server.log"
sudo /usr/bin/python3 -I mailbox/server.py "$out/tls/cert.pem" "$out/tls/key.pem" 993 465 "$out/server.log" 2> "$out/server.err.log" &
for _ in $(seq 100); do nc -z imap.example.com 993 && nc -z smtp.example.com 465 && break; sleep 0.2; done
curl -sS --max-time 5 "imaps://imap.example.com/INBOX" --user ada:secret -X "STATUS INBOX (MESSAGES)"

open -a Mail; p=$(pid Mail); sleep 8
open -a Mail; sleep 1
/usr/bin/python3 mailbox/setup.py .build/bloodrive "$p" "$out/setup" 2>&1 | tee "$out/setup.txt"
tree setup "$p"
go compose "$p" <<'EOF'
key cmd+n
wait 3
EOF
tree compose "$p"
go new "$p" <<'EOF'
type "eve@example.com"
key tab
wait 1
type {Subject:|Subject} "Lunch"
type {message body|Message body|Message|message} "Dear Eve,\n\nsee you at one.\n\nAda"
wait 1
type {message body|Message body|Message|message} "\nPS: I'll bring cake."
wait 1
set {message body|Message body|Message|message} "Dear Eve,\n\nsee you at two."
wait 1
type {message body|Message body|Message|message} "\n\nAda"
wait 1
EOF
tree new "$p"
go send "$p" <<'EOF'
key cmd+shift+d
wait 5
EOF
go reply "$p" <<'EOF'
key cmd+1
wait 1
key down
wait 3
key cmd+r
wait 3
type "Sure!\n\nAda"
wait 1
type {message body|Message body|Message|message} "\nPS: I'll bring cake."
wait 1
EOF
tree reply "$p"
go send2 "$p" <<'EOF'
key cmd+shift+d
wait 5
EOF
cp "$out/server.log" "$out/server.txt"; tail -60 "$out/server.log"; cat "$out/server.err.log" | tail -20
