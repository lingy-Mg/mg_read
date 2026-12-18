import { createRequire as __mgreadCreateRequire } from 'node:module'; const require = __mgreadCreateRequire(import.meta.url);

// ../../../packages/mg_read_plugin_cache/content-limits.js
var contentLimits = Object.freeze({
  "inlineBytes": 10485760,
  "novelBytes": 10485760,
  "novelMetadataBytes": 1048576,
  "rpcEnvelopeBytes": 65536,
  "catalogItems": 1e5,
  "mangaPages": 1e5,
  "labelCharacters": 4096,
  "metadataCharacters": 1048576,
  "idCharacters": 65536,
  "cursorCharacters": 65536,
  "resourceTokenCharacters": 262144,
  "upstreamUrlCharacters": 65536,
  "urlCharacters": 266240,
  "httpHeaderBytes": 294912,
  "headerValueCharacters": 65536,
  "imageBytes": 52428800,
  "coverBytes": 52428800,
  "hlsBytes": 10485760,
  "sourceHtmlBytes": 67108864,
  "cacheEntryBytes": 67108864,
  "cacheTotalBytes": 1073741824,
  "sourceDecodePixels": 1e8,
  "novelAttemptSeconds": 90,
  "contentTimeoutSeconds": 300,
  "readerWaitSeconds": 330,
  "localFileBytes": 2147483648,
  "localExpandedBytes": 17179869184,
  "localEntries": 2e5,
  "epubContainerBytes": 67108864,
  "epubXhtmlBytes": 134217728,
  "epubMetadataBytes": 16777216,
  "epubResourceBytes": 104857600,
  "epubBlocks": 1e6,
  "epubDepth": 512,
  "epubNodes": 2e6,
  "epubTableRows": 1e5,
  "epubTableColumns": 1e4,
  "shelfItems": 1e4,
  "pluginArtifactBytes": 268435456,
  "pluginBatchBytes": 2147483648,
  "pluginArchiveBytes": 268435456,
  "pluginArchiveEntryBytes": 268435456,
  "pluginArchiveExpandedBytes": 536870912,
  "pluginArchiveEntries": 1e5
});

