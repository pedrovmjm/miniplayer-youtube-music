#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
destination=${1:-"$root/dist"}

if [ -e "$destination" ]; then
    printf 'The destination already exists: %s\nChoose another path, for example ./build.sh ./dist-novo\n' "$destination" >&2
    exit 1
fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM

app="$stage/dist/Miniplayer.app"
extension="$stage/dist/Edge Extension"
mkdir -p "$app/Contents/MacOS" "$extension"
cp "$root"/Extension/* "$extension/"
cp "$root/Sources/Info.plist" "$app/Contents/Info.plist"

token=$(openssl rand -hex 32)
sed "s/__BRIDGE_TOKEN__/$token/g" "$root/Sources/main.swift" > "$stage/main.swift"
sed "s/__BRIDGE_TOKEN__/$token/g" "$root/Extension/bridge.js" > "$extension/bridge.js"

sdk_version=$(xcrun --sdk macosx --show-sdk-version)
if [ "${sdk_version%%.*}" -lt 26 ]; then
    printf 'Building requires the macOS 26 SDK or later.\n' >&2
    exit 1
fi

xcrun swiftc -module-cache-path "$stage/cache" -target "$(uname -m)-apple-macosx14.0" "$stage/main.swift" "$root/Sources/Catalog.swift" \
    -o "$app/Contents/MacOS/Miniplayer"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

mv "$stage/dist" "$destination"
printf 'App and extension built in %s\n' "$destination"
