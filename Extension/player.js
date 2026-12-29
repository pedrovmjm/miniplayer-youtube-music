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
    if (path === "/watch") return current.pathname === path && current.searchParams.get("v") === id
      && (!url.searchParams.has("list") || current.searchParams.get("list") === url.searchParams.get("list"));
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
    else if (path === "/watch" && id) {
      endpoint = { watchEndpoint: { videoId: id } };
      const list = url.searchParams.get("list");
      if (list) endpoint.watchEndpoint.playlistId = list;
    } else if (path === "/") endpoint = { browseEndpoint: { browseId: "FEmusic_home" } };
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
  if (message.type === "syncNow") {
    void syncPlayer();
    return;
  }
  if (message.type !== "pauseForNewPlayback") return;
  if (startedAt > message.startedAt) return;
  for (const media of document.querySelectorAll("video.html5-main-video, audio")) {
    if (!media.paused && !media.ended) media.pause();
  }
});

function label(element) {
  return element?.textContent?.trim() || "";
}

function available(button) {
  return Boolean(button && !button.disabled && !button.hasAttribute("disabled") &&
    !button.hidden && button.getAttribute("aria-disabled") !== "true");
}

function songID(address) {
  if (!address) return "";
  const url = new URL(address, location.origin);
  return url.pathname === "/watch" ? url.searchParams.get("v") || "" : "";
}

function trackInfo(bar) {
  const links = Array.from(bar?.querySelectorAll(".byline a") || []);
  const artist = links.find(a => /\/(?:channel|browse)\/UC[\w-]+/.test(a.pathname));
  const album = links.find(a => /\/browse\/MPRE[\w-]+/.test(a.pathname));
  // The location can be a search or album page while audio continues to play.
  const videoID = songID(bar?.querySelector('a[href*="/watch?"]')?.href)
    || songID(document.querySelector("#movie_player a.ytp-title-link")?.href) || songID(location.href);
  return {
    videoID,
    title: label(bar?.querySelector(".title")).slice(0, 300),
    artist: label(artist || bar?.querySelector(".byline a, .byline")).slice(0, 200),
    artistID: artist?.pathname.split("/").pop() || "",
    albumID: album?.pathname.split("/").pop() || "",
    albumTitle: label(album).slice(0, 300)
  };
}

// The "1:23 / 3:45" the site itself displays for the current song.
function shownTimes(bar) {
  const match = /^\s*(\d+(?::\d{2}){1,2})\s*\/\s*(\d+(?::\d{2}){1,2})\s*$/.exec(label(bar?.querySelector(".time-info")));
  if (!match) return;
  const [position, duration] = match.slice(1).map(stamp => stamp.split(":").reduce((total, part) => total * 60 + Number(part), 0));
  return duration > 0 ? { position, duration } : undefined;
}

// Consecutive songs can share one media element, whose clock then keeps accumulating.
function timeline(media, bar) {
  let duration = media?.duration;
  if (!Number.isFinite(duration) || duration <= 0) {
    return { position: 0, duration: 0, canSeek: false, offset: 0 };
  }
  const time = Number.isFinite(media.currentTime) ? media.currentTime : 0;
  let position = time;
  const shown = shownTimes(bar);
  // Either value can be left over from the previous song, so check both.
  if (shown && (Math.abs(duration - shown.duration) > 2 || Math.abs(time - shown.position) > 2)) {
    ({ position, duration } = shown);
  }
  return {
    position: Math.min(duration, Math.max(0, position)), duration,
    canSeek: Boolean(media.seekable?.length), offset: time - position
  };
}

function seek(media, seconds, bar) {
  const { canSeek, offset } = timeline(media, bar);
  if (!Number.isFinite(seconds) || !canSeek) return;
  const target = seconds + offset;
  for (let i = 0; i < media.seekable.length; i++) {
    if (target >= media.seekable.start(i) && target <= media.seekable.end(i)) {
      media.currentTime = target;
      return;
    }
  }
}

const lastVolume = new WeakMap();

function setVolume(media, volume) {
  if (!Number.isFinite(volume) || volume < 0 || volume > 1) return;
  if (media.volume > 0) lastVolume.set(media, media.volume);
  media.volume = volume;
  media.muted = volume === 0;
}

function toggleMute(media) {
  if (media.volume === 0) setVolume(media, lastVolume.get(media) || 0.5);
  else media.muted = !media.muted;
}

function pressed(button) {
  if (!available(button)) return undefined;
  const value = button.getAttribute("aria-pressed") ?? button.getAttribute("aria-checked");
  if (value === "true" || value === "false") return value === "true";
  if (button.hasAttribute("active")) return true;
}

