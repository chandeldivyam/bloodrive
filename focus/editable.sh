#!/bin/bash
# Which text boxes of macOS' own apps can be changed. Only on a virtual Mac.
cd "$(dirname "$0")"
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "only on a virtual Mac"; exit 1; }
mkdir -p out; xcrun clang -fobjc-arc -framework Cocoa editable.m -o editable || exit 1
try() { echo "######## $1"; local pid; pid=$(pgrep -x "$1" | head -1); [ -n "$pid" ] || { echo "  isn't running"; return; }; ./editable "$pid" 2>&1 | tee "out/$1.txt"; screencapture -x "out/$1.png"; }
open -a Terminal; sleep 4; try Terminal; pkill -x Terminal
echo "one" > out/free.txt; echo "two" > out/locked.txt; chmod 444 out/locked.txt; chflags uchg out/locked.txt
open -a TextEdit out/free.txt out/locked.txt; sleep 4; try TextEdit; pkill -x TextEdit; chflags nouchg out/locked.txt
open -a Console; sleep 4; try Console; pkill -x Console
open -a "Script Editor"; sleep 4; osascript -e 'tell application "Script Editor" to make new document' > /dev/null 2>&1 & sleep 5; try "Script Editor"; pkill -x "Script Editor"
open -a Notes; sleep 6; try Notes; pkill -x Notes
open -a Calculator; sleep 3; try Calculator; pkill -x Calculator
exit 0
