let busy = false;
let pendingSync = false;
let playingMedia;
let startedAt;

function currentMedia() {
  const candidates = document.querySelectorAll("video.html5-main-video, audio");
  return Array.from(candidates).find(media => !media.paused && !media.ended)
    || document.querySelector("video.html5-main-video") || candidates[0];
}

function observePlayback(event) {
  const media = event.target;
  if (!media.matches?.("video.html5-main-video, audio")) return;
  if (event.type === "play") {
    if (media.paused || media.ended) return;
    playingMedia = media;
    startedAt = performance.timeOrigin + performance.now();
    // A slow desktop request must not delay a handoff.
    if (busy) {
      const start = startedAt;
      chrome.runtime.sendMessage({ type: "claim", playing: true, startedAt: start })
        .then(reply => {
          if (reply === "pause" && startedAt === start) media.pause();
        }).catch(() => {});
    }
  } else if (playingMedia === media) {
    playingMedia = undefined;
    startedAt = undefined;
  }
  void syncPlayer();
}

function navigateMusic(address) {
  const url = new URL(address);
  if (url.origin !== location.origin) return;
  const path = url.pathname;
  const query = url.searchParams.get("q");
  const id = url.searchParams.get("v");
  const matches = () => {
    const current = new URL(location.href);
    if (path === "/search") return current.pathname === path && current.searchParams.get("q") === query;
    if (path === "/watch") return current.pathname === path && current.searchParams.get("v") === id;
    return current.pathname === path;
  };
  const request = ++navigationNumber;
  const before = location.href;
  if (matches() && path !== "/watch") return;

  // Prefer the site's own router so browsing does not tear down the player.
  const link = Array.from(document.querySelectorAll("ytmusic-guide-entry-renderer a, ytmusic-player-bar a"))
    .find(anchor => anchor.href === url.href && (!anchor.target || anchor.target === "_self"));
  if (link) link.click();
  else {
    let endpoint;
    if (path === "/search" && query) endpoint = { searchEndpoint: { query } };
    else if (path === "/watch" && id) endpoint = { watchEndpoint: { videoId: id } };
    else if (path === "/") endpoint = { browseEndpoint: { browseId: "FEmusic_home" } };
    else if (path === "/library") endpoint = { browseEndpoint: { browseId: "FEmusic_library_landing" } };
    else if (path.startsWith("/browse/")) endpoint = { browseEndpoint: { browseId: path.slice(8) } };
    else return;
    const app = document.querySelector("ytmusic-app") || document.body;
    app.dispatchEvent(new CustomEvent("yt-navigate", {
      bubbles: true, composed: true, cancelable: true, detail: { endpoint }
    }));
  }

  // Older site versions may ignore the event. Never open another tab.
  setTimeout(() => {
    if (request === navigationNumber && location.href === before && !matches()) location.assign(url.href);
  }, 1600);
}

let navigationNumber = 0;
chrome.runtime.onMessage.addListener(message => {
  if (message.type === "navigateMusic") {
    navigateMusic(message.url);
    return;
  }
  if (message.type !== "pauseForNewPlayback") return;
  if (startedAt > message.startedAt) return;
  for (const media of document.querySelectorAll("video.html5-main-video, audio")) {
    if (!media.paused && !media.ended) media.pause();
  }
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
      videoID: new URL(location.href).searchParams.get("v") || "",
      title: title || "",
      artist: artist || "",
      artwork: cover,
      playing,
      startedAt: reportedStart,
      canToggle: Boolean(media && title),
      canNext: Boolean(next && !next.disabled && title),
      canPrevious: Boolean(previous && !previous.disabled && title)
    });
    if (startedAt !== reportedStart || media !== currentMedia()) return;
    if (command === "pause" && playing) media.pause();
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
