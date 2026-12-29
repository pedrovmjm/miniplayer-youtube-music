chrome.storage.local.setAccessLevel({ accessLevel: "TRUSTED_CONTEXTS" });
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

// The app answers with a secret only after the user clicks Allow.
let connecting, approvalRetry;
function connect() {
  connecting ??= (async () => {
    const response = await fetch("http://127.0.0.1:43827/connect", {
      method: "POST", cache: "no-store", signal: AbortSignal.timeout(1500)
    });
    const token = await response.text();
    if (response.status === 200 && /^[a-f0-9]{64}$/.test(token)) {
      clearTimeout(approvalRetry);
      approvalRetry = undefined;
      await chrome.storage.local.set({ bridgeToken: token });
      void syncAfterApproval().catch(() => {});
    } else if (response.status === 202) {
      // Ask again soon, so Allow takes effect without waiting for a tab or the alarm.
      approvalRetry ??= setTimeout(() => {
        approvalRetry = undefined;
        void connect();
      }, 1000);
    }
  })().catch(() => {}).finally(() => { connecting = undefined; });
  return connecting;
}

async function connectIfNeeded() {
  const { bridgeToken } = await chrome.storage.local.get("bridgeToken");
  if (!bridgeToken) await connect();
}
chrome.runtime.onInstalled.addListener(connectIfNeeded);
chrome.runtime.onStartup.addListener(connectIfNeeded);

function musicTabs() {
  return chrome.tabs.query({ url: "https://music.youtube.com/*" });
}

function requestReports(tabs) {
  for (const tab of tabs) {
    void chrome.tabs.sendMessage(tab.id, { type: "syncNow" }, { frameId: 0 }).catch(() => {});
  }
}

// A tab opened before the extension was loaded or replaced cannot report. It may be
// playing, so leave it alone and open a new one when no tab answers.
async function syncAfterApproval() {
  const tabs = await musicTabs();
  const answered = await Promise.all(tabs.map(tab => tab.status === "loading" ||
    chrome.tabs.sendMessage(tab.id, { type: "syncNow" }, { frameId: 0 }).then(() => true, () => false)));
  if (!answered.includes(true)) {
    await chrome.tabs.create({ url: "https://music.youtube.com/", active: false });
  }
}

// The app holds this request until it has a command, so clicks do not wait for a poll.
// Edge slows the timer of a hidden, silent tab to about once a minute, so the end of
// each short wait also asks every tab to report.
let listening = false;
async function listen() {
  if (listening) return;
  listening = true;
  try {
    for (;;) {
      const { bridgeToken } = await chrome.storage.local.get("bridgeToken");
      if (!bridgeToken) break;
      const response = await fetch("http://127.0.0.1:43827/wait", {
        method: "POST", cache: "no-store", signal: AbortSignal.timeout(25000),
        headers: { "X-Music-Bridge": bridgeToken, "X-Bridge-Version": "1", "X-Bridge-Wait": "short" }
      });
      if (response.status !== 200) break; // The next report starts listening again.
      const wake = await response.text();
      if (!/^[0-9]*$/.test(wake)) break;
      const tabs = wake ? [{ id: Number(wake) }] : await musicTabs();
      if (!tabs.length) break;
      requestReports(tabs);
    }
  } catch {
    // The app closed or the request timed out.
  } finally {
    listening = false;
  }
}

async function forwardState(message, tabId) {
  const { bridgeToken } = await chrome.storage.local.get("bridgeToken");
  if (!bridgeToken) {
    await connect();
    return "";
  }
  const response = await fetch("http://127.0.0.1:43827/state", {
    method: "POST",
    body: JSON.stringify({ ...message, tab: tabId }),
    headers: {
      "Content-Type": "application/json",
      "X-Music-Bridge": bridgeToken,
      "X-Bridge-Version": "1"
    },
    cache: "no-store",
    signal: AbortSignal.timeout(1500)
  });
  if (response.status === 403) { // Revoked or replaced secret.
    await chrome.storage.local.remove("bridgeToken");
    await connect();
  }
  if (!response.ok) return "";
  if (tabId !== null) await chrome.storage.session.set({ ["player:" + tabId]: true });
  void listen();
  return routeCommand(await response.text());
}

// Only tabs that reported as a player are announced as closed.
chrome.tabs.onRemoved.addListener(async closed => {
  const key = "player:" + closed;
  if (!(await chrome.storage.session.get(key))[key]) return;
  await chrome.storage.session.remove(key);
  // Sent without a tab, so an older app reads it as a heartbeat.
  await forwardState({ type: "closed", closed }, null).catch(() => {});
});

// Keep diagnostics available even with every music tab closed.
chrome.alarms.create("heartbeat", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(async alarm => {
  if (alarm.name !== "heartbeat") return;
  await connectIfNeeded();
  const tabs = await musicTabs();
  if (!tabs.length) return forwardState({ type: "heartbeat" }, null).catch(() => {});
  // Resumes reports after the app or this worker restarted.
  requestReports(tabs);
  void listen();
});
