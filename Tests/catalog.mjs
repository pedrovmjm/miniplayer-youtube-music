// Offline fixtures for account scoping, pagination and explicit playlist writes.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const document = {
  cookie: "",
  scripts: [{ textContent: '{"INNERTUBE_CLIENT_VERSION":"test","SESSION_INDEX":"1"}' }]
};
let account = "1";
const sent = [];
const replies = [];
const context = {
  document, crypto, TextEncoder, AbortSignal,
  async fetch(url, options) {
    assert.ok(url.startsWith("https://music.youtube.com/youtubei/v1/"));
    assert.equal(options.credentials, "same-origin");
    assert.equal(options.redirect, "error");
    assert.equal(options.headers["X-Goog-AuthUser"], account);
    assert.match(options.headers.Authorization, /^SAPISIDHASH \d+_[0-9a-f]{40}$/);
    sent.push({ path: url.split("/v1/")[1], ...JSON.parse(options.body) });
    const data = replies.shift();
    assert.ok(data);
    return { ok: true, status: 200, json: async () => data };
  }
};
runInNewContext(readFileSync(new URL("../Extension/catalog.js", import.meta.url), "utf8"), context);
let counter = 0;
async function request(operation, key = "", video = "", more = "") {
  const id = String(++counter);
  await context.requestCatalog(JSON.stringify({ operation, key, video, more, id }));
  const result = JSON.parse(context.takeCatalogReply());
  assert.equal(result.id, id);
  assert.ok(!JSON.stringify(result).includes("cookie-test"));
  assert.equal(context.takeCatalogReply(), "");
  return result;
}
assert.match((await request("library")).error, /Sign in/);
document.cookie = "SAPISID=cookie-test";
const playlist = { musicTwoRowItemRenderer: {
  title: { runs: [{ text: "Collection" }] },
  navigationEndpoint: { browseEndpoint: { browseId: "VLPL_test" } }
} };
replies.push({ contents: { gridRenderer: { items: [playlist] } } });
assert.deepEqual((await request("library")).items.map(item => item.key), ["VLLM", "VLPL_test"]);
const songs = Array.from({length: 48}, (_, index) => ({ musicResponsiveListItemRenderer: {
  flexColumns: [{musicResponsiveListItemFlexColumnRenderer: { text: { runs: [{text: "Song " + index}] } }}],
  playlistItemData: { videoId: "v" + (index % 10) }
} }));
replies.push({ contents: { musicPlaylistShelfRenderer: {
  contents: songs, continuations: [{ nextContinuationData: { continuation: "token" } }]
} } });
const first = await request("playlist", "VLPL_test");
assert.equal(first.items.length, 32);
assert.equal(first.items[31].key, "v1");
assert.match((await request("playlist", "VLLM", "", first.more)).error, /Reopen/);
replies.push({ continuationContents: { musicPlaylistShelfContinuation: { contents: [songs[0]] } } });
const second = await request("playlist", "VLPL_test", "", first.more);
assert.equal(second.items.length, 17);
assert.equal(second.items[0].title, "Song 32");
assert.equal(second.items.at(-1).title, "Song 0");
assert.equal(sent.at(-1).continuation, "token");
assert.equal(second.more, undefined);
const options = { playlists: [{ playlistAddToOptionRenderer: {
  playlistId: "PL_test", title: {simpleText:"Collection"}, containsSelectedVideos: "NONE"
} }] };
replies.push(options, options, { status: "STATUS_SUCCEEDED" }, options);
const list = await request("destinations", "", "v2");
assert.equal(list.items[0].key, "VLPL_test");
assert.equal((await request("add", "VLPL_test", "v2")).saved, true);
assert.equal(sent.at(-1).playlistId, "PL_test");
assert.deepEqual(sent.at(-1).actions, [{action:"ACTION_ADD_VIDEO", addedVideoId:"v2"}]);
assert.match((await request("add", "VLPL_test", "v2")).error, /already/);
account = "2";
document.scripts[0].textContent = '{"INNERTUBE_CLIENT_VERSION":"test","SESSION_INDEX":"2"}';
replies.push(options);
assert.match((await request("add", "VLPL_test", "v2")).error, /changed/);
assert.equal(sent.filter(entry => entry.path === "browse/edit_playlist").length, 1);
assert.match((await request("playlist", "../wrong")).error, /Unknown/);
assert.equal(replies.length, 0);
console.log("PASS: library, favorites, ordered paging, writable playlists, duplicate and account safeguards");
