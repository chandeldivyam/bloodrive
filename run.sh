#!/bin/bash
# Each probe stands alone: one failing must not hide the others.
set -u
mkdir -p out bin
build() { clang -fobjc-arc -O1 -Wall -Wno-deprecated-declarations -Wno-unused-function -framework AppKit -framework ApplicationServices -framework Carbon -framework WebKit probes/$1.m -o bin/$1 || echo "BUILD FAILED $1"; }
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
# Waits for an app to appear and prints its process id.
pid_of() { for i in $(seq 60); do p=$(pgrep -x "$1" | head -1); [ -n "$p" ] && { echo "$p"; return; }; sleep 0.5; done; }
PAGE="$PWD/web/page.html"
case "$1" in
stop)
  for p in stoplat secure_app modal_app; do build $p; done
  bin/modal_app & APP=$!; sleep 2; echo "== stop speed"; limit 150 bin/stoplat $APP bin/secure_app; kill $APP ;;
webkit)
  build web; build press; build webview
  bin/webview "$PAGE" >/dev/null 2>&1 & V=$!; sleep 3; limit 60 bin/web $V "WebKit view, no keyboard"; screencapture -x out/webkit.png; kill -9 $V ;;
chrome)
  build web; build press; ls -d "/Applications/Google Chrome.app" && "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --version
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/chrome-probe "file://$PAGE" >/dev/null 2>&1 &
  P=$!; echo "chrome pid $P"; sleep 8; screencapture -x out/chrome.png; limit 100 bin/press "$P" "Chrome"; screencapture -x out/after.png; kill -9 $P ;;
safari)
  build web; build press; open -a Safari "$PAGE"; P=$(pid_of Safari); sleep 6; limit 90 bin/press "$P" "Safari"; screencapture -x out/after.png; screencapture -x out/safari.png ;;
electron)
  build web; build press; (cd web && npm i --no-audit --no-fund electron 2>&1 | tail -2; node node_modules/electron/install.js 2>&1 | tail -2; cat node_modules/electron/package.json | grep '"version"')
  (cd web && ./node_modules/electron/dist/Electron.app/Contents/MacOS/Electron . >/dev/null 2>&1) & P=$(pid_of Electron); sleep 5; limit 90 bin/press "$P" "Electron"; screencapture -x out/electron.png ;;
apps)
  build apps; limit 200 bin/apps com.apple.TextEdit com.apple.finder com.apple.systempreferences com.apple.Notes com.apple.calculator com.apple.iCal com.apple.reminders com.apple.ActivityMonitor com.apple.Terminal com.apple.AppStore com.apple.Passwords com.apple.Maps; screencapture -x out/apps.png ;;
look)
  build search; F="$PWD/web/form.html"
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/chrome-look "file://$F" >/dev/null 2>&1 &
  P=$!; sleep 6; echo "== Chrome, left alone"; limit 25 bin/search "$P"; echo "== Chrome, asked to wake"; limit 15 bin/search "$P" wake | head -4; screencapture -x out/chrome.png; kill -9 $P
  open -a Safari "$F"; P=$(pid_of Safari); sleep 6; echo "== Safari"; limit 30 bin/search "$P"; screencapture -x out/safari.png ;;
states)
  # What Chrome's full mode costs and changes.
  clang -fobjc-arc -O1 -Wall -DPRESS -framework AppKit -framework ApplicationServices probes/states.m -o bin/states
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/c1 "file://$PWD/web/form.html" >/dev/null 2>&1 & P=$!
  sleep 5; screencapture -x out/before.png; echo "== Chrome"; limit 45 bin/states $P; screencapture -x out/after.png; echo "== once more"; limit 30 bin/states $P; kill -9 $P ;;
