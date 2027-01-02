#!/usr/bin/env bash
# Everything that runs without a desktop session: compile, unit tests, lint, build.
set -euo pipefail
cd "$(dirname "$0")/.."
blood=$(./scripts/bootstrap.sh)
export BLOOD_TOOLCHAIN=local
"$blood" check
"$blood" test
"$blood" lint
mkdir -p .build
for part in ax hands; do
    xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Cocoa -framework ApplicationServices -framework Carbon "mac/${part}_test.m" -o ".build/${part}_test"
    ".build/${part}_test"
done
"$blood" build bloodrive.main -o .build/bloodrive
