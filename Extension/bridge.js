const BRIDGE_TOKEN = "__BRIDGE_TOKEN__";
let ownership = Promise.resolve();

async function claimPlayback(tabId, startedAt) {
  const { playbackOwner } = await chrome.storage.session.get("playbackOwner");
  if (playbackOwner?.tabId === tabId && playbackOwner.startedAt === startedAt) return true;
  if (playbackOwner && (startedAt < playbackOwner.startedAt ||
      (startedAt === playbackOwner.startedAt && tabId < playbackOwner.tabId))) return false;

  await chrome.storage.session.set({ playbackOwner: { tabId, startedAt } });
  if (playbackOwner && playbackOwner.tabId !== tabId) {
    // A closed or discarded tab has no receiver. A live tab can also catch up on its next report.
    void chrome.tabs.sendMessage(playbackOwner.tabId, { type: "pauseForNewPlayback", startedAt })
      .catch(() => {});
  }
  return true;
}

function isPlayerTab(sender) {
  return sender.frameId === 0 && Number.isInteger(sender.tab?.id) &&
    sender.origin === "https://music.youtube.com";
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message.type !== "player" || !isPlayerTab(sender)) return;
  const tabId = sender.tab.id;
  const startedAt = message.startedAt;
  if (message.playing === true && Number.isFinite(startedAt)) {
    const claim = ownership.then(() => claimPlayback(tabId, startedAt));
    ownership = claim.catch(() => {});
    claim.then(allowed => allowed ? forwardState(message, tabId) : "pause")
      .then(reply, () => reply(""));
  } else {
    forwardState(message, tabId).then(reply, () => reply(""));
  }
  return true;
});

function forwardState(message, tabId) {
  const params = new URLSearchParams({
    tab: String(tabId),
    title: String(message.title).slice(0, 300),
    artist: String(message.artist).slice(0, 200),
    artwork: String(message.artwork || "").slice(0, 2000),
    playing: String(message.playing),
    canToggle: String(message.canToggle),
    canNext: String(message.canNext),
    canPrevious: String(message.canPrevious)
  });
  return fetch("http://127.0.0.1:43827/state?" + params, {
    headers: {"X-Music-Bridge": BRIDGE_TOKEN},
    cache: "no-store",
    signal: AbortSignal.timeout(1500)
  }).then(response => response.ok ? response.text() : "");
}
