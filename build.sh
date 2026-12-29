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
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$extension"
cp "$root/Assets/AppIcon.icns" "$app/Contents/Resources/"
cp "$root"/Extension/* "$extension/"
cp "$root/Sources/Info.plist" "$app/Contents/Info.plist"

sdk_version=$(xcrun --sdk macosx --show-sdk-version)
if [ "${sdk_version%%.*}" -lt 26 ]; then
    printf 'Building requires the macOS 26 SDK or later.\n' >&2
    exit 1
fi

xcrun swiftc -whole-module-optimization -module-cache-path "$stage/cache" -target "$(uname -m)-apple-macosx14.0" "$root"/Sources/*.swift \
    -o "$app/Contents/MacOS/Miniplayer"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

mv "$stage/dist" "$destination"
printf 'App and extension built in %s\n' "$destination"
