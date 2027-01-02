#!/usr/bin/env bash
# A throwaway: adds a made-up account to Mail, and writes an email.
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
tree() { "$out/webarea" "$2" > "$out/$1.tree.txt" 2>&1; screencapture -x "$out/$1.tree.png"; }
pid() { for _ in $(seq 100); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.1; done; }

./mailbox/cert.sh "$out/tls"
sudo security authorizationdb write com.apple.trust-settings.admin allow 2>&1 | tail -1
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$out/tls/cert.pem"; echo "trusting the certificate: $?"
echo "127.0.0.1 example.com mail.example.com imap.example.com smtp.example.com" | sudo tee -a /etc/hosts > /dev/null
: > "$out/server.log"
sudo /usr/bin/python3 -I mailbox/server.py "$out/tls/cert.pem" "$out/tls/key.pem" 993 465 "$out/server.log" 2> "$out/server.err.log" &
sleep 2
curl -sS --max-time 5 "imaps://imap.example.com/INBOX" --user ada:secret -X "STATUS INBOX (MESSAGES)"

open -a Mail; p=$(pid Mail); sleep 8
open -a Mail; sleep 1
/usr/bin/python3 mailbox/setup.py .build/bloodrive "$p" "$out/setup" 2>&1 | tee "$out/setup.txt"
tree setup "$p"
go new "$p" <<'EOF'
key cmd+n
wait 3
EOF
tree new "$p"
go letter "$p" <<'EOF'
type "eve@example.com"
key tab
key tab
type "Lunch"
key tab
type "Dear Eve,\n\nsee you at one."
wait 1
EOF
tree letter "$p"
cp "$out/server.log" "$out/server.txt"; tail -60 "$out/server.log"; cat "$out/server.err.log" | tail -20
