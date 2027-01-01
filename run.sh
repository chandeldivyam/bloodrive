#!/bin/bash
# Each probe stands alone: one failing must not hide the others.
set -u
mkdir -p out bin
build() { clang -fobjc-arc -O1 -Wall -Wno-deprecated-declarations -Wno-unused-function -framework AppKit -framework ApplicationServices -framework Carbon -framework WebKit probes/$1.m -o bin/$1 || echo "BUILD FAILED $1"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
# Waits for an app to appear and prints its process id.
pid_of() { for i in $(seq 60); do p=$(pgrep -x "$1" | head -1); [ -n "$p" ] && { echo "$p"; return; }; sleep 0.5; done; }
case "$1" in
stop)
  for p in stoplat secure_app modal_app; do build $p; done
  bin/modal_app & APP=$!; sleep 2; echo "== stop speed"; limit 150 bin/stoplat $APP bin/secure_app; kill $APP ;;
web)
  for p in web webview; do build $p; done
  PAGE="$PWD/web/page.html"
  (cd web && npm i --no-audit --no-fund electron >/dev/null 2>&1; npx electron --version) &
  bin/webview "$PAGE" & V=$!; sleep 3; echo "== web"; limit 60 bin/web $V "WebKit view, no keyboard"; screencapture -x out/webview.png; kill $V
  open -na "Google Chrome" --args --no-first-run --no-default-browser-check --user-data-dir=/tmp/chrome-probe "file://$PAGE"; P=$(pid_of "Google Chrome"); sleep 4; limit 90 bin/web "$P" "Chrome"; screencapture -x out/chrome.png; kill $P
  open -a Safari "$PAGE"; P=$(pid_of Safari); sleep 4; limit 90 bin/web "$P" "Safari"; screencapture -x out/safari.png; kill $P
  wait $(jobs -p) 2>/dev/null
  (cd web && npx electron . >/dev/null 2>&1) & P=$(pid_of Electron); sleep 4; limit 90 bin/web "$P" "Electron"; screencapture -x out/electron.png; pkill -x Electron ;;
wake)
  git fetch -q --depth 1 origin step-1-see && git show FETCH_HEAD:scripts/bootstrap.sh > /tmp/b.sh && mkdir -p scripts && cp /tmp/b.sh scripts/bootstrap.sh && chmod +x scripts/bootstrap.sh
  B=$(scripts/bootstrap.sh | tail -1); cd wake; $B build wake.main -o ../bin/wake 2>&1 | grep -v 'ld: warning' | tail -5; cd ..
  echo "== wake"; limit 30 bin/wake & sleep 4; screencapture -x out/wake.png; wait ;;
esac
exit 0
