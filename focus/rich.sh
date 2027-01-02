#!/bin/bash
# How text boxes on a page end their text. Only on a virtual Mac.
cd "$(dirname "$0")"
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
mkdir -p out; xcrun clang -fobjc-arc -framework Cocoa rich.m -o rich || exit 1
electron=$(../scripts/electron.sh) || exit 1
page="file://$PWD/rich.html"
"$electron" main.js "$page" > out/electron.pid 2> /dev/null & sleep 7; echo "######## electron"; ./rich "$(head -1 out/electron.pid)"; kill "$(head -1 out/electron.pid)"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir="$PWD/chrome.data" "$page" > /dev/null 2>&1 & chrome=$!
sleep 8; echo "######## chrome"; ./rich $chrome; screencapture -x out/rich.png; kill $chrome
open -a Safari "$page"; sleep 7; echo "######## safari"; ./rich "$(pgrep -x Safari)"; pkill -x Safari
exit 0
