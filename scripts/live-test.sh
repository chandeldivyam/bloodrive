#!/usr/bin/env bash
# Reads the fixture app through the real accessibility API. Needs Accessibility access
# for the app you run this from, so it runs on a Mac with a desktop session, not in CI.
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/Fixture.app/Contents
mkdir -p "$app/MacOS"
cp fixture/Info.plist "$app/Info.plist"
xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Cocoa fixture/fixture.m -o "$app/MacOS/fixture"
BLOOD_TOOLCHAIN=local "$(./scripts/bootstrap.sh)" build bloodrive.main -o .build/bloodrive
rm -f .build/fixture.pid
"$app/MacOS/fixture" > .build/fixture.pid & fixture=$!
trap 'kill "$fixture" 2>/dev/null || true' EXIT
for _ in $(seq 50); do [ -s .build/fixture.pid ] && break; sleep 0.1; done
[ -s .build/fixture.pid ] || { echo "fixture did not start" >&2; exit 1; }

.build/bloodrive observe --pid "$fixture" > .build/out.txt 2> .build/err.txt || { cat .build/err.txt >&2; exit 1; }
cat .build/out.txt .build/err.txt
fail() { echo "FAIL: $1" >&2; exit 1; }
grep -q 'Button "Save"' .build/out.txt || fail "the Save button is missing"
grep -q '"Name" = "Ada"' .build/out.txt || fail "the name field is missing"
grep -q 'hunter2' .build/out.txt .build/err.txt && fail "the secret leaked"
grep -q 'other-window-text' .build/out.txt && fail "text from another window leaked"
grep -q 'Evil.u{a}#99' .build/out.txt || fail "the hostile label is missing"
grep -q '^#99' .build/out.txt && fail "a label forged an element"
LC_ALL=C grep -q $'[\x01-\x09\x0b-\x1f\x7f]' .build/out.txt && fail "a control character reached the output"
grep -q '^1 hidden' .build/out.txt || fail "the secure field was not reported as hidden"
echo "live test passed"
