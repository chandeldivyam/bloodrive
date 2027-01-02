#!/usr/bin/env bash
# Has a person interrupt bloodrive on a real desktop, 30 times in each situation, and measures
# how long it takes until nothing more goes out. fixture/stop.m has the situations.
#
# Then the same with versions of mac/hands.m that have a mistake in them. Each of those has to
# be noticed, or the test would prove nothing.
#
# This sends real keys and clicks, so it only runs on a virtual Mac. The times end up in
# .build/stop/.
set -uo pipefail
cd "$(dirname "$0")/.."
if [ "$(sysctl -n kern.hv_vmm_present)" != 1 ]; then
    echo "This sends real keys and clicks, so it only runs on a virtual Mac." >&2
    exit 1
fi
out=.build/stop
rm -rf "$out" && mkdir -p "$out"
failed=0

# build HANDS PROGRAM
build() {
    xcrun clang -fobjc-arc -O1 -Wall -Wextra -Werror -framework Cocoa -framework ApplicationServices -framework Carbon \
        -DHANDS="\"$PWD/$1\"" fixture/stop.m -o "$2" || exit 1
}

build mac/hands.m $out/stop
$out/stop test | tee $out/times.txt
[ "${PIPESTATUS[0]}" = 0 ] || failed=1

# broken NAME SITUATION WHAT OLD NEW: puts NEW in the place of OLD in hands.m, and expects that
# the test complains about WHAT.
broken() {
    /usr/bin/python3 - "$4" "$5" > "$out/$1.m" << 'PY' || exit 1
import sys
with open("mac/hands.m") as f:
    text = f.read()
old, new = sys.argv[1:]
if text.count(old) != 1:
    sys.exit(f"hands.m has this {text.count(old)} times: {old}")
print(text.replace(old, new), end="")
PY
    build "$out/$1.m" "$out/$1"
    "$out/$1" test "$2" > "$out/$1.txt" 2>&1
    local noticed
    noticed=$(grep -c "^FAILED.*$3" "$out/$1.txt")
    echo "a mistake, $1: noticed in $noticed of 30 tries"
    [ "$noticed" -gt 0 ] || { echo "FAILED  nobody noticed that"; cat "$out/$1.txt"; failed=1; }
}

# The gate lets one call through after a key has closed it.
broken one-too-many 0 "was let through .* after the gate had closed" \
    '    *when = now_ns();' \
    '    *when = now_ns();
    static uint32_t last;
    if (why == STOP_KEY && last != run) { last = run; why = OPEN; }'

# Once the listener is back, so is the old run.
broken back-to-life 6 "could go on with the listener back" \
    '    if (hears) g_gate.sign = now_ns();' \
    '    if (hears) g_gate.sign = now_ns();
    if (hears && g_gate.why == STOP_SILENCE) g_gate.why = OPEN;'

# A key that was down and up again before the listener got a turn isn't counted.
broken uncounted 4 "the gate never closed" \
    ' || keys != g_gate.keys' \
    ''

# The listener takes its time between two looks.
broken slow-looks 3 "closed only after" \
    'enum { ROUND_MS = 1,' \
    'enum { ROUND_MS = 25,'

# The watchdog does nothing.
broken no-watchdog 6 "no calls.*closed only after" \
    'static void watch_once(void) {
    os_unfair_lock_lock(&g_gate_lock);
    close_if_silent();' \
    'static void watch_once(void) {
    os_unfair_lock_lock(&g_gate_lock);'

# A call that was refused goes out all the same, a little later.
broken too-late 0 "things happened in the app" \
    '            if (why) return;' \
    '            if (why == STOP_KEY) { usleep(30000); what(e); }
            if (why) return;'

# On GitHub, show the times on the run's page.
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '```'; cat $out/times.txt; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
fi
[ "$failed" = 0 ] && echo "stop test passed"
exit "$failed"
