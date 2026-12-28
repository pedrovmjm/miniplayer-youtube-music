// Account-scoped metadata requests run only in the isolated content script.
// Never forward page configuration, credentials or raw responses to the desktop.
const catalogReplies = [];
const catalogPages = new Map();
const catalogDestinations = new Map();
const catalogWrites = new Set();
const catalogID = /^[A-Za-z0-9_-]{1,128}$/;

function takeCatalogReply() {
  return catalogReplies.shift() || "";
}

function catalogSession() {
  const config = Array.from(document.scripts, script => script.textContent)
    .filter(text => /"(INNERTUBE_CLIENT_VERSION|LOGGED_IN|SESSION_INDEX|DELEGATED_SESSION_ID)"/.test(text))
    .join("\n");
  const version = /"INNERTUBE_CLIENT_VERSION"\s*:\s*"([^"]+)"/.exec(config)?.[1];
  const account = /"SESSION_INDEX"\s*:\s*"?(\d+)/.exec(config)?.[1] || "0";
  const page = /"DELEGATED_SESSION_ID"\s*:\s*"(\d+)"/.exec(config)?.[1];
  const cookie = /(?:^|;\s*)(?:SAPISID|__Secure-3PAPISID)=([^;]+)/.exec(document.cookie)?.[1];
  if (!cookie || /"LOGGED_IN"\s*:\s*false/.test(config)) throw Error("Sign in to YouTube Music in Edge.");
  if (!version) throw Error("Reload YouTube Music in Edge.");
  return { version, account, page, cookie };
}

async function catalogPost(session, path, payload) {
  const origin = "https://music.youtube.com";
  const timestamp = Math.floor(Date.now() / 1000);
  const bytes = new TextEncoder().encode([timestamp, session.cookie, origin].join(" "));
  const digest = await crypto.subtle.digest("SHA-1", bytes);
  const hash = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
  const headers = {
    "Content-Type": "application/json",
    "X-Goog-AuthUser": session.account,
    "X-Origin": origin,
    Authorization: "SAPISIDHASH " + timestamp + "_" + hash
  };
  if (session.page) headers["X-Goog-PageId"] = session.page;
  const client = { clientName: "WEB_REMIX", clientVersion: session.version };
  const response = await fetch(origin + "/youtubei/v1/" + path, {
    method: "POST", headers, credentials: "same-origin", redirect: "error",
    body: JSON.stringify({ context: { client }, ...payload }), signal: AbortSignal.timeout(8000)
  });
  if ([401, 403].includes(response.status)) throw Error("Check your account in YouTube Music.");
  if (!response.ok) throw Error("Request failed. Check YouTube Music.");
  return response.json();
}

function catalogBrowse(body, songs) {
  const items = [];
  let continuation;
  function visit(value) {
    if (!value || typeof value !== "object") return;
    if (Array.isArray(value)) {
      value.forEach(visit);
      return;
    }
    // Exclude recommendations and nested menus.
    if (value.musicCarouselShelfRenderer || value.menuRenderer) return;
    const row = value.musicResponsiveListItemRenderer || value.musicTwoRowItemRenderer;
    if (row) {
      const columns = row.flexColumns?.map(c => c.musicResponsiveListItemFlexColumnRenderer?.text?.runs) || [];
      const first = (row.title?.runs || columns[0])?.[0];
      const endpoint = row.navigationEndpoint || first?.navigationEndpoint;
      const key = songs ? row.playlistItemData?.videoId || endpoint?.watchEndpoint?.videoId
                        : endpoint?.browseEndpoint?.browseId;
      if (catalogID.test(key || "") && first?.text && (songs || key.startsWith("VL"))) {
        const artist = columns[1]?.find(run => run.navigationEndpoint?.browseEndpoint?.browseId?.startsWith("UC"));
        items.push({ key, title: first.text, subtitle: artist?.text || "" });
      }
      return;
    }
    const token = value.nextContinuationData?.continuation ||
      value.continuationItemRenderer?.continuationEndpoint?.continuationCommand?.token;
    if (token) continuation = token;
    for (const key of ["contents", "continuationContents", "singleColumnBrowseResultsRenderer",
      "twoColumnBrowseResultsRenderer", "secondaryContents", "tabs", "tabRenderer", "content",
      "sectionListRenderer", "gridRenderer", "gridContinuation", "items", "musicShelfRenderer",
      "musicPlaylistShelfRenderer", "musicPlaylistShelfContinuation", "musicShelfContinuation",
      "continuations", "onResponseReceivedActions", "appendContinuationItemsAction", "continuationItems"]) {
      if (value[key]) visit(value[key]);
    }
  }
  visit(body);
  return { items, continuation };
}

