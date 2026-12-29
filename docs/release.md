# Release runbook

Build and test on the Mac architecture being distributed. Minimum deployment target is macOS 14. Compile with the macOS 26 SDK or later. The arm64 build and x86_64 build use separate filenames. Run the tests on each architecture before declaring support.

## Edge Add-ons

Run `STORE_ONLY=1 ./release.sh dist-store` with Node 22+ to validate versions, referenced paths, JavaScript and ZIP integrity. The archive contains the manifest at the root. For local development, load the unpacked folder created by `./build.sh`. For a store submission, use `Edge-Extension.zip` in Partner Center with the [listing text and review answers](store-listing.md). The script removes the development `key` from the store package. Once the store assigns an ID, add its `chrome-extension://` origin to `Pairing.extensionOrigins` and ship that app build, or the store extension cannot connect. Record the public listing URL only once assigned.

The bridge needs the following permissions.

| Permission | Purpose |
| --- | --- |
| YouTube Music site | Read displayed playback state and lyrics, control the active player, identify overlapping tabs, and request signed-in library metadata and playlist operations on the same origin. |
| Loopback HTTP | Connect to the desktop player and exchange authenticated state and commands on the local Mac. |
| Storage | Save a per-install connection secret and session-level tab ownership. |
| Alarms | Report that the extension is running while all music tabs are closed. |

For the privacy disclosure, include the README privacy section. State that searches and library operations reach YouTube Music and updates reach GitHub. Do not include personal playlists, account screenshots in the listing. The store review, final link and upgrade from a published package are pending.

## Continuous integration

[The test workflow](../.github/workflows/test.yml) builds and tests on macOS 26 for arm64 and x86_64, then runs those binaries and the browser suite on macOS 15. It does not cover macOS 14, real accounts, VoiceOver, displays or signed upgrades.

## macOS

Set DEVELOPER_ID to the Developer ID Application signing identity and NOTARY_PROFILE to an existing notarytool Keychain profile. Run `./release.sh dist-release`. The full path signs with hardened runtime, submits the app for notarization, validates stapling and Gatekeeper, then builds, signs, notarizes and verifies the DMG. Use an unused output path. Run the release flow separately per architecture.

The update checker looks for a stable GitHub release tagged vMAJOR.MINOR.PATCH and a Miniplayer-arm64.zip or Miniplayer-x86_64.zip asset. The app verifies the running app’s designated code requirement, bundle identifier, expected version and bridge protocol before revealing a candidate in Finder. Quit the installed version and replace it with the verified app. Automatic checks are opt-in. A protocol change requires a compatible bridge release and migration test.

## Release acceptance

On a clean Mac, copy the app from a stapled DMG to Applications and start it without developer tools. Approve the store extension, restart both clients and upgrade each independently. Check that settings and pairing survive. Revoke access, confirm reports stop and connect again. Confirm rejection of an invalid download, mismatched version, wrong signer and incompatible protocol. Record results for each OS and CPU in the roadmap before publishing.


## Regenerate the previews

From the repository root, use Bash and the same SDK as the app. This renders the SwiftUI views offscreen with a temporary preferences suite. It overwrites the four preview PNGs and the GIF in docs.

```bash
preview=$(mktemp -d)
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/main.swift ]]; then sources+=("$source"); fi
done
swiftc -whole-module-optimization -target "$(uname -m)-apple-macosx14.0" "${sources[@]}" Tests/Preview.swift -o "$preview/preview"
"$preview/preview"
```