fill)
  # What wakes a browser's page, and what a page that isn't there yet looks like.
  build fill; F="$PWD/web/form.html"; B=(--no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic)
  C="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  "$C" "${B[@]}" --user-data-dir=/tmp/c1 "file://$F" >/dev/null 2>&1 & P=$!; sleep 5
  echo "== Chrome, left alone"; limit 10 bin/fill $P 4; echo "== Chrome, role asked"; limit 10 bin/fill $P 5 role; kill -9 $P
  echo "== Chrome, role asked as it starts"; "$C" "${B[@]}" --user-data-dir=/tmp/c2 "file://$F" >/dev/null 2>&1 & P=$!; sleep 0.5; limit 12 bin/fill $P 8 role; kill -9 $P
  echo "== Safari, from launch"; open -a Safari "$F"; limit 15 bin/fill "$(pid_of Safari)" 10 role; screencapture -x out/safari.png
  echo "== Safari, next page"; open -a Safari "$PAGE"; limit 8 bin/fill "$(pid_of Safari)" 4; pkill -9 -x Safari; sleep 1
  echo "== Safari, no page"; open -a Safari; limit 8 bin/fill "$(pid_of Safari)" 5; screencapture -x out/safari-empty.png
  ls -d /Applications/Firefox.app && { echo "== Firefox"; open -a Firefox "$F"; limit 15 bin/fill "$(pid_of firefox)" 10 role; screencapture -x out/firefox.png; } ;;
wake)
  git fetch -q --depth 1 origin step-1-see && git show FETCH_HEAD:scripts/bootstrap.sh > /tmp/b.sh && mkdir -p scripts && cp /tmp/b.sh scripts/bootstrap.sh && chmod +x scripts/bootstrap.sh
  B=$(scripts/bootstrap.sh | tail -1); cd wake; $B build wake.main -o ../bin/wake 2>&1 | grep -v 'ld: warning' | tail -5; cd ..
  echo "== wake"; limit 30 bin/wake > out/wake.txt 2>&1 & sleep 4; screencapture -x out/wake.png; sleep 6; cat out/wake.txt ;;
launch)
  # What Safari's window looks like while it starts, and what sidebar rows are made of.
  build chain; build rows; F="$PWD/web/form.html"
  for i in 1 2 3; do echo "== Safari, launch $i"; open -a Safari "$F"; limit 20 bin/chain "$(pid_of Safari)" 9000; [ $i = 1 ] && screencapture -x out/safari.png; pkill -x Safari; sleep 1; done
  echo "== System Settings"; open -b com.apple.systempreferences; sleep 5; limit 20 bin/rows "$(pgrep -x "System Settings" | head -1)" 7; screencapture -x out/settings.png
  echo "== Finder"; open web; sleep 2; limit 20 bin/rows "$(pgrep -x Finder | head -1)" 4 ;;
rows)
  # What System Settings' and Finder's sidebar rows are made of.
  build rows
  echo "== System Settings"; open -b com.apple.systempreferences; sleep 6; limit 20 bin/rows "$(pgrep -x "System Settings" | head -1)" 8; screencapture -x out/settings.png
  echo "== Finder"; open web; sleep 2; limit 20 bin/rows "$(pgrep -x Finder | head -1)" 4 ;;
keys)
  # Keys behind a password field, and what an open popup menu looks like.
  build secure_app; build hidden; build menu
  limit 60 bin/hidden bin/secure_app
  git fetch -q --depth 1 origin step-1-see && mkdir -p f && for x in fixture.m form.html electron.js; do git show FETCH_HEAD:fixture/$x > f/$x; done
  clang -fobjc-arc -O1 -framework Cocoa -framework WebKit f/fixture.m -o bin/fixture
  echo "== native"; bin/fixture native > out/n.pid & sleep 2; limit 12 bin/menu "$(cat out/n.pid)" Size Large; pkill -x fixture
  echo "== Safari"; open -a Safari "$PWD/f/form.html"; sleep 6; limit 15 bin/menu "$(pid_of Safari)" Size Large; screencapture -x out/safari.png; pkill -x Safari
  echo "== Chrome"; "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/c3 "file://$PWD/f/form.html" >/dev/null 2>&1 & P=$!; sleep 6; limit 15 bin/menu $P Size Large; screencapture -x out/chrome.png; kill -9 $P ;;
