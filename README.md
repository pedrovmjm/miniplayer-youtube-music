# YouTube Music Miniplayer

Control YouTube Music in Microsoft Edge from a floating macOS panel. Click the artwork for the queue and lyrics, or click the minus button to keep only a draggable bubble. Edge plays the audio.

[Features](#features) · [Quick start](#quick-start) · [Usage](#use-the-player) · [Update](#update) · [Uninstall](#uninstall) · [Troubleshooting](#troubleshooting) · [Contributing](#contributing)

![Bubble, playback controls, queue and search with demo data](docs/demo.gif)

| Mini player | Up Next | Search |
| --- | --- | --- |
| ![Position, volume and transport controls](docs/mini.png) | ![Expanded player and current queue entry](docs/queue.png) | ![Search results with selected track](docs/search.png) |

These previews use fictional metadata and the solid dark theme. The [capture fixture](Tests/Preview.swift) runs without a music account.

## Features

- **Three sizes:** a draggable bubble with a progress ring, a mini player and an expanded view.
- **Playback:** play, pause, skip, seek, volume and mute, like, shuffle and repeat.
- **Queue and lyrics:** Up Next, and lyrics that follow the song when YouTube Music provides timing.
- **Search and library:** songs, albums, artists, playlists and liked songs; add to a playlist, copy a link or start radio.
- **macOS integration:** menu bar item, global shortcuts, launch at login, sleep timer (5 to 90 minutes) and a preferred display.
- **Appearance:** dark, light or system theme, Liquid Glass when supported, accent color from the artwork, bubble size and opacity.

## Compatibility

| | |
| --- | --- |
| macOS | 14 or later. See the [tested versions](docs/roadmap.md#validation-record). |
| Mac | Apple silicon or Intel. A build runs on the architecture it was made on. |
| Browser | Microsoft Edge, with a YouTube Music tab open. |

## Quick start

There is no signed or notarized download yet, so you build the app from source. The extension is open source and loaded unpacked; it is not published on Edge Add-ons.

**You need**

- macOS 14 or later.
- Xcode or the Command Line Tools (`xcode-select --install`) with the macOS 26 SDK or later. Check with `xcrun --sdk macosx --show-sdk-version`.
- Git and Microsoft Edge.

**1. Build and launch.** Quit any earlier copy of Miniplayer first.

```sh
git clone https://github.com/pedrovmjm/miniplayer-youtube-music.git
cd miniplayer-youtube-music
./build.sh
open dist/Miniplayer.app
```

This creates `dist/Miniplayer.app` and `dist/Edge Extension`. The build targets your Mac's architecture and is ad hoc signed. `build.sh` does not overwrite an existing folder; pass another one, such as `./build.sh ./dist-new`.

**2. Load the extension.** In Edge, open `edge://extensions/`, enable **Developer mode**, choose **Load unpacked** and select `dist/Edge Extension`. Keep this folder in place.

**3. Pair.** Miniplayer opens Setup when the extension asks to connect, which can take up to 30 seconds. Click **Allow**.

**4. Play.** Open [YouTube Music](https://music.youtube.com/) in Edge and reload any tabs that were open during installation. Start a track, then check in Setup that its title appears and that Pause works.

## Use the player

- Drag to move the player: the bubble from anywhere, the mini and expanded views by the artwork, title or empty space. It snaps to nearby screen edges and remembers its position. Option–Arrows move any view from the keyboard.
- Click the bubble to open the mini player. On the bubble, scroll to change player volume and right-click for the menu. Hover controls are optional. The ring shows progress and the badge distinguishes playing and paused states.
- Click artwork to expand or return to mini. Use the position and volume sliders with the mouse or keyboard. Live streams and unsupported controls appear disabled. The expanded view offers shuffle, repeat, Up Next and lyrics when Edge exposes them. The queue uses up to 100 rendered entries. Timed lines follow playback until you scroll. Use the follow button to resume.
- Type at least two characters to search. Up and Down select a row. Return activates it or opens the search in Edge. Select an album to reveal numbered tracks. A track chosen from an album or playlist plays within it, and the Play button starts the whole list. Command–[ goes Back. Escape dismisses results and then returns focus to your previous app.
- Open the artist or album from the player. The Library button shows playlists and liked songs for the account in Edge. Use a song’s context menu or the current track’s ellipsis to copy a link, start radio or add to a playlist. Command–Shift–P opens the destination picker for a selected song.
- Settings lets you assign [shortcuts](#shortcuts) and change display, appearance, login and idle behavior. Use the menu bar to show or hide the panel, set a sleep timer, check for updates or quit.

## Shortcuts

| Keys | Action |
| --- | --- |
| Control–Option–Command–M | Focus the panel |
| Tab, Shift–Tab | Move between controls |
| Option–Arrows | Move the player |
| Up, Down, Return | Choose a search result |
| Command–[ | Go back |
| Command–Shift–P | Add the selected song to a playlist |
| Escape | Dismiss results, then return to your previous app |

Only the focus shortcut is assigned by default. In Settings, under **Shortcuts**, you can change it and assign global keys to show or hide, expand or collapse, search, like, volume, Up Next, play or pause, next track and previous track. The playback keys control the music without showing a hidden player.

## Update

Quit Miniplayer, then run these from the repository folder. The new build replaces `dist` only if it succeeds, and the extension stays at the same path.

```sh
git pull
./build.sh ./dist-new && rm -rf dist && mv dist-new dist
open dist/Miniplayer.app
```

Then reload the extension in `edge://extensions/` and refresh your YouTube Music tabs. Keep the same Edge profile. macOS may ask you to approve Keychain access again because the app is locally ad hoc signed. If you copied the app elsewhere, replace that copy too.

**Upgrading from 0.2** requires a one-time replacement of the old unpacked extension and a new approval in Setup.

To reset the pairing, choose **Revoke Pairing** under **Connection** in Settings, then **Connect again** in Setup.

## Uninstall

1. In Settings, turn off **Launch at login** (under **Behavior**) and choose **Revoke Pairing** (under **Connection**). Quit Miniplayer.
2. Remove **YouTube Music Desktop Bridge** in `edge://extensions/`. This also deletes its stored data.
3. Delete the app and the repository folder.
4. Remove the preferences and, if it is still there, the Keychain item:

```sh
defaults delete local.musicdesktop.miniplayer
security delete-generic-password -s local.musicdesktop.miniplayer.bridge -a edge
```

A "not found" message means there was nothing left to remove.

## Troubleshooting

| Symptom | Action |
| --- | --- |
| Local connection unavailable | Quit any second copy, make sure no other program uses port 43827 and select Check again in Setup. |
| No extension connection | Start Edge, check the extension is enabled in this profile, reload the music tab and select Connect again in Setup if it is shown. With no tab open the heartbeat can take 30 seconds. |
| Connected with no track | Open YouTube Music once, choose a track and check Edge’s play button. |
| No library or playlist access | Check the active account in Edge. Retry after reconnecting. After an unconfirmed save, verify the playlist in Edge first. |
| Missing queue, lyric timing or buttons | Check the corresponding view in Edge. Some data is only available while the website renders it. |
| Could not find a compatible release | Expected while no release is published. [Update from source](#update). |
| Extension version conflict | Update the app and extension from a compatible build and reload the music tabs. |

## Privacy

The extension runs in YouTube Music tabs and communicates with the app on IPv4 loopback (`127.0.0.1:43827`). After you click Allow, the app gives the extension a secret. The app keeps it in Keychain and the extension in local extension storage. Revoking access discards it. Only the extension's fixed ID can ask, although another program running under your account could imitate it, so approve only a request you expect. Control commands and state include the selected track, playback position, controls, queue, displayed lyrics and requested library metadata. The app expires inactive tab state.

Autocomplete and public artist and album lookups send queries directly to YouTube Music in a separate ephemeral session. Artwork comes from Google image hosts. Library and playlist operations run in the connected Edge tab using its signed-in session. Account credentials stay in the browser. A playlist addition, like or playback action changes the connected account or tab. Update checks contact GitHub manually or on launch when enabled. Read the [privacy policy](docs/privacy.md), and [the release guide](docs/release.md) for extension permissions and distribution.

## Project structure

| Path | Contents |
| --- | --- |
| `Sources/` | The SwiftUI and AppKit app. |
| `Sources/main.swift`, `Window.swift` | Entry point, floating panel and menu bar. |
| `Sources/Playback.swift`, `PlayerView.swift` | Player state and views. |
| `Sources/Catalog.swift`, `CatalogView.swift` | Search, albums, artists and library. |
| `Sources/Bridge.swift` | Loopback server and pairing. |
| `Sources/Setup.swift`, `Settings.swift`, `Preferences.swift` | Setup, settings, shortcuts and stored preferences. |
| `Sources/Updates.swift` | Release check and download verification. |
| `Extension/` | Manifest V3 extension: `bridge.js` (service worker), `player.js` (player control) and `catalog.js` (library and playlists). |
| `Tests/` | Swift and Node tests, plus the preview renderer. |
| `Assets/` | App icon and its generator. |
| `docs/` | [Privacy policy](docs/privacy.md), [release guide](docs/release.md), [roadmap](docs/roadmap.md) and previews. |

## Contributing

Bug reports and pull requests are welcome. Use [Issues](https://github.com/pedrovmjm/miniplayer-youtube-music/issues), include your macOS and Edge versions, and leave out account details.

1. Fork the repository and create a branch from `develop`.
2. Make your change and run the tests. They need the build prerequisites, Node 22+ and Microsoft Edge; the browser suite uses a temporary profile, synthetic media and a loopback server.

   ```sh
   ./test.sh
   ```

3. Open a pull request against `develop`. [CI](.github/workflows/test.yml) tests on Apple silicon and Intel.

Keep the version in `Sources/Info.plist` and `Extension/manifest.json` equal, and do not change the manifest `key`: it fixes the extension ID the app accepts. To refresh the screenshots, see [Regenerate the previews](docs/release.md#regenerate-the-previews). Test coverage and known gaps are in [roadmap and validation](docs/roadmap.md).

This is an unofficial project, not affiliated with Google or YouTube. Site markup and account features can change independently of the app.

## License

[MIT](LICENSE)
