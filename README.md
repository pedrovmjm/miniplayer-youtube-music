# YouTube Music Miniplayer

Control YouTube Music in Microsoft Edge from a floating macOS panel. Click the artwork for the queue and lyrics, or click the minus button to keep only a draggable bubble. Edge plays the audio.

![Bubble, playback controls, queue and search with demo data](docs/demo.gif)

| Mini player | Up Next | Search |
| --- | --- | --- |
| ![Position, volume and transport controls](docs/mini.png) | ![Expanded player and current queue entry](docs/queue.png) | ![Search results with selected track](docs/search.png) |

These previews use fictional metadata and the solid dark theme. The [capture fixture](Tests/Preview.swift) runs without a music account.

## Compatibility

| | |
| --- | --- |
| macOS | 14 or later. See the [tested versions](docs/roadmap.md#validation-record). |
| Mac | Apple silicon or Intel. A build runs on the architecture it was made on. |
| Browser | Microsoft Edge, with a YouTube Music tab open. |

## Install and pair

The current preview uses a local build. [GitHub Releases](../../releases) is the planned download location. The signed disk image and Edge store listing are pending.

1. Build from source using the steps below, then quit any earlier copy of Miniplayer. Launch `dist/Miniplayer.app`.
2. In Microsoft Edge, visit `edge://extensions/`, enable **Developer mode**, choose **Load unpacked** and select `dist/Edge Extension`. Keep this folder in place.
3. Miniplayer opens Setup when the extension asks to connect, which can take up to 30 seconds. Click **Allow**.
4. Open YouTube Music in Edge. Reload any tabs that were open during installation. Start a track and use Setup to check its title and pause it.

**Upgrading from 0.2** requires a one-time replacement of the old unpacked extension and a new approval in Setup. For later builds, keep the same Edge profile and extension directory. Update the files in place, reload the extension and refresh existing music tabs. Use Settings to revoke access, then **Connect again** in Setup to restore it. Keychain access can require approval when replacing a locally ad hoc signed app.

## Use the player

- Click the bubble to open the mini player. Drag to move, scroll to change player volume and right-click for the menu. Hover controls are optional. The ring shows progress and the badge distinguishes playing and paused states.
- Click artwork to expand or return to mini. Use the position and volume sliders with the mouse or keyboard. Live streams and unsupported controls appear disabled. The expanded view offers shuffle, repeat, Up Next and lyrics when Edge exposes them. The queue uses up to 100 rendered entries. Timed lines follow playback until you scroll. Use the follow button to resume.
- Type at least two characters to search. Up and Down select a row. Return activates it or opens the search in Edge. Select an album to reveal numbered tracks. Command–[ goes Back. Escape dismisses results and then returns focus to your previous app.
- Open the artist or album from the player. The Library button shows playlists and liked songs for the account in Edge. Use a song’s context menu or the current track’s ellipsis to copy a link, start radio or add to a playlist. Command–Shift–P opens the destination picker for a selected song.
- Settings lets you assign [shortcuts](#shortcuts) and change display, appearance, login and idle behavior. Use the menu bar to show or hide the panel, set a sleep timer, check for updates or quit.

## Shortcuts

| Keys | Action |
| --- | --- |
| Control–Option–Command–M | Focus the panel |
| Tab, Shift–Tab | Move between controls |
| Option–Arrows | Move the bubble |
| Up, Down, Return | Choose a search result |
| Command–[ | Go back |
| Command–Shift–P | Add the selected song to a playlist |
| Escape | Dismiss results, then return to your previous app |

Global shortcuts can be changed in Settings.

## Troubleshooting

| Symptom | Action |
| --- | --- |
| Local connection unavailable | Quit any second copy and select Check again in Setup. |
| No extension connection | Start Edge, check the extension is enabled in this profile, reload the music tab and select Connect again in Setup if it is shown. With no tab open the heartbeat can take 30 seconds. |
| Connected with no track | Open YouTube Music once, choose a track and check Edge’s play button. |
| No library or playlist access | Check the active account in Edge. Retry after reconnecting. After an unconfirmed save, verify the playlist in Edge first. |
| Missing queue, lyric timing or buttons | Check the corresponding view in Edge. Some data is only available while the website renders it. |
| Extension version conflict | Update the app and extension from a compatible build and reload the music tabs. |

## Privacy

The extension runs in YouTube Music tabs and communicates with the app on IPv4 loopback. After you click Allow, the app gives the extension a secret. The app keeps it in Keychain and the extension in local extension storage. Revoking access discards it. Only the extension's fixed ID can ask, although another program running under your account could imitate it, so approve only a request you expect. Control commands and state include the selected track, playback position, controls, queue, displayed lyrics and requested library metadata. The app expires inactive tab state.

Autocomplete and public artist and album lookups send queries directly to YouTube Music in a separate ephemeral session. Artwork comes from Google image hosts. Library and playlist operations run in the connected Edge tab using its signed-in session. Account credentials stay in the browser. A playlist addition, like or playback action changes the connected account or tab. Update checks contact GitHub manually or on launch when enabled. Read the [privacy policy](docs/privacy.md), and [the release guide](docs/release.md) for extension permissions and distribution.

## Build from source

Use a Mac with Apple command-line tools or Xcode and the macOS 26 SDK or later. The deployment target is macOS 14. Builds target the local architecture. Run `./build.sh` from the repository root. Use `./build.sh ./dist-new` to keep an existing build.

## Verify

Run `./test.sh` with the build prerequisites, Node 22+ and Microsoft Edge. The browser suite uses a temporary profile, synthetic media and a loopback server. See [roadmap and validation](docs/roadmap.md) for the dependency map, test coverage and release gaps.

This is an unofficial project. Site markup and account features can change independently of the app.

[MIT License](LICENSE)
