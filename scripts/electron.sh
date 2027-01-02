#!/usr/bin/env bash
# Gets the pinned Electron for the live tests. Prints the path of its program.
set -euo pipefail
cd "$(dirname "$0")/.."
version=45.8.3
sha256=84f1ec67f762bcdefc201c230cbbf289259e9e095ff7327094f6a3c9776a9cb2
dir=.toolchain/electron-$version
if [ ! -d "$dir" ]; then
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --proto '=https' -o "$tmp/electron.zip" \
        "https://github.com/electron/electron/releases/download/v$version/electron-v$version-darwin-arm64.zip"
    echo "$sha256  $tmp/electron.zip" | shasum -a 256 -c - >&2
    mkdir -p .toolchain
    # ditto keeps the links inside the app's frameworks.
    ditto -xk "$tmp/electron.zip" "$tmp/electron"
    mv "$tmp/electron" "$dir"
fi
echo "$PWD/$dir/Electron.app/Contents/MacOS/Electron"