function catalogOptions(body) {
  const options = new Map();
  function visit(node) {
    if (!node || typeof node !== "object") return;
    const row = node.playlistAddToOptionRenderer || node.playlistAddToOptionRendererV2;
    if (row) {
      const title = row.title?.simpleText || row.title?.runs?.[0]?.text;
      if (title && catalogID.test(row.playlistId || "") && !row.disabled && row.playlistId !== "LM") {
        options.set("VL" + row.playlistId, {
          title, exists: row.containsSelectedVideos === "ALL" || row.containsSelectedVideos === "SOME"
        });
      }
      return;
    }
    Object.values(node).forEach(visit);
  }
  visit(body);
  return options;
}

async function catalogRequest({operation, key, video, more}) {
  const session = catalogSession();
  const identity = session.account + "/" + (session.page || "");
  let page = { items: [] };
  if (more) {
    page = catalogPages.get(more);
    if (!page || page.identity !== identity || page.operation !== operation || page.key !== key ||
        page.video !== video) throw Error("Reopen this list.");
  } else if (operation === "destinations" || operation === "add") {
    if (!catalogID.test(video)) throw Error("Missing track.");
    const body = await catalogPost(session, "playlist/get_add_to_playlist", { videoIds: [video] });
    const options = catalogOptions(body);
    if (operation === "add") {
      const prior = catalogDestinations.get(key);
      const option = options.get(key);
      if (!option || !prior || prior.title !== option.title || prior.identity !== identity || prior.video !== video) {
        throw Error("Playlist changed. Reopen this list.");
      }
      if (option.exists || prior.exists) throw Error("Track already in playlist.");
      const write = [identity, key, video].join("/");
      if (catalogWrites.has(write)) throw Error("Save in progress.");
      catalogWrites.add(write);
      try {
        const result = await catalogPost(session, "browse/edit_playlist", {
          playlistId: key.slice(2), actions: [{ action: "ACTION_ADD_VIDEO", addedVideoId: video }]
        });
        if (result.status !== "STATUS_SUCCEEDED") throw Error("Save unconfirmed. Check in Edge.");
        prior.exists = true;
        return { saved: true };
      } finally {
        catalogWrites.delete(write);
      }
    }
    catalogDestinations.clear();
    for (const [key, option] of options) {
      catalogDestinations.set(key, { ...option, identity, video });
      page.items.push({
        key, title: option.title, alreadySaved: option.exists,
        subtitle: option.exists ? "Already saved" : ""
      });
    }
  } else if (operation === "library") {
    page.items.push({ key: "VLLM", title: "Liked songs", subtitle: "Favorites" });
  } else if (operation !== "playlist" || !key.startsWith("VL") || !catalogID.test(key)) {
    throw Error("Unknown playlist.");
  }

  if (page.continuation || (!more && ["library", "playlist"].includes(operation))) {
    const params = page.continuation ? { continuation: page.continuation }
      : { browseId: operation === "library" ? "FEmusic_liked_playlists" : key };
    const body = await catalogPost(session, "browse", params);
    const parsed = catalogBrowse(body, operation === "playlist");
    page = { items: page.items.concat(parsed.items.filter(item => operation !== "library" || item.key !== "VLLM")),
             continuation: parsed.continuation };
  }

  // Bound each heartbeat. Retain the remainder in this tab only.
  const items = page.items.slice(0, 32).map(item => ({
    key: item.key, alreadySaved: item.alreadySaved,
    title: item.title.slice(0, 100), subtitle: item.subtitle.slice(0, 60)
  }));
  const reply = { items };
  if (page.items.length > items.length || page.continuation) {
    reply.more = crypto.randomUUID();
    catalogPages.set(reply.more, {
      identity, operation, key, video, items: page.items.slice(items.length), continuation: page.continuation
    });
    if (catalogPages.size > 24) catalogPages.delete(catalogPages.keys().next().value);
  }
  return reply;
}

async function requestCatalog(raw) {
  const request = JSON.parse(raw);
  let response;
  try {
    response = await catalogRequest(request);
  } catch (error) {
    response = { error: error.message.slice(0, 100) };
  }
  catalogReplies.push(JSON.stringify({ id: request.id, ...response }));
  if (catalogReplies.length > 4) catalogReplies.shift();
}
