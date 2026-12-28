import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const origin = "https://music.youtube.com";
const local = "http://127.0.0.1:43827";
const storage = {};
const requests = [];
const routed = [];
let alarm, receive, command = "";
let tabs = [];
let pairingStatus = 200;
const token = "ab".repeat(32);

const chrome = {
  storage: { local: {
    setAccessLevel: options => assert.equal(options.accessLevel, "TRUSTED_CONTEXTS"),
    get: async key => ({ [key]: storage[key] }),
    set: async values => Object.assign(storage, values)
  } },
  tabs: {
    query: async query => {
      assert.equal(query.url, origin + "/*");
      return tabs;
    },
    update: async (id, options) => routed.push([id, options.active]),
    sendMessage: async (id, message, options) => routed.push([id, message.type, message.url, options.frameId])
  },
  alarms: {
    create: (name, options) => {
      assert.equal(name, "heartbeat");
      assert.equal(options.periodInMinutes, 0.5);
    },
    onAlarm: { addListener: fn => { alarm = fn; } }
  },
  runtime: { onMessage: { addListener: fn => { receive = fn; } } }
};
const form = {};
const field = { value: "12345678" };
const document = { querySelector: selector => selector === "form" ? form : selector === "input" ? field : {} };
const fetch = async (url, request) => {
  requests.push({ url, request });
  return url === local + "/pair" ? new Response(token, { status: pairingStatus }) : new Response(command);
};
for (const name of ["pair.js", "bridge.js"]) {
  const script = await readFile(new URL("../Extension/" + name, import.meta.url), "utf8");
  runInNewContext(script, { chrome, document, fetch, AbortSignal, URL }, { filename: name });
}

const heartbeat = () => alarm({ name: "heartbeat" });
await heartbeat();
assert.equal(requests.length, 0, "Unpaired worker sent status");
pairingStatus = 403;
await form.onsubmit({ preventDefault() {} });
assert.equal(storage.bridgeToken, undefined, "Refused pairing persisted a token");
pairingStatus = 200;
await form.onsubmit({ preventDefault() {} });
assert.equal(storage.bridgeToken, token);
assert.equal(field.value, "");
assert.equal(requests.length, 2);
for (const { url, request } of requests.splice(0)) {
  assert.equal(url, local + "/pair");
  assert.equal(request.method, "POST");
  assert.equal(request.headers["X-Pair-Code"], "12345678");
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
delete storage.bridgeToken;
requests.length = 0;
assert.equal(await send(), "");
assert.equal(requests.length, 0, "Revoked pairing continued sending state");
console.log("PASS: pairing, authenticated POST, heartbeat, tab-bound routing and local revocation.");
