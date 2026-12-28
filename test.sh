#!/bin/sh
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
swiftc -whole-module-optimization -module-cache-path "$stage/cache" Sources/Catalog.swift Tests/CatalogTests.swift -o "$stage/catalog"
"$stage/catalog"
swiftc -whole-module-optimization -module-cache-path "$stage/cache" Sources/Preferences.swift Tests/PreferencesTests.swift -o "$stage/preferences"
"$stage/preferences"
# Exercise the same bundle metadata and signing path as a real update, in a temporary app.
bundle="$stage/Miniplayer.app"
mkdir -p "$bundle/Contents/MacOS"
cp Sources/Info.plist "$bundle/Contents/Info.plist"
swiftc -whole-module-optimization -module-cache-path "$stage/cache" -target "$(uname -m)-apple-macosx14.0" -D PLAYBACK_TESTS Sources/*.swift Tests/Selection.swift -o "$bundle/Contents/MacOS/Miniplayer"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
"$bundle/Contents/MacOS/Miniplayer"
for script in Extension/*.js; do node --check "$script"; done
node Tests/catalog.mjs
node Tests/bridge.mjs
node Tests/playback.mjs
