import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const origin = "https://music.youtube.com";
const local = "http://127.0.0.1:43827";
const storage = {};
const requests = [];
const routed = [];
let alarm, receive, remove, command = "";
const session = {};
const opened = [];
const deaf = new Set();
// Approval retries run only when the test fires them.
let retry;
const setTimer = fn => { retry = fn; return 1; };
const clearTimer = () => { retry = undefined; };
let tabs = [];
let connectStatus = 202;
let stateStatus = 200;
let installed;
const token = "ab".repeat(32);

const chrome = {
  storage: { local: {
    setAccessLevel: options => assert.equal(options.accessLevel, "TRUSTED_CONTEXTS"),
    get: async key => ({ [key]: storage[key] }),
    set: async values => Object.assign(storage, values),
    remove: async key => delete storage[key]
  }, session: {
    get: async key => ({ [key]: session[key] }),
    set: async values => Object.assign(session, values),
    remove: async key => delete session[key]
  } },
  tabs: {
    onRemoved: { addListener: fn => { remove = fn; } },
    query: async query => {
      assert.equal(query.url, origin + "/*");
      return tabs;
    },
    update: async (id, options) => routed.push([id, options.active]),
    create: async options => opened.push({ ...options }),
    sendMessage: async (id, message, options) => {
      if (deaf.has(id)) throw new Error("Receiving end does not exist.");
      routed.push([id, message.type, message.url, options.frameId]);
    }
  },
  alarms: {
    create: (name, options) => {
      assert.equal(name, "heartbeat");
      assert.equal(options.periodInMinutes, 0.5);
    },
    onAlarm: { addListener: fn => { alarm = fn; } }
  },
  runtime: {
    onMessage: { addListener: fn => { receive = fn; } },
    onInstalled: { addListener: fn => { installed = fn; } },
    onStartup: { addListener: () => {} }
  }
};
// Each /wait stays parked until the test answers it, as the app does.
let parked;
let waits = 0;
const fetch = async (url, request) => {
  if (url === local + "/wait") {
    assert.equal(request.headers["X-Bridge-Wait"], "short");
    waits++;
    return new Promise(resolve => { parked = body => { parked = undefined; resolve(new Response(body)); }; });
  }
  requests.push({ url, request });
  return url === local + "/connect"
    ? new Response(connectStatus === 200 ? token : "", { status: connectStatus })
    : new Response(command, { status: stateStatus });
};
const script = await readFile(new URL("../Extension/bridge.js", import.meta.url), "utf8");
runInNewContext(script, { chrome, fetch, AbortSignal, URL, setTimeout: setTimer, clearTimeout: clearTimer },
  { filename: "bridge.js" });
const settle = () => new Promise(resolve => setTimeout(resolve, 0));

const heartbeat = () => alarm({ name: "heartbeat" });
await installed();
assert.equal(storage.bridgeToken, undefined, "Stored a secret before approval");
assert.ok(retry, "Did not ask again while approval is pending");
retry(); // The user has not clicked yet.
await settle();
assert.ok(retry, "Stopped asking while approval is pending");
assert.deepEqual(opened, []);
connectStatus = 200; // Allow.
retry();
await settle();
assert.equal(storage.bridgeToken, token);
assert.equal(retry, undefined, "Kept asking after approval, which would prompt again");
assert.deepEqual(opened.splice(0), [{ url: origin + "/", active: false }], "No music tab to sync with");

const approve = async () => {
  delete storage.bridgeToken;
  await installed();
  await settle();
};
tabs = [{ id: 7 }, { id: 9 }];
deaf.add(7);
await approve();
assert.deepEqual(opened, [], "Opened a tab although one already reports");
assert.deepEqual(routed.splice(0).map(r => r.slice(0, 2)), [[9, "syncNow"]]);
deaf.add(9);
await approve();
assert.deepEqual(opened.splice(0), [{ url: origin + "/", active: false }], "Unreachable tabs need a new one");
assert.deepEqual(routed, [], "Touched a tab that cannot report");
tabs = [{ id: 7, status: "loading" }];
await approve();
assert.deepEqual(opened, [], "Opened a second tab while one is loading");
deaf.clear();
tabs = [];
for (const { url, request } of requests.splice(0)) {
  assert.equal(url, local + "/connect");
  assert.equal(request.method, "POST");
}

