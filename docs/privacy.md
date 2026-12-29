# Privacy policy

This policy covers the Miniplayer macOS app and its Desktop Bridge extension for Microsoft Edge. It is an unofficial project, not affiliated with Google or YouTube.

The developer does not receive, collect, sell or share any user data. There are no analytics, advertising or developer-run servers.

## What the extension handles

The extension runs only on `music.youtube.com`. It reads the current track, playback position, controls, queue, displayed lyrics and, when you ask for them, your library and playlist names. It sends these to the Miniplayer app on your own Mac over the loopback address `127.0.0.1`, and carries out the commands you give in the app, including likes and playlist additions on your signed-in account. Your account password and cookies stay in the browser.

## What is stored

- A secret created when you click **Allow**, kept in the macOS Keychain and in the extension's local storage.
- Which tabs are connected and which one is in control, kept in the extension's session storage.
- Your app settings, kept on your Mac.

Revoke access in the app's Settings to discard the secret. Removing the extension deletes its storage.

## Network requests

- Searches and artist and album lookups go from the app directly to YouTube Music, in a session that keeps no cookies.
- Artwork is loaded from Google image hosts.
- Library and playlist operations run in your YouTube Music tab.
- Update checks contact GitHub when you run one, or at launch if you turn them on.

Those services apply their own privacy policies.

## Contact

Open an issue at <https://github.com/pedrovmjm/miniplayer-youtube-music/issues>. Do not include account details.
