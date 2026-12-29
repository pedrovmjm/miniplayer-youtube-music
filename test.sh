#!/bin/sh
set -eu
cd "$(dirname "$0")"
# NATIVE_OUT keeps the native test binaries so they can run on an older macOS.
if [ -n "${NATIVE_OUT:-}" ]; then
    mkdir -p "$NATIVE_OUT"
    stage=$(cd "$NATIVE_OUT" && pwd)
else
    stage=$(mktemp -d)
    trap 'rm -rf "$stage"' EXIT
fi
target="$(uname -m)-apple-macosx14.0"
swiftc -whole-module-optimization -module-cache-path "$stage/cache" -target "$target" Sources/Catalog.swift Tests/CatalogTests.swift -o "$stage/catalog"
"$stage/catalog"
swiftc -whole-module-optimization -module-cache-path "$stage/cache" -target "$target" Sources/Preferences.swift Tests/PreferencesTests.swift -o "$stage/preferences"
"$stage/preferences"
# Exercise the same bundle metadata and signing path as a real update, in a temporary app.
bundle="$stage/Miniplayer.app"
mkdir -p "$bundle/Contents/MacOS"
cp Sources/Info.plist "$bundle/Contents/Info.plist"
swiftc -whole-module-optimization -module-cache-path "$stage/cache" -target "$target" -D PLAYBACK_TESTS Sources/*.swift Tests/Selection.swift -o "$bundle/Contents/MacOS/Miniplayer"
# An identifier requirement lets the suite stage upgrades that count as the same signer.
codesign --force --sign - -r='designated => identifier "local.musicdesktop.miniplayer"' "$bundle"
codesign --verify --strict "$bundle"
"$bundle/Contents/MacOS/Miniplayer"
for script in Extension/*.js; do node --check "$script"; done
node Tests/catalog.mjs
node Tests/bridge.mjs
node Tests/playback.mjs
