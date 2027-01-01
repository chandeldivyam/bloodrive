#!/bin/bash
# Each probe stands alone: one failing must not hide the others.
set -u
mkdir -p out bin
F="-fobjc-arc -O1 -Wall -Wno-deprecated-declarations -framework AppKit -framework ApplicationServices -framework Carbon"
for p in env stop secure_app modal_app ax; do clang $F probes/$p.m -o bin/$p || echo "BUILD FAILED $p"; done
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
echo "== env"; limit 20 bin/env
screencapture -x out/start.png && ls -la out/start.png
echo "== stop"; limit 90 bin/stop bin/secure_app
echo "== ax"; bin/modal_app & APP=$!; sleep 2; limit 90 bin/ax $APP; screencapture -x out/ax.png; kill $APP
exit 0
