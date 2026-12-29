#!/bin/sh
# Stage and validate a store submission, or sign and notarize a release.
set -eu
cd "$(dirname "$0")"
destination=${1:-dist-release}
if [ -e "$destination" ]; then
    echo "Choose a new output directory." >&2
    exit 1
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/output"
./build.sh "$stage/build"
app="$stage/build/Miniplayer.app"
bridge="$stage/build/Edge Extension"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
node - "$bridge" "$version" <<'JS'
const fs = require("node:fs");
const path = require("node:path");
const root = process.argv[2];
const manifest = JSON.parse(fs.readFileSync(path.join(root, "manifest.json")));
if (manifest.version !== process.argv[3]) throw Error("App and extension versions differ");
for (const file of [manifest.background.service_worker,
                    ...manifest.content_scripts.flatMap(rule => rule.js),
                    ...Object.values(manifest.icons)]) {
  fs.accessSync(path.join(root, file));
}
JS
for file in "$bridge"/*.js; do node --check "$file"; done
# The store assigns its own ID, so its package leaves out the development key.
ditto "$bridge" "$stage/store"
node -e 'const fs = require("node:fs"), file = process.argv[1];
const manifest = JSON.parse(fs.readFileSync(file));
delete manifest.key;
fs.writeFileSync(file, JSON.stringify(manifest, null, 2))' "$stage/store/manifest.json"
ditto -c -k --norsrc "$stage/store" "$stage/output/Edge-Extension.zip"
unzip -tq "$stage/output/Edge-Extension.zip"
if [ "${STORE_ONLY:-0}" = 1 ]; then
    mv "$stage/output" "$destination"
    exit 0
fi
: "${DEVELOPER_ID:?Set DEVELOPER_ID to a Developer ID Application identity}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to a notarytool Keychain profile}"
arch=$(uname -m)
codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$app"
codesign --verify --strict --deep "$app"
ditto -c -k --keepParent "$app" "$stage/notary.zip"
xcrun notarytool submit "$stage/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
ditto -c -k --keepParent "$app" "$stage/output/Miniplayer-$arch.zip"
mkdir "$stage/image"
ditto "$app" "$stage/image/Miniplayer.app"
ln -s /Applications "$stage/image/Applications"
dmg="$stage/output/Miniplayer-$arch.dmg"
hdiutil create -volname Miniplayer -srcfolder "$stage/image" -format UDZO "$dmg"
codesign --timestamp --sign "$DEVELOPER_ID" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
mv "$stage/output" "$destination"
