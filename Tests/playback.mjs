import { createServer } from "node:http";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { createHash } from "node:crypto";

const profile = await mkdtemp(join(tmpdir(), "miniplayer-edge-test-"));
// Exercise the actual MV3 worker and content script without a login or audio.
let navigation = "";
let command = "";
let replyDelay = 0;
let snapshot;
let slow, closedTab;
let connectOrigin = "";
const server = createServer((req, res) => {
  if (req.url === "/connect") {
    connectOrigin = req.headers.origin;
    res.statusCode = 202;
    return res.end("");
  }
  if (req.url === "/state") {
    assert.equal(req.method, "POST");
    assert.equal(req.headers["content-type"], "application/json");
    assert.equal(req.headers["x-music-bridge"], "test-pairing");
    assert.equal(req.headers["x-bridge-version"], "1");
    const chunks = [];
    req.on("data", chunk => chunks.push(chunk));
    req.on("end", () => {
      const report = JSON.parse(Buffer.concat(chunks));
      if (report.type === "closed") closedTab = report.closed;
      if (report.title === "S") slow = { tab: report.tab, count: (slow?.count ?? 0) + 1 };
      if (report.title !== "C") return res.end("");
      assert.ok(Number.isInteger(report.tab));
      snapshot = report;
      const reply = navigation ? "navigate:" + report.tab + ":" + navigation : command;
      setTimeout(() => res.end(reply), replyDelay);
      navigation = "";
      command = "";
    });
    return;
  }
  if (req.url === "/wait") return setTimeout(() => res.end(""), 500);
  res.setHeader("Content-Type", "text/html");
  res.end('<button id="start">Play</button><span id="state">Paused</span>' +
    '<ytmusic-player-bar><a href="/watch?v=test" class="title">Test</a>' +
    '<div class="byline"><a href="/channel/UCtest">Artist</a><a href="/browse/MPREabc">Album</a></div>' +
    '<ytmusic-like-button-renderer like-status="INDIFFERENT">' +
    '<yt-button-shape id="button-shape-dislike" class="dislike"><button aria-pressed="false"></button></yt-button-shape>' +
    '<yt-button-shape id="button-shape-like" class="like"><button aria-pressed="false"></button></yt-button-shape>' +
    '</ytmusic-like-button-renderer>' +
    '<button class="shuffle" aria-pressed="false"></button><button class="repeat" repeat-mode="OFF"></button>' +
    '<button class="next-button"></button>' +
    '</ytmusic-player-bar><ytmusic-player-queue>' +
    '<ytmusic-player-queue-item selected><span class="song-title">Duplicate</span></ytmusic-player-queue-item>' +
    '<ytmusic-playlist-panel-video-wrapper-renderer><div id="primary-renderer">' +
    '<ytmusic-player-queue-item><span class="song-title">Duplicate</span><span class="duration">1:02</span></ytmusic-player-queue-item>' +
    '</div><div id="counterpart-renderer" hidden>' +
    '<ytmusic-player-queue-item><span class="song-title">Duplicate</span><span class="duration">1:05</span></ytmusic-player-queue-item>' +
    '</div></ytmusic-playlist-panel-video-wrapper-renderer>' +
    '</ytmusic-player-queue><ytmusic-lyrics-renderer><span data-start-time-ms="1250">Line</span></ytmusic-lyrics-renderer>' +
    '<video class="html5-main-video"></video>');
});
await new Promise((resolve, reject) => {
  server.once("error", reject);
  server.listen(0, "127.0.0.1", resolve);
});
const origin = `http://127.0.0.1:${server.address().port}`;
const extension = join(profile, "extension");
await mkdir(extension);
const source = file => readFile(new URL("../Extension/" + file, import.meta.url), "utf8");
const manifest = JSON.parse(await source("manifest.json"));
delete manifest.action;
delete manifest.icons;
manifest.host_permissions = [origin + "/*"];
manifest.content_scripts[0].matches = [origin + "/*"];
manifest.content_scripts[0].js.unshift("fixture.js");
await writeFile(join(extension, "manifest.json"), JSON.stringify(manifest));
for (const file of manifest.content_scripts[0].js.slice(1)) {
  await writeFile(join(extension, file), await source(file));
}
const worker = (await source("bridge.js")).replaceAll("https://music.youtube.com", origin)
  .replaceAll("http://127.0.0.1:43827", origin);
