#!/bin/bash
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This presses keys in real apps, so it only runs on a virtual Mac." >&2; exit 1; }
cd "$(dirname "$0")" && mkdir -p out
xcrun clang -fobjc-arc -O1 -Wall -framework Cocoa -framework Carbon probe.m -o out/probe || exit 1
pid() { for _ in $(seq 100); do pgrep -x "$1" | head -1 | grep . && return; sleep 0.1; done; }
N=45
echo "######## Calculator"; open -a Calculator; p=$(pid Calculator); sleep 3
for i in 1 2 3; do echo "look $i"; out/probe focus "$p"; sleep 0.5; done
echo "one key: 7"; out/probe key "$p" 26 none 800; out/probe focus "$p"; kill "$p"
echo "######## TextEdit"; : > out/first.txt; open -a TextEdit out/first.txt; p=$(pid TextEdit); sleep 3
for i in 1 2; do echo "cmd+n ($i)"; out/probe key "$p" $N cmd 3000; done; out/probe focus "$p"
echo "cmd+s"; out/probe key "$p" 1 cmd 2000; out/probe focus "$p"; kill "$p"
echo "######## Finder"; mkdir -p out/folder; open out/folder; sleep 3; p=$(pid Finder)
echo "before"; out/probe focus "$p"; out/probe tree "$p"
echo "shift+cmd+n"; out/probe key "$p" $N shift,cmd 2500; out/probe focus "$p"; out/probe tree "$p"
echo "Return"; out/probe key "$p" 36 none 1000; out/probe focus "$p"
echo "Return again, which edits the name"; out/probe key "$p" 36 none 1000; out/probe focus "$p"; out/probe tree "$p"
echo "######## Reminders"; open -a Reminders; p=$(pid Reminders); sleep 6; out/probe focus "$p"; out/probe key "$p" $N cmd 1500; out/probe focus "$p"; kill "$p"
echo "######## Stickies"; open -a Stickies; p=$(pid Stickies); sleep 3; out/probe focus "$p"; out/probe key "$p" $N cmd 1500; out/probe focus "$p"; kill "$p"
echo "######## Mail"; open -a Mail; p=$(pid Mail); sleep 6; out/probe focus "$p"; kill "$p"
