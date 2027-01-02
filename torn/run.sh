#!/bin/bash
# Lets old messages scroll in lists that use their rows again, with the real code and with one
# that believes a single look.
set -uo pipefail
cd "$(dirname "$0")/.."
here=$PWD
B=$(./scripts/bootstrap.sh) || exit 1
export BLOOD_TOOLCHAIN=local
mkdir -p .build result
xcrun clang -fobjc-arc -O1 -Wall -Wextra -Werror -framework Cocoa -framework WebKit fixture/fixture.m -o .build/fixture || exit 1
./scripts/electron.sh > /dev/null || exit 1
sed -i '' 's/^priv const SEEN_MS: u64 = 5000$/priv const SEEN_MS: u64 = 600/' src/act.blood
grep -q '^priv const SEEN_MS: u64 = 600$' src/act.blood || exit 1
"$B" build bloodrive.main -o .build/bloodrive || exit 1
cp .build/bloodrive .build/real
python3 -I - <<'P' || exit 1
s = open("src/act.blood").read()
a = "if once && found { seen = enough(p, c, state, got.sure, before, l, e) }"
assert s.count(a) == 1
open("src/act.blood", "w").write(s.replace(a, "if once { seen = enough(p, c, state, came, before, l, e) }"))
P
"$B" build bloodrive.main -o .build/bloodrive || exit 1
cp .build/bloodrive .build/hasty
for which in hasty real; do
    cp .build/$which .build/bloodrive
    for app in electron webkit; do
        seconds=85
        echo "== $which $app" | tee -a result/torn.txt
        ./torn/stress.sh "$here" $seconds reuse $app 2 recycle $app 1 2>/dev/null | tee -a result/torn.txt
    done
done
