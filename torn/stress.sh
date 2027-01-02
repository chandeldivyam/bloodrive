#!/bin/bash
# stress.sh TREE SECONDS WAY APP COUNT [WAY APP COUNT]...
# Opens COUNT windows of our own for each way to build a chat, and runs stress.py in all of them.
set -u
here=$(cd "$(dirname "$0")" && pwd)
tree=$(cd "$1" && pwd); seconds=$2; shift 2
out=$here/out; rm -rf "$here/out"; mkdir -p "$out"
trap 'kill $(jobs -p) 2>/dev/null' EXIT
fixture=$tree/.build/fixture
electron=$(cd "$tree" && ./scripts/electron.sh) || exit 1
first() { for _ in $(seq 400); do [ -s "$1" ] && { head -1 "$1"; return; }; sleep 0.05; done; echo "$1 is still empty" >&2; echo 1; }
jobs_=()
while [ $# -gt 0 ]; do
    way=$1 app=$2 count=$3; shift 3
    for n in $(seq "$count"); do
        name=$app-$way-$n
        : > "$out/$name.log"
        /usr/bin/python3 "$tree/scripts/act.py" serve "$out/$name.log" > "$out/$name.port" &
        address="http://127.0.0.1:$(first "$out/$name.port")/chat.html?$way"
        case $app in
            webkit) "$fixture" web "$address" > "$out/$name.pid" & ;;
            electron) "$electron" "$tree/fixture/electron.js" "$address" > "$out/$name.pid" 2> /dev/null & ;;
        esac
        first "$out/$name.log" > /dev/null
        pid=$(first "$out/$name.pid")
        { /usr/bin/python3 "$here/stress.py" "$tree/scripts/act.py" "$tree/.build/bloodrive" "$pid" "$out/$name.log" "$seconds" > "$out/$name.out" 2>&1; kill "$pid"; } &
        jobs_+=($!)
    done
done
wait "${jobs_[@]}"
for f in "$out"/*.out; do echo "$(basename "$f" .out): $(head -4 "$f" | cut -c 1-330)"; done