// Simulate losing the stored owner and a slow desktop request in the first tab.
const inject = `
  await chrome.storage.local.set({ bridgeToken: "test-pairing" });
  if (message.playing && message.title === "A") {
    await chrome.storage.session.clear();
    await chrome.tabs.sendMessage(tabId, { type: "ownerCleared" });
    return new Promise(resolve => setTimeout(() => resolve(""), 4000));
  }
`;
const forward = "async function forwardState(message, tabId) {";
assert.ok(worker.includes(forward));
await writeFile(join(extension, "bridge.js"), worker.replace(forward, forward + inject));
await writeFile(join(extension, "fixture.js"), `
chrome.runtime.onMessage.addListener(message => {
  if (message.type === "ownerCleared") document.title = "ready";
});
const name = new URL(location.href).searchParams.get("tab");
document.querySelector(".title").textContent = name;
const media = document.querySelector("video");
let playing = false;
Object.defineProperty(media, "paused", { get: () => !playing });
Object.defineProperties(media, {
  duration: { value: 180, configurable: true },
  currentTime: {
    get: () => Number(media.dataset.position ?? 12),
    set: value => { media.dataset.position = String(value); }
  },
  seekable: { value: { length: 1, start: () => 0, end: () => 180 } }
});
media.addEventListener("golive", () => {
  Object.defineProperty(media, "duration", { value: Infinity });
});
for (const [shape, status] of [["like", "LIKE"], ["dislike", "DISLIKE"]]) {
  document.querySelector("#button-shape-" + shape + " button").onclick = e =>
    e.target.closest("ytmusic-like-button-renderer").setAttribute("like-status", status);
}
document.querySelector(".shuffle").onclick = e => e.target.setAttribute("aria-pressed", "true");
document.querySelector(".repeat").onclick = e => e.target.setAttribute("repeat-mode", "ALL");
document.querySelector("ytmusic-player-queue").onclick = e => {
  const row = e.target.closest("ytmusic-player-queue-item");
  const previous = document.querySelector("[selected]");
  previous.removeAttribute("selected");
  previous.setAttribute("play-button-state", "paused");
  row.setAttribute("selected", "");
};
function update(value) {
  if (playing === value) return;
  playing = value;
  document.querySelector("#state").textContent = value ? "Playing" : "Paused";
  media.dispatchEvent(new Event(value ? "play" : "pause"));
}
media.play = () => { update(true); return Promise.resolve(); };
media.pause = () => update(false);
document.querySelector("#start").onclick = () => media.play();
document.body.addEventListener("yt-navigate", event => {
  const endpoint = event.detail.endpoint;
  if (endpoint.watchEndpoint) {
    const { videoId, playlistId } = endpoint.watchEndpoint;
    document.body.dataset.watch = videoId + " " + playlistId;
    history.pushState({}, "", "/watch?" + new URLSearchParams({ v: videoId, list: playlistId }));
  }
  if (endpoint.searchEndpoint) history.pushState({}, "", "/search?" + new URLSearchParams({ q: endpoint.searchEndpoint.query }));
  if (endpoint.browseEndpoint?.browseId === "FEmusic_home") history.pushState({}, "", "/");
});
document.title = name;
// A hidden tab whose timer never fires while the test runs.
if (name === "S") globalThis.setInterval = () => 0;
`);
const edge = spawn("/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge", [
  "--headless=new", "--no-first-run", "--no-default-browser-check",
  "--remote-debugging-port=0", `--user-data-dir=${profile}`,
  `--load-extension=${extension}`, "about:blank"
], { stdio: "ignore" });

async function until(check, timeout = 30000) {
  const deadline = Date.now() + timeout;
  let error;
  do {
    if (edge.exitCode !== null) throw Error(`Edge exited: ${edge.exitCode}`);
    try { const result = await check(); if (result) return result; }
    catch (e) { error = e; }
    await delay(100);
  } while (Date.now() < deadline);
  throw error ?? Error("Timed out waiting for the expected Edge state");
}

const sockets = [];
async function tab(port, name) {
  const page = `${origin}/fixture.html?tab=${name}`;
  const target = await fetch(`http://127.0.0.1:${port}/json/new?${page}`, { method: "PUT" }).then(r => r.json());
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  sockets.push(ws);
  await new Promise((resolve, reject) => {
    ws.addEventListener("open", resolve, { once: true });
    ws.addEventListener("error", reject, { once: true });
  });
  let id = 0;
  return expression => new Promise((resolve, reject) => {
    const request = ++id;
    const listener = event => {
      const message = JSON.parse(event.data);
      if (message.id !== request) return;
      ws.removeEventListener("message", listener);
      if (message.error || message.result?.exceptionDetails) reject(Error(JSON.stringify(message)));
      else resolve(message.result.result.value);
    };
    ws.addEventListener("message", listener);
    ws.send(JSON.stringify({ id: request, method: "Runtime.evaluate", params: { expression, returnByValue: true } }));
  });
}