function playerControls(bar) {
  const likeRenderer = bar?.querySelector("ytmusic-like-button-renderer");
  // Dislike comes first in the site's markup, so match the like button explicitly, in order.
  const like = ["#button-shape-like button", "button.like, tp-yt-paper-icon-button.like", ".like button", ".like"]
    .map(selector => likeRenderer?.querySelector(selector)).find(Boolean);
  const state = likeRenderer?.getAttribute("like-status");
  const signedOut = document.querySelector('ytmusic-nav-bar a[href*="accounts.google.com"], ytmusic-nav-bar .sign-in-link');
  let liked;
  if (!signedOut?.getClientRects().length && available(like) && !likeRenderer.hidden) {
    liked = ["LIKE", "DISLIKE", "INDIFFERENT"].includes(state) ? state === "LIKE" : pressed(like);
  }
  const shuffle = bar?.querySelector(".shuffle, #shuffle-button, .shuffle-button");
  const repeat = bar?.querySelector(".repeat, #repeat-button, .repeat-button");
  let repeatMode;
  if (available(repeat)) {
    const mode = repeat.getAttribute("repeat-mode") || bar.getAttribute("repeat-mode");
    if (mode) repeatMode = { NONE: "off", OFF: "off", ALL: "all", ONE: "one" }[mode.toUpperCase()];
    else if (repeat.querySelector('[icon*="repeat-one"]') || repeat.classList.contains("repeat-one")) repeatMode = "one";
    else if (pressed(repeat) !== undefined) repeatMode = pressed(repeat) ? "all" : "off";
  }
  return { like, shuffle, repeat, state: { liked, shuffle: pressed(shuffle), repeatMode } };
}

const rowIDs = new WeakMap();
let nextRowID = 0;

// A song with audio and video versions renders both rows, showing only one.
function isAlternateVersion(row) {
  const pair = row.closest("ytmusic-playlist-panel-video-wrapper-renderer");
  if (!pair) return false;
  const versions = Array.from(pair.querySelectorAll("ytmusic-player-queue-item"));
  const shown = versions.find(version => version.hasAttribute("selected"))
    || versions.find(version => !version.closest("#counterpart-renderer")) || versions[0];
  return row !== shown;
}

function queueEntries(playingTitle) {
  const entries = [];
  const rows = Array.from(document.querySelectorAll("ytmusic-player-queue ytmusic-player-queue-item"))
    .filter(row => !row.hidden && !isAlternateVersion(row));
  // The site can leave its marks on an earlier row, so the title in the player bar
  // decides first. The marks then separate duplicates and cover a missing title.
  const rank = row => {
    const state = row.getAttribute("play-button-state")?.toUpperCase();
    return (playingTitle && label(row.querySelector(".song-title, .title")).slice(0, 300) === playingTitle ? 8 : 0)
      + (row.hasAttribute("selected") || row.getAttribute("aria-current") === "true" ? 4 : 0)
      + (state === "PLAYING" ? 2 : state === "PAUSED" ? 1 : 0);
  };
  // Only one row is current.
  let playingRow, best = 0;
  for (const row of rows) {
    const score = rank(row);
    if (score > best) [playingRow, best] = [row, score];
  }
  for (const row of rows) {
    const title = label(row.querySelector(".song-title, .title")).slice(0, 300);
    if (!title) continue;
    const artist = label(row.querySelector(".byline, .subtitle")).slice(0, 200);
    const image = row.querySelector("img");
    // Swift's URL decoder rejects empty strings, invalidating the whole report.
    const address = image?.currentSrc || image?.src;
    const artwork = address?.startsWith("https://") && address.length <= 2000 ? address : undefined;
    const stamp = label(row.querySelector(".duration, .duration-text"));
    const duration = /^\d+(?::\d{2}){1,2}$/.test(stamp)
      ? stamp.split(":").reduce((total, part) => total * 60 + Number(part), 0) : 0;
    const current = row === playingRow;
    // Virtualized lists can reuse the same element for a different song.
    const key = JSON.stringify([title, artist, stamp, row.querySelector("a")?.href]);
    if (rowIDs.get(row)?.key !== key) rowIDs.set(row, { key, id: String(++nextRowID) });
    const id = rowIDs.get(row).id;
    entries.push({ row, item: { id, title, artist, artwork, duration, current } });
    if (entries.length === 100) break;
  }
  return entries;
}

let lastLyrics;