// ../../../packages/mg_read_plugin_cache/index.js
import { createHash, randomUUID } from "node:crypto";
import { mkdir, readdir, readFile, rename, rm, stat, utimes, writeFile } from "node:fs/promises";
import { isAbsolute, resolve } from "node:path";
var schemaVersion = 2;
var directoryName = "plugin-cache-v2";
var maximumCacheBytes = contentLimits.cacheTotalBytes;
var maximumEntryBytes = contentLimits.cacheEntryBytes;
var cacheFilePattern = /^[a-f0-9]{64}\.json$/u;
var PluginCache = class {
  #root;
  #now;
  #maximumCacheBytes;
  #maximumEntryBytes;
  #logger;
  #inflight = /* @__PURE__ */ new Map();
  #backgroundRefreshes = /* @__PURE__ */ new Map();
  constructor(cacheDir, options = {}) {
    this.#root = isAbsolute(cacheDir) ? resolve(cacheDir, directoryName) : void 0;
    this.#now = options.now ?? Date.now;
    this.#maximumCacheBytes = positiveLimit(options.maximumCacheBytes ?? maximumCacheBytes);
    this.#maximumEntryBytes = positiveLimit(options.maximumEntryBytes ?? maximumEntryBytes);
    this.#logger = options.logger;
    this.#debug("缓存已启用");
  }
  getOrFetchText(url, policy, fetcher) {
    return this.getOrFetchTextResult(url, policy, fetcher).then((result) => result.value);
  }
  getOrFetchTextResult(url, policy, fetcher) {
    return this.#getOrFetch(cacheKey(policy.namespace, url), policy, async () => ({ value: await fetcher(), storedAtMs: this.#now() }), asText);
  }
  getOrFetchJson(cacheKeyInput, policy, fetcher, decode) {
    return this.getOrFetchJsonResult(cacheKeyInput, policy, fetcher, decode).then((result) => result.value);
  }
  getOrFetchJsonResult(cacheKeyInput, policy, fetcher, decode) {
    if (typeof cacheKeyInput !== "string" || cacheKeyInput.length === 0 || cacheKeyInput.length > 512) throw new Error("Cache key is invalid.");
    return this.#getOrFetch(cacheKey(policy.namespace, cacheKeyInput), policy, fetcher, decode);
  }
  #getOrFetch(key, policy, fetcher, decode) {
    if (this.#root === void 0) return fetcher();
    const existing = this.#inflight.get(key);
    if (existing !== void 0) {
      this.#debug("缓存合并进行中的请求");
      return existing;
    }
    const pending = this.#readOrFetch(key, policy, fetcher, decode);
    this.#inflight.set(key, pending);
    void pending.then(() => this.#inflight.delete(key), () => this.#inflight.delete(key));
    return pending;
  }
  async #readOrFetch(key, policy, fetcher, decode) {
    const cached = await this.#read(key, decode);
    if (cached !== void 0 && this.#now() - cached.storedAtMs <= policy.staleAfterMs) {
      this.#debug(`缓存命中：命名空间=${policy.namespace}`);
      void this.#touch(key);
      return cached;
    }
    if (cached !== void 0 && policy.serveStaleWhileRevalidate === true) {
      this.#debug(`缓存命中旧数据并后台刷新：命名空间=${policy.namespace}`);
      void this.#refreshInBackground(key, fetcher);
      void this.#touch(key);
      return cached;
    }
    const backgroundRefresh = this.#backgroundRefreshes.get(key);
    if (backgroundRefresh !== void 0) {
      this.#debug(`等待缓存刷新：命名空间=${policy.namespace}`);
      await backgroundRefresh;
      const refreshed = await this.#read(key, decode);
      if (refreshed !== void 0 && this.#now() - refreshed.storedAtMs <= policy.staleAfterMs) return refreshed;
    }
    try {
      this.#debug(`缓存未命中：命名空间=${policy.namespace}`);
      const fetched = await fetcher();
      const storedAtMs = validStoredAt(fetched.storedAtMs) ? fetched.storedAtMs : this.#now();
      await this.#write(key, fetched.value, storedAtMs);
      this.#debug(`缓存请求完成：命名空间=${policy.namespace}`);
      return Object.freeze({ value: fetched.value, storedAtMs });
    } catch (error) {
      if (cached !== void 0 && policy.allowStaleOnError !== false) {
        this.#warn(`缓存请求失败，回退旧数据：命名空间=${policy.namespace}`);
        return cached;
      }
      this.#warn(`缓存请求失败：命名空间=${policy.namespace}`);
      throw error;
    }
  }
  #refreshInBackground(key, fetcher) {
    const existing = this.#backgroundRefreshes.get(key);
    if (existing !== void 0) return existing;
    const refresh = (async () => {
      try {
        this.#debug("cache_refresh_started");
        const fetched = await fetcher();
        await this.#write(key, fetched.value, validStoredAt(fetched.storedAtMs) ? fetched.storedAtMs : this.#now());
        this.#debug("cache_refresh_completed");
      } catch {
        this.#warn("cache_refresh_failed");
      }
    })();
    this.#backgroundRefreshes.set(key, refresh);
    void refresh.then(() => this.#backgroundRefreshes.delete(key), () => this.#backgroundRefreshes.delete(key));
    return refresh;
  }
  async #read(key, decode) {
    try {
      const path = this.#entryPath(key);
      const metadata = await stat(path);
      if (!metadata.isFile() || metadata.size > this.#maximumEntryBytes) return void 0;
      const record = JSON.parse(await readFile(path, "utf8"));
      if (!isRecord(record) || record.schemaVersion !== schemaVersion || !validStoredAt(record.storedAtMs)) return void 0;
      const value = decode(record.value);
      if (value === void 0 || byteLength(record) > this.#maximumEntryBytes) return void 0;
      return Object.freeze({ value, storedAtMs: record.storedAtMs });
    } catch {
      return void 0;
    }
  }
  async #write(key, value, storedAtMs) {
    if (this.#root === void 0) return;
    const temporary = resolve(this.#root, `.${key}.${randomUUID()}.partial`);
    try {
      await mkdir(this.#root, { recursive: true });
      const encoded = JSON.stringify({ schemaVersion, storedAtMs, value });
      if (Buffer.byteLength(encoded, "utf8") > this.#maximumEntryBytes) {
        this.#warn("cache_write_skipped_entry_too_large");
        return;
      }
      await writeFile(temporary, encoded, "utf8");
      await rename(temporary, this.#entryPath(key));
      await this.#enforceCapacity();
      this.#debug("cache_store_completed");
    } catch {
      this.#warn("cache_write_failed");
    } finally {
      await rm(temporary, { force: true }).catch(() => void 0);
    }
  }
  async #touch(key) {
    try {
      const now = new Date(this.#now());
      await utimes(this.#entryPath(key), now, now);
    } catch {
    }
  }
  async #enforceCapacity() {
    if (this.#root === void 0) return;
    const entries = await readdir(this.#root, { withFileTypes: true });
    const candidates = await Promise.all(entries.filter((entry) => entry.isFile() && cacheFilePattern.test(entry.name)).map(async (entry) => {
      const path = resolve(this.#root, entry.name);
      const metadata = await stat(path);
      return { path, size: metadata.size, accessedAtMs: metadata.mtimeMs };
    }));
    let total = candidates.reduce((sum, entry) => sum + entry.size, 0);
    let evicted = 0;
    for (const entry of candidates.sort((left, right) => left.accessedAtMs - right.accessedAtMs)) {
      if (total <= this.#maximumCacheBytes) break;
      await rm(entry.path, { force: true });
      total -= entry.size;
      evicted += 1;
    }
    if (evicted > 0) this.#debug(`cache_capacity_evicted count=${evicted}`);
  }
  #entryPath(key) {
    if (this.#root === void 0 || !/^[a-f0-9]{64}$/u.test(key)) throw new Error("Cache key is invalid.");
    return resolve(this.#root, `${key}.json`);
  }
  #debug(message) {
    try {
      this.#logger?.debug(message);
    } catch {
    }
  }
  #warn(message) {
    try {
      this.#logger?.warn(message);
    } catch {
    }
  }
};
function cacheKey(namespace, input) {
  return createHash("sha256").update(`${namespace}
${input}`, "utf8").digest("hex");
}
function positiveLimit(value) {
  if (!Number.isSafeInteger(value) || value <= 0) throw new Error("Cache limit is invalid.");
  return value;
}
function validStoredAt(value) {
  return Number.isSafeInteger(value) && value >= 0;
}
function isRecord(value) {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
function asText(value) {
  return typeof value === "string" ? value : void 0;
}
function byteLength(value) {
  try {
    return Buffer.byteLength(JSON.stringify(value), "utf8");
  } catch {
    return Number.POSITIVE_INFINITY;
  }
}

// src/content-limits.ts
var contentLimits2 = Object.freeze({
  "inlineBytes": 10485760,
  "novelBytes": 10485760,
  "novelMetadataBytes": 1048576,
  "rpcEnvelopeBytes": 65536,
  "catalogItems": 1e5,
  "mangaPages": 1e5,
  "labelCharacters": 4096,
  "metadataCharacters": 1048576,
  "idCharacters": 65536,
  "cursorCharacters": 65536,
  "resourceTokenCharacters": 262144,
  "upstreamUrlCharacters": 65536,
  "urlCharacters": 266240,
  "httpHeaderBytes": 294912,
  "headerValueCharacters": 65536,
  "imageBytes": 52428800,
  "coverBytes": 52428800,
  "hlsBytes": 10485760,
  "sourceHtmlBytes": 67108864,
  "cacheEntryBytes": 67108864,
  "cacheTotalBytes": 1073741824,
  "sourceDecodePixels": 1e8,
  "novelAttemptSeconds": 90,
  "contentTimeoutSeconds": 300,
  "readerWaitSeconds": 330,
  "localFileBytes": 2147483648,
  "localExpandedBytes": 17179869184,
  "localEntries": 2e5,
  "epubContainerBytes": 67108864,
  "epubXhtmlBytes": 134217728,
  "epubMetadataBytes": 16777216,
  "epubResourceBytes": 104857600,
  "epubBlocks": 1e6,
  "epubDepth": 512,
  "epubNodes": 2e6,
  "epubTableRows": 1e5,
  "epubTableColumns": 1e4,
  "shelfItems": 1e4,
  "pluginArtifactBytes": 268435456,
  "pluginBatchBytes": 2147483648,
  "pluginArchiveBytes": 268435456,
  "pluginArchiveEntryBytes": 268435456,
  "pluginArchiveExpandedBytes": 536870912,
  "pluginArchiveEntries": 1e5
});

// src/index.mts
var base = "https://www.i275.com";
var appHeaders = { Accept: "application/json,text/plain,*/*", Referer: `${base}/` };
var coverHeaders = { Accept: "image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8", Referer: `${base}/` };
var audioHeaders = { Accept: "*/*", Origin: base, Referer: `${base}/` };
var categories = Object.freeze([["extract", "热门提取", "extract"], ["play", "热门播放", "play"]]);
var homeSections = categories;
var playbackCacheTtlMs = 10 * 60 * 1e3;
var playbackExpirySafetyMs = 5 * 1e3;
var chapterPageConcurrency = 6;
var chapterPageSize = 2e3;
var rankingCacheTtlMs = 5 * 60 * 1e3;
var chapterCachePolicy = Object.freeze({
  namespace: "audio-chapters-v3",
  staleAfterMs: 24 * 60 * 60 * 1e3,
  serveStaleWhileRevalidate: true,
  allowStaleOnError: true
});
var refreshChapterCachePolicy = {
  ...chapterCachePolicy,
  staleAfterMs: -1,
  serveStaleWhileRevalidate: false,
  allowStaleOnError: false
};
var context;
var chapterCache;
var albumPlayback = /* @__PURE__ */ new Map();
var chapterLoads = /* @__PURE__ */ new Map();
var rankingSnapshots = /* @__PURE__ */ new Map();
var rankingLoads = /* @__PURE__ */ new Map();
var metadataById = /* @__PURE__ */ new Map();
async function activate(next) {
  context = next;
  chapterCache = new PluginCache(next.cacheDir, { logger: next.log });
  albumPlayback.clear();
  chapterLoads.clear();
  rankingSnapshots.clear();
  rankingLoads.clear();
  metadataById.clear();
  next.log.info("source_activated");
}
async function search(request) {
  if (request.cursor !== null) throw new Error("Search cursor is unsupported.");
  if (request.query.trim() === "") return frozen({ items: [], nextCursor: null, totalCount: 0 });
  const data = await fetchJson(`${base}/tingyou-app/search?keyword=${encodeURIComponent(request.query.trim())}&page=1&client=h5`);
  const values = records(object(data.data).items).sort((left, right) => Number(Boolean(right.album_id)) - Number(Boolean(left.album_id)));
  rememberMetadata(values);
  return frozen({ items: values.slice(0, clamp(request.pageSize)).map((value) => summary(value)), nextCursor: null, totalCount: values.length });
}
async function searchSuggestions(_request) {
  return frozen({ items: [], nextCursor: null });
}
async function discover(request) {
  if (request.target === null) {
    if (request.cursor !== null || request.collectionId !== null) throw new Error("Initial discovery request is invalid.");
    return rootDocument(request.pageSize);
  }
  if (request.target === "category:popular" || request.target.startsWith("home:")) {
    const entry = homeSections.find(([key]) => request.target === "home:" + key || key === "extract" && request.target === "category:popular");
    if (entry === void 0) throw new Error("Discovery target is invalid.");
    const prefix = request.target + ":offset:";
    const raw = request.cursor?.startsWith(prefix) ? request.cursor.slice(prefix.length) : "";
    const offset = request.cursor === null ? 0 : /^\d+$/u.test(raw) ? Number(raw) : NaN;
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > 1e4) throw new Error("Discovery cursor is invalid.");
    const values2 = await loadRanking(entry[2]);
    return homePage(entry, request.target, values2, offset, clamp(request.pageSize), request.collectionId);
  }
  const category = categories.find(([id2]) => request.target === `category:${id2}`);
  if (category === void 0) throw new Error("Discovery target is invalid.");
  const page = pageFromCursor(request.cursor, request.target);
  const [id, label, upstreamCategory] = category;
  const values = (await loadRanking(upstreamCategory)).slice((page - 1) * clamp(request.pageSize));
  const collectionId = `audio:${id}`;
  const items = values.slice(0, clamp(request.pageSize)).map((value) => frozen({ content: summary(value), rank: null, metric: null, recommendation: null }));
  const continuation = values.length > clamp(request.pageSize) && page < 50 ? frozen({ target: request.target, cursor: `${request.target}:${page + 1}` }) : null;
  if (request.collectionId !== null) {
    if (request.collectionId !== collectionId) throw new Error("Discovery collection is invalid.");
    return frozen({ kind: "append", collectionId, items, continuation });
  }
  return frozen({ kind: "document", document: { components: [section(collectionId, label, items, continuation)] } });
}
async function getDetail(request) {
  const id = contentId(request.id);
  const remembered = metadataById.get(id);
  if (remembered !== void 0) return detail(summary(remembered, id));
  for (const snapshot of rankingSnapshots.values()) {
    const match = snapshot.values.find((item) => String(item.album_id) === id || text(item.book_id) === id || text(item.id) === id);
    if (match !== void 0) return detail(summary(match, id));
  }
  const tracks = await chapterPage(id, 1, 1);
  const first = tracks.list[0];
  if (first === void 0 || text(first.album_name) === "") throw new Error("Album details are unavailable.");
  const fallback = { id, album_id: id, title: first.album_name, cover_url: first.cover_url, count: tracks.count };
  let value = fallback;
  if (first !== void 0 && text(first.album_name) !== "") {
    try {
      const search2 = await fetchJson(`${base}/tingyou-app/search?keyword=${encodeURIComponent(text(first.album_name))}&page=1&client=h5`);
      const searchItems = records(object(search2.data).items);
      const match = searchItems.find((item) => String(item.album_id) === id || text(item.book_id) === id || text(item.id) === id);
      if (match !== void 0) value = match;
      rememberMetadata(searchItems);
    } catch {
    }
  }
  return detail(summary(value, id));
}
async function getChapters(request) {
  return readChapters(contentId(request.id), request.refresh === true);
}
function readChapters(id, refresh) {
  return requireChapterCache().getOrFetchJson(
    id,
    refresh ? refreshChapterCachePolicy : chapterCachePolicy,
    async () => ({ value: await loadChapters(id), storedAtMs: Date.now() }),
    decodeChapters
  );
}
function loadChapters(id) {
  const existing = chapterLoads.get(id);
  if (existing !== void 0) return existing;
  const pending = fetchChapters(id).finally(() => {
    if (chapterLoads.get(id) === pending) chapterLoads.delete(id);
  });
  chapterLoads.set(id, pending);
  return pending;
}
async function fetchChapters(id) {
  const ctx = requireContext();
  const first = await chapterPage(id, 1);
  const total = Math.min(positive(first.count, first.list.length), contentLimits2.catalogItems);
  const pageCount = Math.ceil(total / chapterPageSize);
  const pages = [first, ...await chapterPages(id, pageCount)];
  const items = [];
  const tracks = /* @__PURE__ */ new Map();
  const seen = /* @__PURE__ */ new Set();
  for (const value of pages.flatMap((page) => page.list).slice(0, contentLimits2.catalogItems)) {
    const item = chapter(id, value, items.length);
    if (seen.has(item.id)) continue;
    seen.add(item.id);
    items.push(item);
    const audioUrl = [value.audio_url, value.audio_url2].map(nullable).map(imageUrl).find((url) => url !== null);
    if (!item.isLocked && audioUrl != null) tracks.set(item.id, { url: audioUrl, expiresAt: urlExpiresAt(audioUrl) });
  }
  if (context === ctx) {
    albumPlayback.delete(id);
    albumPlayback.set(id, { loadedAt: Date.now(), tracks });
    if (albumPlayback.size > 16) {
      const oldest = albumPlayback.keys().next().value;
      if (oldest !== void 0) albumPlayback.delete(oldest);
    }
  }
  const groups = items.length === 0 ? [] : [frozen({ id: `group:${id}:default`, title: "节目", order: 0, episodes: items })];
  return frozen({ items, groups });
}
function decodeChapters(value) {
  if (!isObject(value) || !Array.isArray(value.items) || !Array.isArray(value.groups)) return void 0;
  if (!value.items.every(isObject) || !value.groups.every(isObject)) return void 0;
  return value;
}
async function chapterPages(id, pageCount) {
  const pages = [];
  for (let start = 2; start <= pageCount; start += chapterPageConcurrency) {
    const batch = await Promise.all(
      Array.from({ length: Math.min(chapterPageConcurrency, pageCount - start + 1) }, (_, offset) => chapterPage(id, start + offset))
    );
    pages.push(...batch);
  }
  return pages;
}
async function getContent(request) {
  const ctx = requireContext();
  const id = contentId(request.id);
  chapterIdFrom(request.chapterId, id);
  const snapshot = albumPlayback.get(id);
  const cached = snapshot?.tracks.get(request.chapterId);
  if (snapshot === void 0 || Date.now() - snapshot.loadedAt >= playbackCacheTtlMs || cached?.expiresAt != null && cached.expiresAt <= Date.now() + playbackExpirySafetyMs) {
    await loadChapters(id);
  }
  const playback = albumPlayback.get(id)?.tracks.get(request.chapterId);
  if (playback === void 0) {
    ctx.errors.raise({ code: "source_media_resolution_failed", message: "目录未提供可播放的音频地址。" });
    throw new Error("Audio address is unavailable.");
  }
  const { url, expiresAt } = playback;
  return frozen({
    chapterId: request.chapterId,
    contentKind: "audio",
    title: null,
    updatedAt: null,
    text: null,
    pages: [],
    media: {
      url: ctx.resource.proxy({ kind: "audio", url, headers: audioHeaders }),
      resourceType: "audio",
      resourcePolicy: expiresAt === null ? "sessionOnly" : "refreshable",
      expiresAt: expiresAt === null ? null : new Date(expiresAt).toISOString(),
      mimeType: mime(url),
      headers: audioHeaders
    }
  });
}
function urlExpiresAt(value) {
  try {
    const parsed = new URL(value);
    for (const key of ["expiresAt", "expireAt", "expires", "expireTime", "expiration", "e"]) {
      const result = timestamp(parsed.searchParams.get(key));
      if (result !== null) return result;
    }
    const authKey = parsed.searchParams.get("auth_key");
    const embedded = authKey?.split("-")[1];
    return timestamp(embedded);
  } catch {
    return null;
  }
}
function timestamp(value) {
  if (value === null || value === void 0 || value === "") return null;
  const numeric = typeof value === "number" ? value : Number(value);
  if (Number.isFinite(numeric) && numeric > 0) {
    const milliseconds = numeric < 1e11 ? numeric * 1e3 : numeric;
    return milliseconds;
  }
  const parsed = Date.parse(String(value));
  return Number.isFinite(parsed) ? parsed : null;
}
async function fetchJson(url) {
  const response = await requireContext().http.fetch(url, { headers: appHeaders });
  if (!response.ok) throw new Error("Source request failed.");
  const value = await response.json();
  if (!isObject(value)) throw new Error("Source response is invalid.");
  return value;
}
async function chapterPage(id, page, pageSize = chapterPageSize) {
  const data = await fetchJson(`${base}/api/albums/${encodeURIComponent(id)}/tracks?user_id=-1&page=${page}&page_size=${pageSize}`);
  const value = object(data);
  return { count: number(value.total) || records(value.data).length, list: records(value.data) };
}
async function rootDocument(pageSize) {
  const components = [];
  const rankings = await Promise.all(homeSections.map((entry) => loadRanking(entry[2])));
  for (const [index, entry] of homeSections.entries()) {
    const values = rankings[index] ?? [];
    if (values.length === 0) continue;
    const result = homePage(entry, "home:" + entry[0], values, 0, Math.min(clamp(pageSize), 4), null);
    if (result.kind === "document") components.push(...result.document.components);
  }
  components.push({ type: "section", id: "audio-categories", title: "听书分类", subtitle: "按题材选择想听的内容", icon: "explore", children: [{ type: "categoryCollection", id: "audio-categories-list", layout: "chips", categories: categories.map(([id, title]) => ({ id, title, target: `category:${id}`, count: null, url: null, icon: "audio" })) }] });
  return frozen({ kind: "document", document: { components } });
}
async function loadRanking(type) {
  const cached = rankingSnapshots.get(type);
  if (cached !== void 0 && cached.expiresAt > Date.now()) return cached.values;
  const pending = rankingLoads.get(type);
  if (pending !== void 0) return pending;
  const task = fetchJson(`${base}/tingyou-app/rank?type=${encodeURIComponent(type)}&limit=50`).then((data) => records(object(data.data).items).sort((left, right) => Number(Boolean(right.album_id)) - Number(Boolean(left.album_id)))).then((values) => {
    rankingSnapshots.set(type, { expiresAt: Date.now() + rankingCacheTtlMs, values });
    return values;
  });
  rankingLoads.set(type, task);
  try {
    return await task;
  } finally {
    if (rankingLoads.get(type) === task) rankingLoads.delete(type);
  }
}
function homePage(entry, target, values, offset, size, collectionId) {
  const id = "audio:" + entry[2];
  if (collectionId !== null && collectionId !== id) throw new Error("Discovery collection is invalid.");
  const items = values.slice(offset, offset + size).map((value) => ({ content: summary(value), rank: null, metric: null, recommendation: null }));
  const next = offset + items.length;
  const continuation = next < values.length ? { target, cursor: target + ":offset:" + next } : null;
  if (collectionId !== null) return { kind: "append", collectionId, items, continuation };
  return { kind: "document", document: { components: [section(id, entry[1], items, continuation, "coverGrid")] } };
}
function section(id, title, items, continuation, layout = "coverGrid", icon = "audio", subtitle = null) {
  return { type: "section", id: `${id}:section`, title, subtitle, icon, children: [{ type: "contentCollection", id, layout, items, continuation }] };
}
function summary(value, idOverride) {
  rememberMetadata([value]);
  const albumId = number(value.album_id);
  const id = idOverride ?? (albumId > 0 ? String(albumId) : text(value.id) || text(value.bookId));
  if (id === "") throw new Error("Source item has no ID.");
  const count = number(value.count);
  const cover = imageUrl(nullable(value.cover_url) ?? nullable(value.bookImage) ?? nullable(value.image));
  const teller = nullable(value.teller);
  const title = text(value.title) || text(value.bookTitle) || "未命名音频";
  const author = teller ?? nullable(value.author) ?? nullable(value.bookAnchor);
  const bookId = text(value.book_id) || text(value.id) || id;
  const albumTarget = albumId > 0 ? String(albumId) : id;
  const attributes = sourceAttributes(value, teller);
  return frozen({ id: `audio:${id}`, title, contentKind: "audio", coverOrientation: "portrait", author, url: `${base}/book.html?id=${encodeURIComponent(albumTarget)}&bid=${encodeURIComponent(bookId)}&title=${encodeURIComponent(title)}&cover=${encodeURIComponent(cover ?? "")}&author=${encodeURIComponent(author ?? "")}&teller=${encodeURIComponent(teller ?? "")}&count=${count}`, coverUrl: cover === null ? null : requireContext().resource.proxy({ kind: "image", url: cover, headers: coverHeaders }), description: nullable(value.description) ?? nullable(value.bookDesc) ?? nullable(value.desc), language: "zh-CN", status: "unknown", access: "unknown", wordCount: null, chapterCount: count || null, publishedAt: null, updatedAt: null, latestChapter: count > 0 ? { id: null, title: `共${count}集`, url: null, updatedAt: null } : null, categories: nullable(value.cat) === null ? [] : [nullable(value.cat)], tags: [], attributes });
}
function sourceAttributes(value, teller) {
  const attributes = [];
  if (teller !== null) attributes.push({ key: "teller", label: "主播", value: teller });
  const source = nullable(value.source);
  if (source !== null) attributes.push({ key: "source", label: "来源", value: source });
  if (value.extracted === true) attributes.push({ key: "extracted", label: "站内资源", value: "已提取" });
  const userCount = number(value.user_count);
  if (userCount > 0) attributes.push({ key: "user_count", label: "提取人数", value: String(userCount) });
  const playCount = number(value.play_count);
  if (playCount > 0) attributes.push({ key: "play_count", label: "播放次数", value: String(playCount) });
  return attributes;
}
function rememberMetadata(values) {
  for (const value of values) {
    const albumId = number(value.album_id);
    if (albumId > 0) metadataById.set(String(albumId), value);
    const bookId = text(value.book_id) || text(value.id);
    if (bookId !== "") metadataById.set(bookId, value);
  }
}
function detail(item) {
  return frozen({ ...item, aliases: [], catalogUrl: item.url });
}
function chapter(bookId, value, order) {
  const id = text(value.id) || text(value.track_no);
  if (id === "") throw new Error("Source chapter has no ID.");
  const isLocked = number(value.price) > 0 || value.is_paid === true || value.is_locked === true;
  return frozen({
    id: `audio:${bookId}:${id}`,
    title: text(value.title) || `第${order + 1}集`,
    order,
    url: `${base}/book.html?id=${encodeURIComponent(bookId)}&track=${encodeURIComponent(id)}`,
    volumeTitle: null,
    wordCount: null,
    updatedAt: normalizeTimestamp(value.created_at),
    isLocked,
    attributes: []
  });
}
function contentId(id) {
  const match = /^audio:([^:]+)$/u.exec(id);
  if (match?.[1] === void 0) throw new Error("Content ID is invalid.");
  return match[1];
}
function chapterIdFrom(id, bookId) {
  const match = new RegExp(`^audio:${escape(bookId)}:([^:]+)$`, "u").exec(id);
  if (match?.[1] === void 0) throw new Error("Chapter ID is invalid.");
  return match[1];
}
function pageFromCursor(cursor, target) {
  if (cursor === null) return 1;
  const value = Number(new RegExp(`^${escape(target)}:(\\d+)$`, "u").exec(cursor)?.[1]);
  if (!Number.isSafeInteger(value) || value < 2 || value > 50) throw new Error("Discovery cursor is invalid.");
  return value;
}
function imageUrl(value) {
  if (value === null) return null;
  try {
    const url = new URL(value, base);
    return ["http:", "https:"].includes(url.protocol) && url.username === "" && url.password === "" ? url.toString() : null;
  } catch {
    return null;
  }
}
function mime(url) {
  return /\.m4a(?:$|\?)/iu.test(url) ? "audio/mp4" : /\.aac(?:$|\?)/iu.test(url) ? "audio/aac" : "audio/mpeg";
}
function clamp(value) {
  return Math.max(1, Math.min(100, Math.floor(value)));
}
function positive(value, fallback) {
  return Number.isSafeInteger(value) && value > 0 ? value : fallback;
}
function object(value) {
  return isObject(value) ? value : {};
}
function records(value) {
  return Array.isArray(value) ? value.filter(isObject) : [];
}
function text(value) {
  return typeof value === "string" ? value.trim() : typeof value === "number" ? String(value) : "";
}
function nullable(value) {
  const result = text(value);
  return result === "" ? null : result;
}
function number(value) {
  const result = Number(value);
  return Number.isFinite(result) && result >= 0 ? result : 0;
}
function normalizeTimestamp(value) {
  const raw = text(value);
  if (raw === "") return null;
  const candidate = /(?:Z|[+-]\d{2}:?\d{2})$/u.test(raw) ? raw : `${raw}Z`;
  const parsed = Date.parse(candidate);
  return Number.isNaN(parsed) ? null : new Date(parsed).toISOString();
}
function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}
function frozen(value) {
  return Object.freeze(value);
}
function escape(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/gu, "\\$&");
}
function requireContext() {
  if (context === void 0) throw new Error("Source is not activated.");
  return context;
}
function requireChapterCache() {
  if (chapterCache === void 0) throw new Error("Source is not activated.");
  return chapterCache;
}
export {
  activate,
  discover,
  getChapters,
  getContent,
  getDetail,
  search,
  searchSuggestions
};
