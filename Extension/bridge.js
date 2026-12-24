const BRIDGE_TOKEN = "__BRIDGE_TOKEN__";
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message.type !== "player" || !sender.url ||
      new URL(sender.url).origin !== "https://music.youtube.com" || sender.frameId !== 0) return;
  const params = new URLSearchParams({
    tab: String(sender.tab.id),
    title: String(message.title).slice(0, 300),
    artist: String(message.artist).slice(0, 200),
    artwork: String(message.artwork || "").slice(0, 2000),
    playing: String(message.playing),
    canToggle: String(message.canToggle),
    canNext: String(message.canNext),
    canPrevious: String(message.canPrevious)
  });
  fetch("http://127.0.0.1:43827/state?" + params, {
    headers: {"X-Music-Bridge": BRIDGE_TOKEN},
    cache: "no-store",
    signal: AbortSignal.timeout(1500)
  }).then(response => response.ok ? response.text() : "")
    .then(reply, () => reply(""));
  return true;
});
