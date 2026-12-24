let busy = false;
let pendingSync = false;
let playingMedia;
let startedAt;

function currentMedia() {
  return document.querySelector("video.html5-main-video, audio");
}

function observePlayback(event) {
  const media = currentMedia();
  if (event.target !== media) return;
  if (event.type === "play") {
    playingMedia = media;
    startedAt = performance.timeOrigin + performance.now();
  } else if (playingMedia === media) {
    playingMedia = undefined;
    startedAt = undefined;
  }
  void syncPlayer();
}

chrome.runtime.onMessage.addListener(message => {
  if (message.type !== "pauseForNewPlayback") return;
  const media = currentMedia();
  if (media && playingMedia === media && startedAt <= message.startedAt) media.pause();
});

async function syncPlayer() {
  if (busy) {
    pendingSync = true;
    return;
  }
  busy = true;
  try {
    const bar = document.querySelector("ytmusic-player-bar");
    const media = currentMedia();
    const playing = Boolean(media && !media.paused && !media.ended);
    if (playing && playingMedia !== media) {
      playingMedia = media;
      startedAt = performance.timeOrigin + performance.now();
    }
    const reportedStart = startedAt;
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
      playing,
      startedAt: reportedStart,
      canToggle: Boolean(media && title),
      canNext: Boolean(next && !next.disabled && title),
      canPrevious: Boolean(previous && !previous.disabled && title)
    });
    if (command === "pause" && playing && playingMedia === media && startedAt === reportedStart) media.pause();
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
    if (pendingSync) {
      pendingSync = false;
      void syncPlayer();
    }
  }
}
setInterval(syncPlayer, 900);
for (const event of ["play", "pause", "ended"]) document.addEventListener(event, observePlayback, true);
syncPlayer();