function takeReport() {
  const { url, request } = requests.shift();
  assert.equal(url, local + "/state");
  assert.equal(request.method, "POST");
  assert.equal(request.headers["X-Music-Bridge"], token);
  assert.equal(request.headers["X-Bridge-Version"], "1");
  assert.equal(request.headers["Content-Type"], "application/json");
  assert.equal(request.cache, "no-store");
  return JSON.parse(request.body);
}

await heartbeat();
assert.deepEqual(takeReport(), { type: "heartbeat", tab: null });
tabs = [{ id: 7 }, { id: 9 }];
await heartbeat();
await settle();
assert.deepEqual(routed.splice(0).map(r => r.slice(0, 2)), [[7, "syncNow"], [9, "syncNow"]]);
const report = { type: "player", playing: false, tab: 900, title: "Track", position: 12, volume: 0.25 };
const sender = { origin, frameId: 0, tab: tabs[0] };
assert.equal(receive(report, { ...sender, frameId: 1 }, assert.fail), undefined);
assert.equal(receive(report, { ...sender, origin: "https://example.org" }, assert.fail), undefined);
assert.equal(requests.length, 0, "Unexpected heartbeat or report from an unrelated frame");
const send = () => new Promise(resolve => receive(report, sender, resolve));
command = "seek:17";
assert.equal(await send(), "seek:17");
assert.deepEqual(takeReport(), { ...report, tab: 7 });
for (command of ["navigate:9:https://example.org/", "navigate:9:" + origin + "/settings", "navigate:8:" + origin + "/"]) {
  assert.equal(await send(), "");
}
assert.deepEqual(routed, []);
command = "navigate:9:" + origin + "/search?q=demo";
assert.equal(await send(), "");
assert.deepEqual(routed, [[9, true], [9, "navigateMusic", origin + "/search?q=demo", 0]]);
await new Promise(resolve => setTimeout(resolve, 0));
routed.length = 0;
const listed = origin + "/watch?v=song_1&list=PL_test";
command = "navigate:9:" + listed;
assert.equal(await send(), "");
assert.deepEqual(routed, [[9, true], [9, "navigateMusic", listed, 0]], "Navigation lost the track's list");
await settle();
routed.length = 0;
command = "";
parked("9");
await settle();
assert.deepEqual(routed.splice(0), [[9, "syncNow", undefined, 0]], "A waiting command did not reach its tab");

// A hidden tab whose timer is slowed: it only reports when asked, cycle after cycle.
for (let cycle = 0; cycle < 5; cycle++) {
  parked("");
  await settle();
  assert.deepEqual(routed.splice(0).map(r => r.slice(0, 2)), [[7, "syncNow"], [9, "syncNow"]], "A slowed tab was not asked to report");
}
assert.ok(parked, "Stopped listening while music tabs remain");
tabs = [];
const before = waits;
parked("");
await settle();
assert.equal(waits, before, "Kept waiting with every music tab closed");

requests.length = 0;
command = "";
await remove(12);
assert.equal(requests.length, 0, "Announced an unrelated tab");
await remove(7);
assert.deepEqual(takeReport(), { type: "closed", closed: 7, tab: null });
await remove(7);
assert.equal(requests.length, 0);
delete storage.bridgeToken;
requests.length = 0;
connectStatus = 202;
assert.equal(await send(), "");
assert.deepEqual(requests.splice(0).map(r => r.url), [local + "/connect"], "Sent state without a secret");
storage.bridgeToken = "stale";
stateStatus = 403;
assert.equal(await send(), "");
assert.deepEqual(requests.map(r => r.url), [local + "/state", local + "/connect"]);
console.log("PASS: approval-based connection, authenticated POST, heartbeat, tab-bound routing and local revocation.");