function lyricLines(trackKey) {
  const panel = document.querySelector("ytmusic-lyrics-renderer, [page-type='MUSIC_PAGE_TYPE_TRACK_LYRICS'], ytmusic-player-page ytmusic-description-shelf-renderer");
  if (!panel) return [];
  const nodes = panel.querySelectorAll("[data-start-time-ms], [data-start-time]");
  let lines;
  if (nodes.length) {
    lines = Array.from(nodes, node => {
      const time = node.hasAttribute("data-start-time-ms")
        ? Number(node.dataset.startTimeMs) / 1000 : Number(node.dataset.startTime);
      return { time: Number.isFinite(time) && time >= 0 ? time : undefined, text: label(node) };
    });
  } else {
    const content = panel.querySelector(".description, #description, .lyrics");
    lines = (content?.innerText || label(content)).split("\n").map(text => ({ text: text.trim() }));
  }
  // The previous panel often remains mounted while the new lyrics load.
  const stamp = JSON.stringify(lines);
  if (lastLyrics && lastLyrics.trackKey !== trackKey && lastLyrics.stamp === stamp) return [];
  lastLyrics = { trackKey, stamp };
  return lines.filter(line => line.text).slice(0, 500).map(line => ({ ...line, text: line.text.slice(0, 500) }));
}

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
    const track = trackInfo(bar);
    const { title, videoID } = track;
    const source = media?.currentSrc;
    const controls = playerControls(bar);
    const queue = queueEntries(track.title);
    const thumbnail = bar?.querySelector(".thumbnail img, yt-img-shadow img, img.image");
    const artwork = navigator.mediaSession?.metadata?.artwork;
    const cover = artwork?.at(-1)?.src || thumbnail?.currentSrc || thumbnail?.src || "";
    const previous = bar?.querySelector(".previous-button");
    const next = bar?.querySelector(".next-button");
    const { position, duration, canSeek } = timeline(media, bar);
    const command = await chrome.runtime.sendMessage({
      type: "player",
      catalogReply: typeof takeCatalogReply === "function" ? takeCatalogReply() : "",
      ...track,
      position,
      duration,
      canSeek,
      ...controls.state,
      volume: media?.volume ?? 0,
      muted: Boolean(media?.muted || media?.volume === 0),
      canVolume: Boolean(media && title),
      canRadio: Boolean(title && videoID),
      queue: queue.map(entry => entry.item),
      lyrics: title ? lyricLines(JSON.stringify([videoID, title, track.artist])) : [],
      artwork: cover,
      playing,
      startedAt: reportedStart,
      canToggle: Boolean(media && title),
      canNext: Boolean(next && !next.disabled && title),
      canPrevious: Boolean(previous && !previous.disabled && title)
    });
    if (command?.startsWith("catalog:")) {
      void requestCatalog(command.slice(8));
      return;
    }
    if (!command) return;
    // Report the result right away instead of waiting for the next poll.
    setTimeout(syncPlayer, 150);
    // Skips are relative, so they still apply when the previous skip has just changed the track.
    if (command === "previous" || command === "next") {
      const button = command === "next" ? next : previous;
      if (button && !button.disabled) button.click();
      return;
    }
    if (startedAt !== reportedStart || media !== currentMedia()) return;
    if (command === "pause") {
      if (playing && !media.paused) media.pause();
      return;
    }
    const current = document.querySelector("ytmusic-player-bar");
    const latest = trackInfo(current);
    if (title !== latest.title || track.artist !== latest.artist ||
        videoID !== latest.videoID || source !== media?.currentSrc) return;
    if (command === "toggle" && media && title) {
      if (media.paused) await media.play();
      else media.pause();
    }
    if (media && command.startsWith("seek:")) seek(media, Number(command.slice(5)), current);
    if (media && command.startsWith("volume:")) setVolume(media, Number(command.slice(7)));
    if (media && command === "mute") toggleMute(media);
    if (command.startsWith("queue:")) {
      const target = queueEntries(latest.title).find(entry => entry.item.id === command.slice(6));
      if (target && !target.item.current) {
        (target.row.querySelector("ytmusic-play-button-renderer, .song-title") || target.row).click();
      }
    }
    const fresh = playerControls(current);
    if (videoID && command === "like:" + videoID && fresh.state.liked !== undefined &&
        controls.state.liked === fresh.state.liked) fresh.like.click();
    if (command === "shuffle" && fresh.state.shuffle !== undefined) fresh.shuffle.click();
    if (command === "repeat" && fresh.state.repeatMode !== undefined) fresh.repeat.click();
    const play = /^(radio|play):([A-Za-z0-9_-]{1,128})$/.exec(command);
    if (play) {
      const list = play[1] === "radio" ? "&list=RDAMVM" + play[2] : "";
      navigateMusic(location.origin + "/watch?v=" + play[2] + list);
    }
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
for (const event of ["seeked", "volumechange", "loadedmetadata", "emptied"]) {
  document.addEventListener(event, event => {
    if (event.target === currentMedia()) void syncPlayer();
  }, true);
}
syncPlayer();
