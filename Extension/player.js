let busy = false;
async function syncPlayer() {
  if (busy) return;
  busy = true;
  try {
    const bar = document.querySelector("ytmusic-player-bar");
    const media = document.querySelector("video.html5-main-video, audio");
    const title = bar?.querySelector(".title")?.textContent.trim();
    const artist = bar?.querySelector(".byline a, .byline")?.textContent.trim();
    const thumbnail = bar?.querySelector(".thumbnail img, yt-img-shadow img, img.image");
    const artwork = navigator.mediaSession?.metadata?.artwork;
    const cover = artwork?.at(-1)?.src || thumbnail?.currentSrc || thumbnail?.src || "";
    const previous = bar?.querySelector(".previous-button");
    const next = bar?.querySelector(".next-button");
    const command = await chrome.runtime.sendMessage({
      type: "player",
      title: title || "",
      artist: artist || "",
      artwork: cover,
      playing: Boolean(media && !media.paused && !media.ended),
      canToggle: Boolean(media && title),
      canNext: Boolean(next && !next.disabled && title),
      canPrevious: Boolean(previous && !previous.disabled && title)
    });
    if (command === "toggle" && media && title) {
      if (media.paused) await media.play();
      else media.pause();
    }
    if (command === "previous" && previous && !previous.disabled) previous.click();
    if (command === "next" && next && !next.disabled) next.click();
  } catch {
    // The desktop app may be closed or the extension may be reloading.
  } finally {
    busy = false;
  }
}
setInterval(syncPlayer, 900);
document.addEventListener("play", syncPlayer, true);
document.addEventListener("pause", syncPlayer, true);
syncPlayer();
