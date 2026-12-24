const BRIDGE_TOKEN = "__BRIDGE_TOKEN__";
let ownership = Promise.resolve();

async function claimPlayback(tabId, startedAt) {
  const { playbackOwner } = await chrome.storage.session.get("playbackOwner");
  if (playbackOwner?.tabId === tabId && playbackOwner.startedAt === startedAt) return true;
  if (playbackOwner && (startedAt < playbackOwner.startedAt ||
      (startedAt === playbackOwner.startedAt && tabId < playbackOwner.tabId))) return false;

  await chrome.storage.session.set({ playbackOwner: { tabId, startedAt } });
  // The stored owner can be missing or a previous pause may have been lost.
  // Only fan out on a new start, never on the periodic status reports.
  const tabs = await chrome.tabs.query({ url: "https://music.youtube.com/*" });
  for (const tab of tabs) {
    if (tab.id === tabId || !Number.isInteger(tab.id)) continue;
    void chrome.tabs.sendMessage(tab.id, { type: "pauseForNewPlayback", startedAt })
      .catch(() => {}); // The tab may be loading, discarded or already closed.
  }
  return true;
}

function isPlayerTab(sender) {
  return sender.frameId === 0 && Number.isInteger(sender.tab?.id) &&
    sender.origin === "https://music.youtube.com";
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (!isPlayerTab(sender) || !["player", "claim"].includes(message.type)) return;
  const tabId = sender.tab.id;
  const startedAt = message.startedAt;
  if (message.playing === true && Number.isFinite(startedAt)) {
    const claim = ownership.then(() => claimPlayback(tabId, startedAt));
    ownership = claim.catch(() => {});
    claim.then(allowed => {
      if (!allowed) return "pause";
      return message.type === "player" ? forwardState(message, tabId) : "";
    })
      .then(reply, () => reply(""));
  } else if (message.type === "player") {
    forwardState(message, tabId).then(reply, () => reply(""));
  }
  return true;
});

// Navigation is independent of the tab that happened to poll the app.
async function routeCommand(command) {
  if (!command.startsWith("navigate:")) return command;
  const match = /^navigate:([0-9]+):(.+)$/.exec(command);
  if (!match) return "";
  const url = new URL(match[2]);
  if (url.origin !== "https://music.youtube.com" ||
      !/^\/(?:search|library|watch|browse\/[A-Za-z0-9_-]+)?$/.test(url.pathname)) return "";

  const tabs = await chrome.tabs.query({ url: "https://music.youtube.com/*" });
  const target = tabs.find(tab => tab.id === Number(match[1]));
  if (!target) return "";
  await chrome.tabs.update(target.id, { active: true });
  await chrome.windows.update(target.windowId, { focused: true }).catch(() => {});
  try {
    await chrome.tabs.sendMessage(target.id, { type: "navigateMusic", url: url.href }, { frameId: 0 });
  } catch {
    // A reloading tab may not yet have a listener. Keep the same tab ID.
    const current = await chrome.tabs.get(target.id);
    if (current.url && new URL(current.url).origin === url.origin) {
      await chrome.tabs.update(target.id, { url: url.href });
    }
  }
  return "";
}

function forwardState(message, tabId) {
  const params = new URLSearchParams({
    tab: String(tabId),
    videoID: String(message.videoID || "").slice(0, 128),
    title: String(message.title).slice(0, 300),
    artist: String(message.artist).slice(0, 200),
    artwork: String(message.artwork || "").slice(0, 2000),
    playing: String(message.playing),
    startedAt: String(message.startedAt ?? 0),
    canToggle: String(message.canToggle),
    canNext: String(message.canNext),
    canPrevious: String(message.canPrevious)
  });
  return fetch("http://127.0.0.1:43827/state?" + params, {
    headers: {"X-Music-Bridge": BRIDGE_TOKEN},
    cache: "no-store",
    signal: AbortSignal.timeout(1500)
  }).then(response => response.ok ? response.text() : "").then(routeCommand);
}
