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
"$blood" build bloodrive.main -o .build/bloodrive
