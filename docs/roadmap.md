# Roadmap and verification

[Issue #44](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/44) tracks 35 open delivery issues. Priorities belong to each milestone. There are 11 P0 (essential), 17 P1 (high), six P2 (medium) and one P3 (optional). The relationships below are engineering dependencies inferred from the acceptance criteria. The right side of an arrow identifies work that uses the feature. Issues #9–35, #39 and #40 were closed with [pull request #45](https://github.com/pedrovmjm/miniplayer-youtube-music/pull/45); their remaining checks below still apply. #36, #37 and #41–43 stay open. #38 was closed as not planned.

The four closed regressions cover inline albums (#1), autocomplete (#2), multi-tab playback (#3) and keyboard and VoiceOver access (#4). The baseline includes these fixes. Catalog tests cover the first two, and the isolated Edge profile exercises the third. VoiceOver needs a human walkthrough.

| Issue | Target | Priority | Scope | Related issues | Local result and remaining checks |
| --- | --- | --- | --- | --- | --- |
| [#9](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/9) | v0.3 | P0 | Show elapsed time and duration with an interactive seek bar | #14 · #3, #4 | Position, duration, seeking and accessible slider. Edge fixtures cover live media and pause. Check the real slider with VoiceOver. |
| [#10](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/10) | v0.3 | P0 | Control volume and mute from the mini player | #14 · #3 | Per-tab volume, mute restoration, scrolling and popover. Edge and native regressions passed. |
| [#11](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/11) | v0.3 | P0 | Like and unlike the current track | #14 · #3 | Track-bound likes. Tests reject a stale command. Check signed-in controls and external changes. |
| [#12](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/12) | v0.3 | P1 | Preserve search and album context when collapsing | #1, #2, #4 → #23 | Retain the model during collapse. Tests cover interrupted lookups, ordering, history and selection. Check visible scroll and focus. |
| [#13](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/13) | v0.3 | P1 | Restore the floating panel position across launches | #14 → #18, #31 | Per-display anchors and bounds checks passed. Pointer and relaunch checks remain. |
| [#14](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/14) | v0.3 | P1 | Separate playback, window management and SwiftUI views | Foundation for #9–13, #15, #28, #36 | Split startup, transport, state, views, settings and window management. Native build and regression suite pass. |
| [#15](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/15) | v0.4 | P0 | Add an expanded player alongside bubble and mini modes | #9–14 → #16–22 | Three modes, larger artwork and shared controls. Mode tests and offscreen captures passed. Check full-screen and VoiceOver. |
| [#16](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/16) | v0.4 | P1 | Expand the bubble on click and reveal quick controls on hover | #10, #13, #15 → #29 | Click, drag, hover, scroll and menu paths. Verify rapid gestures on hardware. |
| [#17](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/17) | v0.4 | P1 | Show playback progress and pause state on the bubble | #9, #15 | Progress and playback state follow the selected tab. Check VoiceOver on live handoff. |
| [#18](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/18) | v0.4 | P2 | Snap the player to screen edges and corners | #13, #15 → #31 | Placement and snap tests pass for corners and scale changes. Check physical Dock and menu bar. |
| [#19](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/19) | v0.4 | P2 | Animate mode and artwork changes | #15, #18 → #33 | Transitions respect Reduce Motion and cancel obsolete cover loads. Real rapid toggles remain. |
| [#20](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/20) | v0.5 | P0 | Browse and play the Up Next queue | #3, #15 → #21, #27, #30 | Queue rows have separate identities. Duplicate selection passed in Edge. Up to 100 rendered entries. |
| [#21](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/21) | v0.5 | P1 | Control shuffle and repeat modes | #20 | Availability and state from the active tab. Simulated Edge controls passed. |
| [#22](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/22) | v0.5 | P1 | Display synchronized lyrics in the expanded player | #9, #15 | Follow rendered lines with timing when available. Clear stale text on changes. Swift timing and Edge invalidation tests passed. |
| [#23](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/23) | v0.5 | P1 | Navigate between search, artist and album views with Back | #1, #12, #15 → #24, #25 | Back restores selection and scroll identity. Catalog fixtures passed. |
| [#24](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/24) | v0.5 | P1 | Open artist details inside the player | #23 | Artist metadata, related artists, songs, album routes and retry. Parser tested. Check the live site. |
| [#25](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/25) | v0.5 | P1 | Browse playlists and favorites from Library | #11, #23 → #26 | Signed-in playlists, favorites and pagination tested with account fixtures. |
| [#26](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/26) | v0.5 | P1 | Add tracks to playlists from a context menu | #25, #27 | Destination selection and confirmation. Mocked writes check account switch, duplicates and failures. Real saves pending. |
| [#27](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/27) | v0.5 | P2 | Share a track or start radio from the context menu | #20, #23 | Song menu, clean copy link and radio. Verify radio handoff in Edge. |
| [#28](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/28) | v0.6 | P1 | Add a menu bar item and native Settings window | #14 → #29–35 | Menu bar and native settings. Persistence and reset tested. |
| [#29](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/29) | v0.6 | P1 | Configure window behavior and automatic collapse | #15, #16, #28 | Window and idle behavior. Test typing, menus, dragging, Spaces and full screen. |
| [#30](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/30) | v0.6 | P1 | Customize global keyboard shortcuts | #4, #28 | Shortcut capture, clear, reset and conflicts. Test conflicts with other apps. |
| [#31](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/31) | v0.6 | P1 | Choose a preferred display and restore panel size | #13, #18, #28 | Display preference and saved size. Geometry tests pass. Test physical disconnection. |
| [#32](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/32) | v0.6 | P2 | Customize themes, materials and bubble appearance | #15, #28 → #33 | Theme, material, bubble visibility and accessibility fallbacks. Preview uses dark solid theme. |
| [#33](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/33) | v0.6 | P2 | Derive an optional accent color from artwork | #19, #32 | Cover-derived accent with contrast fallback. Preferences tests passed. |
| [#34](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/34) | v0.6 | P2 | Offer launch at login | #28, #37 | Login item status and duplicate instance guard. Actual login pending. |
| [#35](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/35) | v0.6 | P3 | Add a sleep timer | #3, #28 | Countdown and pause-only command. Native tests and Edge fixture cover expiry. |
| [#36](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/36) | v1.0 | P0 | Keep app and extension pairing across updates | #14 → #37–42 | One-click approval, Keychain, authenticated reports and revocation. Tests use ephemeral secrets. Verify signed upgrades. |
| [#37](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/37) | v1.0 | P0 | Ship a signed and notarized macOS disk image | #36 → #41–43 | Local app and release script ready. Developer ID, notarization and clean-machine DMG install pending. |
| [#38](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/38) | v1.0 | P0 | Distribute the bridge through Microsoft Edge Add-ons | #36 → #39–43 | Closed as not planned. The extension is loaded unpacked. |
| [#39](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/39) | v1.0 | P0 | Guide first launch through connection and playback checks | #36, #38, #40 | Setup window, approval prompt, open actions, state and transport. First-run walkthrough on clean Mac pending. |
| [#40](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/40) | v1.0 | P0 | Diagnose connection failures and offer recovery actions | #36 → #39, #41 | Loopback, heartbeat, network, Edge and track diagnostics. Test live reconnection and version mismatch. |
| [#41](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/41) | v1.0 | P0 | Verify release compatibility and end-to-end playback | #9–40 → release | Automated checks and preview captured on one OS. Remaining manual matrix below. |
| [#42](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/42) | v1.0 | P1 | Deliver automatic app updates with compatibility checks | #36–38, #41 | Opt-in launch checks and manual checks. Downloads require matching signatures, build version, identifier and bridge protocol. App replacement is manual. A matching ad hoc bundle passed. Missing, altered and wrong-version candidates were rejected. Developer ID upgrades pending. |
| [#43](https://github.com/pedrovmjm/miniplayer-youtube-music/issues/43) | v1.0 | P1 | Publish installation, troubleshooting and demo guides | #15, #20, #37–41 | Source guide, troubleshooting, privacy, screenshots and animated walkthrough. The public download URL depends on publication. |

## Integration order

1. Start with #14 for the app boundaries. Build tab-bound state and command handling once for #9–11. This also provides the pause command for #35 and the progress data for #17 and #22.
2. Integrate the window and catalog work in parallel. #13 and #18 define the anchor used by #31. #12 keeps the search snapshot used by #23–26. #15 supplies the space for #20–22.
3. Use #28 to expose #29–35. Use #36 to test first-run setup and recovery in parallel with packaging. #37 is the app's distribution channel. The extension ships with the source.
4. Gate release on #41, then validate the #42 upgrade against an actual signed version. Add the verified download URL to #43.

## Validation record

Run `./test.sh` on a Mac with Edge and Node 22 or newer. The native suites exercise the catalog, preferences, pairing, update validation and playback state. The update fixture uses an ad hoc signed app in a temporary directory and in-memory pairing. It serves release archives from memory to cover failed and truncated downloads, an incompatible bridge and a successful upgrade. The local listener was also exercised separately on an isolated port. The JavaScript tests exercise the account catalog, extension worker and player. Edge uses a loopback origin, a disposable profile and simulated media. The preview uses the production SwiftUI views and fabricated metadata.

| Environment | Result |
| --- | --- |
| macOS 27.2.1, arm64, SDK 27.3 | Native build and ad hoc signature verification passed. Swift and Node suites passed. Edge playback, navigation and handoff passed with fixtures. |
| GitHub Actions, macOS 26, arm64 and x86_64 | Build, Swift and Node suites and Edge fixtures passed at 6a9e62a. |
| GitHub Actions, macOS 15, arm64 and x86_64 | The binaries built on macOS 26 and the Edge fixtures passed at 6a9e62a. |
| macOS 14 | Untested at runtime. It is the compiler deployment target. |
| Physical Intel Mac, multiple physical displays, signed-in YouTube Music | Untested. |
| Signed Mac upgrade | Pending release credentials and published builds. |

## Manual regression checklist

- [ ] With a text editor in front, focus the panel, inspect each button and playback position with VoiceOver, navigate with Tab and arrows, and dismiss with Escape. Verify typing returns to the editor.
- [ ] Open a search, expand an album and collapse with results pending. Return, verify the highlighted row and scroll position, open an artist and album, play a song and go Back twice.
- [ ] Check queue duplicates, volume, likes and shuffle against the connected tab. Change songs in Edge, close the selected tab, then switch playback between two windows. Verify live stream, missing artwork and missing lyrics states.
- [ ] Using an approved test account and playlist, try duplicate, cancelled and successful saves. Check the track, account and destination in Edge after each operation.
- [ ] Exercise the bubble from another app in full screen. Switch Spaces, unplug a display and reconnect it at a different resolution. Test contrast, transparency, reduced motion, keyboard focus and hover/drag transitions.
- [ ] Check login, concurrent launch, resume from sleep, timed pause, listener conflict, offline recovery and extension reload. Run the clean install and upgrade steps in the [release runbook](release.md).
