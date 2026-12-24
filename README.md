# YouTube Music Miniplayer

A floating macOS miniplayer for YouTube Music in Microsoft Edge. See the current track and artwork, pause or resume, and skip tracks from any app. Collapse the panel into a draggable bubble when you need the space. Search suggests songs, artists and albums in the panel. Edge opens selected tracks.

## Preview

| Expanded miniplayer | Compact mode |
| --- | --- |
| ![Expanded miniplayer with track information and playback controls](docs/miniplayer.png) | ![Draggable compact bubble](docs/compact-mode.png) |

The previews use a demo track and the dark material fallback.

## Build and run

You need Microsoft Edge and Apple's command-line tools or Xcode with the macOS 26 SDK or later. The script builds for your Mac's architecture. Liquid Glass is available on macOS 26 and later. The app includes a fallback appearance for macOS 14 and 15, which have not been tested.

1. Clone this repository and run `./build.sh` from its root.
2. In Edge, open `edge://extensions`, turn on **Developer mode**, and select **Load unpacked**. Choose `dist/Edge Extension`.
3. Open `dist/Miniplayer.app` in Finder. Open or reload YouTube Music in Edge and select a track there.

Keep the extension directory in place. Each build pairs the app and extension using a fresh local key. When rebuilding, remove the old bridge in Edge, load the new extension and reload **every** open YouTube Music tab. Older tabs can keep running the previous script until reloaded. Run `./build.sh ./dist-new` to keep a previous build. Quit any existing copy before launching the new one, since both listen on the same local port.

## Keyboard and VoiceOver

Press Control–Option–Command–M from another app to focus the search field or the compact Expand button. Tab and Shift–Tab move between controls. Space activates a focused button and Return submits the search. Collapse and Expand move focus to each other. In compact mode, use Option–Arrow to move the bubble in 24-point steps or use the VoiceOver actions on Expand. Escape returns control to the foreground app.

To verify, leave a text editor in front, focus the panel, check the track, artist, state and button names with VoiceOver, then collapse, move and expand it. Press Escape and confirm typing reaches the editor. Repeat with Reduce Motion and Increase Contrast enabled.

## Search and albums

Typing two or more characters sends a query to YouTube Music after a 350 ms pause. Suggestions use an ephemeral session, independent of Edge's account. The catalog can differ from signed-in results. If suggestions fail, press Return to open the search in Edge.

Use Up and Down to select a suggestion and Return to activate it, or click a row. With no selection, Return searches for the typed text. Escape dismisses the list and focuses the field. Select an album to expand it inline, then choose a numbered track to open it in Edge. Select the album again to collapse it. The checkmark follows the video ID reported by the selected tab.

## Navigation

Home, Library and Search focus the connected tab selected by the app. A connected tab without a track is also reusable. The app asks Edge to open a URL only when there is no recent bridge connection. The extension tries in-page navigation first and falls back to loading the URL in that same tab if the site ignores the request. A full page load may interrupt playback.

## How it works

The Edge extension reads the player bar on `music.youtube.com` and exchanges track information and controls with the app over `127.0.0.1:43827`. The app loads available artwork from YouTube's image hosts. Edge handles playback.

Starting a track in another connected tab pauses earlier playback across Edge windows in the same profile. The bridge uses site access to find YouTube Music tabs and session storage to remember which playback started last. Run `node Tests/playback.mjs` on macOS with Node 22+ and Edge to exercise the handoff using simulated media in an isolated profile.

To check desktop selection and control routing without starting the app, run:

```sh
testdir=$(mktemp -d)
swiftc -D PLAYBACK_TESTS Sources/main.swift Sources/Catalog.swift Tests/Selection.swift -o "$testdir/selection"
"$testdir/selection"
```

Run the offline catalog and keyboard selection tests with:

```sh
testdir=$(mktemp -d)
swiftc Sources/Catalog.swift Tests/CatalogTests.swift -o "$testdir/catalog"
"$testdir/catalog"
```

This is an experimental, unofficial project. Changes to the YouTube Music website can break the extension. See GitHub Issues for known problems and planned features.

## License

[MIT](LICENSE)
