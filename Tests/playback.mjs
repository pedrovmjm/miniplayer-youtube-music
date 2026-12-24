import { createServer } from "node:http";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const profile = await mkdtemp(join(tmpdir(), "miniplayer-edge-test-"));
// Exercise the actual MV3 worker and content script without a login or audio.
let navigation = "";
const server = createServer((req, res) => {
  if (req.url.startsWith("/command?")) {
    const tab = new URL(req.url, origin).searchParams.get("tab");
    res.end(navigation ? "navigate:" + tab + ":" + navigation : "");
    navigation = "";
    return;
  }
  res.setHeader("Content-Type", "text/html");
  res.end('<button id="start">Play</button><span id="state">Paused</span>' +
    '<ytmusic-player-bar><span class="title">Test</span></ytmusic-player-bar>' +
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
manifest.host_permissions = [origin + "/*"];
manifest.content_scripts[0].matches = [origin + "/*"];
manifest.content_scripts[0].js.unshift("fixture.js");
await writeFile(join(extension, "manifest.json"), JSON.stringify(manifest));
await writeFile(join(extension, "player.js"), await source("player.js"));
const worker = (await source("bridge.js")).replaceAll("https://music.youtube.com", origin);
// Simulate losing the stored owner and a slow desktop request in the first tab.
await writeFile(join(extension, "bridge.js"), worker.slice(0, worker.indexOf("function forwardState")) + `
async function forwardState(message, tabId) {
  if (message.playing && message.title === "A") {
    await chrome.storage.session.clear();
    await chrome.tabs.sendMessage(tabId, { type: "ownerCleared" });
    return new Promise(resolve => setTimeout(() => resolve(""), 4000));
  }
  if (message.title === "C" && message.playing) {
    return fetch("${origin}/command?tab=" + tabId).then(r => r.text()).then(routeCommand);
  }
  return Promise.resolve("");
}
`);
await writeFile(join(extension, "fixture.js"), `
chrome.runtime.onMessage.addListener(message => {
  if (message.type === "ownerCleared") document.title = "ready";
});
const name = new URL(location.href).searchParams.get("tab");
document.querySelector(".title").textContent = name;
const media = document.querySelector("video");
let playing = false;
Object.defineProperty(media, "paused", { get: () => !playing });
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
  if (endpoint.searchEndpoint) history.pushState({}, "", "/search?" + new URLSearchParams({ q: endpoint.searchEndpoint.query }));
  if (endpoint.browseEndpoint?.browseId === "FEmusic_home") history.pushState({}, "", "/");
});
document.title = name;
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
  await a(start);
  await until(async () => await c(state) === "Paused");
  // Verify playback also settles after another status poll.
  await delay(1200);
  assert.deepEqual(await Promise.all([a(state), b(state), c(state)]), ["Playing", "Paused", "Paused"]);
  process.stdout.write("PASS: only the last of three tabs plays after the delayed reply and polling.\n");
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