errs)
  # Which single attributes fail inside an answer that succeeds?
  build errs; git fetch -q --depth 1 origin step-1-see && mkdir -p f && for x in form.html mail.html; do git show FETCH_HEAD:fixture/$x > f/$x; done
  for p in form mail; do
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/e$p "file://$PWD/f/$p.html" >/dev/null 2>&1 & P=$!; sleep 5; limit 20 bin/errs $P "Chrome, $p"; kill -9 $P
    open -a Safari "$PWD/f/$p.html"; sleep 5; limit 20 bin/errs "$(pid_of Safari)" "Safari, $p"; pkill -x Safari; sleep 1
  done
  open -a TextEdit README.md; open web; open -b com.apple.calculator; open -b com.apple.Notes; open -b com.apple.systempreferences; open -b com.apple.iCal; open -b com.apple.ActivityMonitor; sleep 7
  for a in TextEdit Finder Calculator Notes "System Settings" Calendar "Activity Monitor"; do limit 15 bin/errs "$(pgrep -x "$a" | head -1)" "$a"; done ;;
anykey)
  # Can any key stop us while a password field hides the keyboard?
  build secure_app; build anykey; limit 60 bin/anykey bin/secure_app plain; limit 60 bin/anykey bin/secure_app realtime ;;
popup)
  # How can a popup be set in each browser?
  build popup; F="$PWD/web/select.html"
  for way in value show press type click; do
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/p$way "file://$F" >/dev/null 2>&1 & P=$!; sleep 4; echo "== Chrome"; limit 25 bin/popup $P $way; screencapture -x out/chrome-$way.png; kill -9 $P
    open -a Safari "$F"; sleep 4; echo "== Safari"; limit 25 bin/popup "$(pid_of Safari)" $way; screencapture -x out/safari-$way.png; pkill -9 -x Safari; sleep 1
  done ;;
hang)
  # What is Chromium doing when it doesn't answer for 3 s?
  build hang; git clone -q -b step-2-list https://github.com/chandeldivyam/bloodrive.git repo; R="$PWD/repo"
  (cd repo && ./scripts/test.sh > ../out/build.txt 2>&1; tail -2 ../out/build.txt); E=$(cd repo && ./scripts/electron.sh)
  for page in form mail form mail; do
    N=$((${N:-0} + 1))
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --no-first-run --no-default-browser-check --use-mock-keychain --password-store=basic --user-data-dir=/tmp/h$N "file://$R/fixture/$page.html" >/dev/null 2>&1 & P=$!
    echo "== Chrome $page $N"; bin/hang $P 14 "chrome-$N" & H=$!; limit 40 repo/.build/bloodrive see --pid $P --times 90 > out/chrome-$N.list 2> out/chrome-$N.time; cat out/chrome-$N.time; wait $H; kill -9 $P
    (cd repo && exec "$E" fixture/electron.js "$R/fixture/$page.html" > ../out/e.pid 2>/dev/null) & sleep 1.5; P=$(head -1 out/e.pid)
    echo "== Electron $page $N"; bin/hang $P 12 "electron-$N" & H=$!; limit 40 repo/.build/bloodrive see --pid $P --times 90 > out/electron-$N.list 2> out/electron-$N.time; cat out/electron-$N.time; wait $H; kill -9 $P
  done ;;
finder)
  # What are the first rows of a Finder window in list view?
  build rows; defaults write com.apple.finder FXPreferredViewStyle Nlsv; killall Finder; sleep 2; open web; sleep 3; P=$(pgrep -x Finder | head -1)
  limit 30 bin/rows $P 3 "list view"; screencapture -x out/finder.png ;;
esac
pkill -9 -P $$ 2>/dev/null
exit 0