const state = 'document.querySelector("#state")?.textContent';
const start = 'document.querySelector("#start").click()';
try {
  const port = (await until(() => readFile(join(profile, "DevToolsActivePort"), "utf8"))).split("\n")[0];
  // The desktop app only answers this exact origin, so check what Edge really sends.
  const id = [...createHash("sha256").update(Buffer.from(manifest.key, "base64")).digest("hex").slice(0, 32)]
    .map(c => "abcdefghijklmnop"[parseInt(c, 16)]).join("");
  assert.ok((await source("../Sources/Bridge.swift")).includes(`chrome-extension://${id}`));
  await until(() => connectOrigin);
  assert.equal(connectOrigin, `chrome-extension://${id}`);
  process.stdout.write("PASS: the extension asks to connect from its pinned origin.\n");

  const a = await tab(port, "A");
  await until(async () => await a("document.title") === "A");
  await a(start);
  await until(async () => await a(state) === "Playing");
  await until(async () => await a("document.title") === "ready");

  const b = await tab(port, "B");
  await until(async () => await b("document.title") === "B");
  assert.equal(await a(state), "Playing");
  assert.equal(await b(state), "Paused");
  process.stdout.write("PASS: opening tab B leaves tab A playing.\n");

  await b(start);
  await until(async () => await a(state) === "Paused", 2000);
  assert.equal(await b(state), "Playing");
  process.stdout.write("PASS: starting B pauses A and leaves B playing.\n");

  await a(start);
  await until(async () => await b(state) === "Paused");
  assert.equal(await a(state), "Playing");
  process.stdout.write("PASS: restarting A pauses B and leaves A playing.\n");
  const c = await tab(port, "C");
  await until(async () => await c("document.title") === "C");
  await c(start);
  await until(async () => await a(state) === "Paused");
  assert.equal(await b(state), "Paused");
  assert.equal(await c(state), "Playing");
  const pages = async () => {
    const targets = await fetch('http://127.0.0.1:' + port + '/json/list').then(r => r.json());
    return targets.filter(t => t.type === "page" && t.url.startsWith(origin)).map(t => t.id).sort();
  };
  const original = await pages();
  assert.equal(original.length, 3);
  for (const route of ["/", "/search?q=rock%20%26%20pop", "/"]) {
    navigation = origin + route;
    await until(async () => await c("location.pathname + location.search") === route.replaceAll("%20", "+"), 6000);
    await delay(1750);
    assert.deepEqual(await pages(), original, "Navigation created or replaced a tab");
    assert.equal(await c(state), "Playing", "Navigation reloaded the document or paused the track");
    assert.equal(await c("document.visibilityState"), "visible");
    assert.equal(await a(state), "Paused");
    assert.equal(await b(state), "Paused");
  }
  process.stdout.write("PASS: Home, Search and Home reused C with no new tab or player reset.\n");
  navigation = origin + "/watch?v=song_1&list=PL_test";
  await until(async () => await c("document.body.dataset.watch") === "song_1 PL_test", 6000);
  await delay(1750);
  assert.deepEqual(await pages(), original);
  assert.equal(await c(state), "Playing", "Choosing a listed track reloaded the document");
  process.stdout.write("PASS: a listed track opens with its album or playlist in the same tab.\n");
  async function send(action) {
    command = action;
    await c('document.querySelector("video").dispatchEvent(new Event("seeked"))');
    await until(() => command === "", 3000);
    await c('document.querySelector("video").dispatchEvent(new Event("seeked"))');
  }
  assert.equal(snapshot.artistID, "UCtest");
  assert.equal(snapshot.albumID, "MPREabc");
  assert.deepEqual(snapshot.lyrics, [{ time: 1.25, text: "Line" }]);
  assert.equal(snapshot.position, 12);
  assert.equal(snapshot.duration, 180);
  assert.equal(snapshot.canSeek, true);
  await send("seek:72");
  await until(() => snapshot.position === 72);
  // The media clock has accumulated a previous song; the site's own counter is right.
  await c('document.querySelector("ytmusic-player-bar").insertAdjacentHTML("beforeend", \'<span class="time-info">0:05 / 2:00</span>\')');
  await until(() => snapshot.duration === 120 && snapshot.position === 5);
  await send("seek:30");
  assert.equal(await c('Number(document.querySelector("video").dataset.position)'), 97);
  // Same length, but the elapsed time still carries the previous song.
  await c('document.querySelector(".time-info").textContent = "0:01 / 3:00"');
  await until(() => snapshot.duration === 180 && snapshot.position === 1);
  await c('document.querySelector(".time-info").remove()');
  await c('document.querySelector("video").dataset.position = "72"');
  await until(() => snapshot.position === 72 && snapshot.duration === 180);
  await send("volume:0.375");
  await until(() => snapshot.volume === 0.375);
  await send("mute");
  await until(() => snapshot.muted);
  await send("mute");
  await until(() => !snapshot.muted);
  assert.equal(snapshot.volume, 0.375);
  assert.equal(await b('document.querySelector("video").volume'), 1);
  await c('document.querySelector("video").volume = 0.75');
  await until(() => snapshot.volume === 0.75);
  assert.equal(snapshot.liked, false);
  await send("like:old");
  assert.equal(await c('document.querySelector("ytmusic-like-button-renderer").getAttribute("like-status")'), "INDIFFERENT");
  await send("like:test");
  await until(() => snapshot.liked);
  process.stdout.write("PASS: seeking, two-way per-tab volume, mute restoration and guarded likes.\n");

  assert.equal(snapshot.queue[0].current, true);
  assert.equal(snapshot.queue[0].artwork, undefined);
  assert.notEqual(snapshot.queue[0].id, snapshot.queue[1].id);
  assert.equal(snapshot.queue[1].duration, 62);
  await send("queue:" + snapshot.queue[1].id);
  await until(() => snapshot.queue[1].current);
  assert.equal(snapshot.queue.length, 2, "Listed the hidden video version");
  assert.equal(snapshot.queue.filter(entry => entry.current).length, 1, "Marked two rows as current");
  // The site can leave its mark behind on an earlier row while another song plays.
  const firstTitle = 'document.querySelector("ytmusic-player-queue-item .song-title").textContent = ';
  await c(firstTitle + '"C"');
  await until(() => snapshot.queue[0].current);
  assert.equal(snapshot.queue.filter(entry => entry.current).length, 1, "Kept the stale mark as current");
  await c(firstTitle + '"Duplicate"');
  await until(() => snapshot.queue[1].current);
  await send("shuffle");
  await until(() => snapshot.shuffle);
  await send("repeat");
  await until(() => snapshot.repeatMode === "all");
  await c('document.querySelector(".repeat").setAttribute("repeat-mode", "ONE")');
  await until(() => snapshot.repeatMode === "one");
  await c('document.querySelector("video").dispatchEvent(new Event("golive"))');
  await until(() => snapshot.canSeek === false);
  await send("seek:123");
  assert.equal(await c('document.querySelector("video").dataset.position'), "72");
  await c('document.querySelector(".title").href = "/watch?v=changed"');
  await until(() => snapshot.videoID === "changed");
  assert.deepEqual(snapshot.lyrics, []);
  await c('document.querySelector(".next-button").onclick = e => e.target.dataset.skips = "1"');
  replyDelay = 400;
  command = "next";
  await c('document.querySelector("video").dispatchEvent(new Event("seeked"))');
  await until(() => command === "", 3000);
  // The previous skip lands while this one is still on its way.
  await c('document.querySelector(".title").href = "/watch?v=skipped"');
  await until(async () => await c('document.querySelector(".next-button").dataset.skips') === "1", 3000);
  replyDelay = 0;
  process.stdout.write("PASS: a skip still applies after the track changed under it.\n");
  await send("pause");
  await until(async () => await c(state) === "Paused");
  await send("pause");
  assert.equal(await c(state), "Paused");
  process.stdout.write("PASS: duplicate queue rows, playback modes, live streams, stale lyrics and pause-only expiry.\n");
  await c(start);
  await until(async () => await c(state) === "Playing");
  await a(start);
  await until(async () => await c(state) === "Paused");
  // Verify playback also settles after another status poll.
  await delay(1200);
  assert.deepEqual(await Promise.all([a(state), b(state), c(state)]), ["Playing", "Paused", "Paused"]);
  process.stdout.write("PASS: only the last of three tabs plays after the delayed reply and polling.\n");

  await tab(port, "S");
  await until(() => slow?.count >= 4, 10000);
  process.stdout.write("PASS: a tab without a working timer keeps reporting when asked.\n");
  const targets = await fetch(`http://127.0.0.1:${port}/json/list`).then(r => r.json());
  await fetch(`http://127.0.0.1:${port}/json/close/${targets.find(t => t.title === "S").id}`);
  await until(() => closedTab === slow.tab, 3000);
  process.stdout.write("PASS: closing a player tab is reported.\n");
} finally {
  for (const ws of sockets) ws.close();
  const exited = new Promise(resolve => edge.once("exit", resolve));
  if (edge.exitCode === null) {
    edge.kill();
    await exited;
  }
  server.close();
  await rm(profile, { recursive: true, force: true });
}
