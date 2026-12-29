# Edge Add-ons submission

Text and answers for Partner Center. Upload `Edge-Extension.zip` from `STORE_ONLY=1 ./release.sh dist-store` and the 300×300 logo in `Assets/store-logo.png`. The [screenshots](.) use fictional data.

## Listing

- **Name:** YouTube Music Desktop Bridge (from the manifest)
- **Category:** Entertainment
- **Privacy policy:** `https://github.com/pedrovmjm/miniplayer-youtube-music/blob/develop/docs/privacy.md`
- **Support:** `https://github.com/pedrovmjm/miniplayer-youtube-music/issues`

**Description:**

> Connects YouTube Music in Microsoft Edge to Miniplayer, a floating player for macOS. See the current song, control playback and volume, browse the queue and search from a small window while you work. Audio keeps playing in Edge.
>
> Requires the free Miniplayer app for macOS 14 or later. The extension does nothing on its own. It talks only to the app on your Mac, after you click Allow.
>
> Unofficial project, not affiliated with Google or YouTube.

## Review answers

- **Single purpose:** Let the Miniplayer macOS app show and control YouTube Music playing in Edge.
- **`storage`:** Keeps the pairing secret and which tab is in control.
- **`alarms`:** Tells the app the extension is running while no music tab is open.
- **`music.youtube.com`:** Reads playback state and lyrics, controls the player and makes the library and playlist requests the user asks for.
- **`127.0.0.1:43827`:** Exchanges state and commands with the app on the same Mac.
- **Remote code:** None.
- **Data use:** Website content (track, queue, lyrics and library names) is sent only to the local app. Nothing reaches the developer.
- **Notes for certification:** Testing needs the Miniplayer app and a YouTube Music tab. Include the download link of the published disk image here.
