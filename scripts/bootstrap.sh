#!/usr/bin/env bash
# Installs the pinned Blood compiler into .toolchain/. Change the version and checksum together.
set -euo pipefail
cd "$(dirname "$0")/.."
version=0.0.30
sha256=302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed
dir=.toolchain/$version
if [ ! -x "$dir/blood" ]; then
    tmp=$(mktemp -d)
    trap 'chmod -R u+w "$tmp"; rm -rf "$tmp"' EXIT
    curl -fsSL --proto '=https' -o "$tmp/blood.tar.gz" \
        "https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-macos-arm64.tar.gz"
    echo "$sha256  $tmp/blood.tar.gz" | shasum -a 256 -c - >&2
    mkdir -p "$tmp/blood" .toolchain
    tar -xzf "$tmp/blood.tar.gz" -C "$tmp/blood"
    mv "$tmp/blood" "$dir"
fi
echo "$PWD/$dir/blood"
