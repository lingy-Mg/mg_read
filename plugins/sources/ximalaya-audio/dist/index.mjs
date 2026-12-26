import { createRequire as __mgreadCreateRequire } from 'node:module'; const require = __mgreadCreateRequire(import.meta.url);

// src/audio-policy.mts
function audioFlag(value) {
  if (value === true || value === 1 || value === "1" || value === "true") return true;
  if (value === false || value === 0 || value === "0" || value === "false") return false;
  return void 0;
}
function audioFailure(status, ret = 0) {
  if (status === 401 || ret === 401) return "账号授权已失效";
  if (status === 403 || ret === 5 || ret === 403 || ret === 726) return "需要有权限的账号才能播放";
  if (ret === 924) return "该内容已下架";
  return "音频授权失败";
}
function audioMatches(r, track, album) {
  if (!/^[1-9][0-9]{0,18}$/.test(track) || !/^[1-9][0-9]{0,18}$/.test(album)) return false;
  const ids = [r.trackId, r.track_id];
  let hasId = false;
  for (const id of ids) {
    if (id != null) {
      hasId = true;
      if (!sameId(id, track)) return false;
    }
  }
  if (!hasId && !sameId(r.id, track)) return false;
  const albums2 = [r.albumId, r.album_id];
  let hasAlbum = false;
  for (const id of albums2) {
    if (id != null) {
      hasAlbum = true;
      if (!sameId(id, album)) return false;
    }
  }
  return hasAlbum;
}
function sameId(value, id) {
  return value === id || Number.isSafeInteger(value) && String(value) === id;
}
function audioAccess(r) {
  const previews = [r.isPreview, r.is_preview, r.isTrial, r.is_trial, r.isSample, r.is_sample];
  for (const flag of previews) {
    if (flag != null && audioFlag(flag) !== false) return "denied";
  }
  const pairs = [[r.isPaid, r.is_paid], [r.isAuthorized, r.is_authorized], [r.isFree, r.is_free]];
  for (const pair of pairs) {
    let value;
    for (const flag of pair) {
      if (flag == null) continue;
      const parsed = audioFlag(flag);
      if (parsed === void 0 || value !== void 0 && value !== parsed) return "denied";
      value = parsed;
    }
  }
  const paid = audioFlag(r.isPaid ?? r.is_paid);
  const authorized = audioFlag(r.isAuthorized ?? r.is_authorized);
  const free = audioFlag(r.isFree ?? r.is_free);
  if (authorized === true || free === true || paid === false && authorized !== false && free !== false) return "full";
  return "quota";
}

// src/api.mts
var web = "https://www.ximalaya.com/";
var mobile = "https://mobile.ximalaya.com/mobile/";
var headers = { Referer: web };
var context;
async function activate(ctx) {
  context = ctx;
}
function row(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("喜马拉雅响应格式异常");
  return value;
}
function rows(value) {
  if (!Array.isArray(value)) throw new Error("喜马拉雅列表缺失");
  return value.map(row);
}
function text(value) {
  return typeof value === "string" ? value.trim() || null : null;
}
function nativeId(value) {
  if (typeof value === "number" && !Number.isSafeInteger(value)) return null;
  if (typeof value !== "number" && typeof value !== "string") return null;
  return /^[1-9]\d{0,18}$/u.test(String(value)) ? String(value) : null;
}
function count(value) {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : null;
}
function date(value) {
  const ms = count(value);
  return ms !== null && ms > 0 && ms <= 864e13 ? new Date(ms).toISOString() : null;
}
function blocked(message) {
  return context.errors.raise({ code: "source_access_blocked", message });
}
async function request(endpoint, params) {
  const url = new URL(endpoint);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, String(value));
  const response = await context.http.fetch(url.href, { headers: { ...headers, Accept: "application/json" } });
  const isTrack = endpoint.startsWith(mobile + "track/");
  if (isTrack && (response.status === 401 || response.status === 403)) blocked(audioFailure(response.status));
  if (response.status === 401 || response.status === 403 || response.status === 429) {
    blocked("喜马拉雅暂时限制了访问，请稍后重试。");
  }
  if (!response.ok) throw new Error("喜马拉雅请求失败");
  const result = row(await response.json());
  if (isTrack && typeof result.ret === "number" && result.ret !== 0) {
    const message = audioFailure(response.status, result.ret);
    if ([401, 403, 5, 726, 924].includes(result.ret)) blocked(message);
    return context.errors.raise({ code: "source_media_resolution_failed", message });
  }
  const isMobile = endpoint.startsWith(mobile);
  if (result.ret !== (isMobile ? 0 : 200)) throw new Error("喜马拉雅未返回有效数据");
  return isMobile ? result : row(result.data);
}
function resourceUrl(value) {
  const raw = text(value);
  if (!raw || !URL.canParse(raw, "https://imagev2.xmcdn.com/")) return null;
  const url = new URL(raw, "https://imagev2.xmcdn.com/");
  if (!["http:", "https:"].includes(url.protocol) || url.username || url.password || url.port || url.hash) return null;
  url.protocol = "https:";
  return url;
}
var cdnPath = /^\/(?:storages|group\d+)\/.+/u;
function cover(value) {
  const url = resourceUrl(value);
  if (!url || !/^(?:image(?:v?\d+)?|fdfs)\.xmcdn\.com$/u.test(url.hostname) || !cdnPath.test(url.pathname)) return null;
  if (!/\.(?:jpe?g|png|webp|gif)(?:!.*)?$/iu.test(url.pathname)) return null;
  return context.resource.proxy({ kind: "image", url: url.href, headers });
}
function audio(track, id) {
  for (const value of [track.playUrl64, track.playUrl32]) {
    if (typeof value !== "string" || /[\u0000-\u0020#]|_preview_/iu.test(value)) continue;
    const url = resourceUrl(value);
    if (!url) continue;
    const redirect = url.hostname === "mobile.ximalaya.com" && [0, 1].some((quality) => url.pathname === "/mobile/redirect/free/play/" + id + "/" + quality);
    const cdn = url.hostname.endsWith(".xmcdn.com") && !url.hostname.startsWith("image") && cdnPath.test(url.pathname) && /\.(?:mp3|m4a|aac)$/iu.test(url.pathname);
    if (!cdn && !redirect) continue;
    return {
      url: context.resource.proxy({ kind: "audio", url: url.href, headers }),
      resourceType: "audio",
      resourcePolicy: "sessionOnly",
      headers,
      expiresAt: null,
      mimeType: redirect ? null : /\.mp3$/iu.test(url.pathname) ? "audio/mpeg" : /\.m4a$/iu.test(url.pathname) ? "audio/mp4" : "audio/aac"
    };
  }
  return context.errors.raise({ code: "source_media_resolution_failed", message: "该单集暂时没有可用的公开音频。" });
}

// src/albums.mts
function albumId(id) {
  const value = /^album:([1-9]\d{0,18})$/u.exec(id)?.[1];
  if (!value) throw new Error("专辑 ID 无效");
  return value;
}
function trackId(album, track) {
  return "album:" + album + ":track:" + track;
}
function trackPage(id) {
  return web + "sound/" + id;
}
function summary(item, id) {
  const title = text(item.albumTitle) ?? text(item.title);
  if (!title) throw new Error("专辑缺少标题");
  const paid = item.isPaid ?? item.is_paid;
  const state = item.serialState ?? item.is_finished ?? item.isFinished;
  const category = text(item.category_title ?? item.categoryTitle);
  const tags = text(item.tags ?? item.tagStr)?.split(/[,，]/u).map((t) => t.trim()).filter(Boolean) ?? [];
  const latest = text(item.lastUptrackTitle ?? item.lastUpdateTrack);
  const lastId = nativeId(item.lastUptrackId);
  const url = web + "album/" + id;
  return {
    id: "album:" + id,
    title,
    url,
    contentKind: "audio",
    coverOrientation: "square",
    author: text(item.nickname ?? item.anchorName ?? item.albumUserNickName),
    coverUrl: cover(item.coverLarge ?? item.coverMiddle ?? item.cover_path ?? item.albumCoverPath ?? item.cover),
    description: text(item.intro) ?? text(item.shortIntro) ?? text(item.description),
    language: null,
    status: state === 2 ? "completed" : state === 1 ? "ongoing" : "unknown",
    access: paid === false ? "free" : paid === true ? "paid" : "unknown",
    chapterCount: count(item.tracks ?? item.albumTrackCount ?? item.trackCount),
    wordCount: null,
    publishedAt: date(item.createdAt ?? item.created_at),
    updatedAt: date(item.lastUptrackAt ?? item.updatedAt ?? item.updated_at),
    latestChapter: latest ? {
      id: lastId ? trackId(id, lastId) : null,
      title: latest,
      url: lastId ? trackPage(lastId) : null,
      updatedAt: date(item.lastUptrackAt)
    } : null,
    categories: category ? [category] : [],
    tags: [...new Set(tags)].slice(0, 64),
    attributes: []
  };
}
function albums(items) {
  const seen = /* @__PURE__ */ new Set();
  return items.flatMap((item, index) => {
    const id = nativeId(item.albumId ?? item.id);
    if (!id || seen.has(id) || item.isDeleted || item.isNoCopyright || !(text(item.title) ?? text(item.albumTitle))) return [];
    seen.add(id);
    return [{ content: summary(item, id), index }];
  });
}
async function albumInfo(id) {
  const item = await request(mobile + "v1/album/info", { albumId: id, device: "android" });
  if (nativeId(item.albumId) !== id) throw new Error("专辑信息不匹配");
  if (item.isNoCopyright === true || item.isDeleted === true) blocked("该专辑已下架或暂无版权。");
  return item;
}
async function getDetail({ id }) {
  const key = albumId(id);
  const album = summary(await albumInfo(key), key);
  return { ...album, aliases: [], catalogUrl: album.url };
}
function offset(cursor, target) {
  if (cursor === null) return 0;
  const value = cursor.startsWith(target + ":") ? nativeId(cursor.slice(target.length + 1)) : null;
  if (value === null || !Number.isSafeInteger(Number(value))) throw new Error("分页游标无效");
  return Number(value);
}
var pageLength = 20;
async function search({ query, cursor, pageSize: pageSize2 }) {
  const kw = query.trim();
  const empty = { items: [], nextCursor: null, totalCount: 0 };
  if (!kw) return empty;
  const link = /^https?:\/\/(?:www\.|m\.)?ximalaya\.com\/album\/([1-9]\d{0,18})\/?(?:[?#].*)?$/iu.exec(kw);
  if (link?.[1]) {
    if (cursor !== null) return empty;
    const id = link[1];
    return { items: [summary(await albumInfo(id), id)], nextCursor: null, totalCount: 1 };
  }
  const start = offset(cursor, "search");
  const page = Math.floor(start / pageLength) + 1;
  const data = await request(web + "revision/search", {
    kw,
    core: "album",
    page,
    rows: pageLength,
    device: "iPhone",
    condition: "relation",
    spellchecker: true
  });
  const result = row(row(data.result).response);
  if (result.start !== (page - 1) * pageLength || result.pageSize !== void 0 && result.pageSize !== pageLength) {
    throw new Error("搜索页码不匹配");
  }
  const totalCount = count(result.numFound);
  const docs = rows(result.docs);
  const from = start % pageLength;
  const batch = docs.slice(from, from + pageSize2);
  const more = docs.length > 0 && totalCount !== null && page * pageLength < totalCount;
  const next = from + batch.length < docs.length ? start + batch.length : more ? page * pageLength : null;
  return { items: albums(batch).map((item) => item.content), nextCursor: next === null ? null : "search:" + next, totalCount };
}
async function searchSuggestions({ cursor, pageSize: pageSize2 }) {
  if (cursor !== null) return { items: [], nextCursor: null };
  const { hots } = await request(web + "revision/search/hotWord", {});
  const terms = Array.isArray(hots) ? hots.map(text).filter((t) => t !== null) : [];
  return { items: [...new Set(terms)].slice(0, pageSize2).map((query) => ({ query, metric: null })), nextCursor: null };
}

// src/discovery.mts
var ranking = "https://pc.ximalaya.com/simple-revision-for-pc/rank/v4/";
var sorts = ["综合", "最近更新", "最多播放"];
async function categories() {
  const data = await request(web + "revision/category/v2/allCategory", {});
  const seen = /* @__PURE__ */ new Set();
  return rows(data.categories).filter((c) => !c.parentId && c.isDisplay !== false).sort((a, b) => (count(a.orderNum) ?? 0) - (count(b.orderNum) ?? 0)).flatMap((c) => {
    const id = nativeId(c.id);
    const title = text(c.title);
    if (!id || !title || seen.has(id)) return [];
    seen.add(id);
    return [{ id, title, target: "category:" + id + ":1", count: null, icon: "audio", url: null }];
  });
}
async function chart(id) {
  const data = await request(ranking + "element", { rankingId: id });
  const block = rows(data.rankList).find((r) => r.contentType === 2 && nativeId(r.rankId) === id);
  if (!block) throw new Error("专辑榜单不存在");
  return { title: text(block.title), list: rows(block.albums) };
}
async function rankings() {
  const data = await request(ranking + "rankTabs", { sceneId: 1 });
  const group = rows(data.tabLists).find((t) => t.id === 1);
  const ranks = rows(group?.tabWraps).slice(0, 4).flatMap((t) => {
    const id = nativeId(t.rankingId);
    const title = text(t.name);
    return id && title ? [{ id, title, target: "rank:" + id, count: null, icon: "ranking", url: null }] : [];
  });
  if (!ranks[0]) throw new Error("全站榜单暂不可用");
  return { ranks, first: await chart(ranks[0].id) };
}
async function categoryPage(id, sort, start) {
  const page = Math.floor(start / pageLength) + 1;
  const data = await request(web + "revision/category/v2/albums", {
    categoryId: id,
    pageNum: page,
    pageSize: pageLength,
    sort
  });
  const total = count(data.total);
  const list = rows(data.albums);
  if (data.pageNum !== page || data.pageSize !== pageLength || total === null || list.length > pageLength) {
    throw new Error("分类页码不匹配");
  }
  return { list, more: list.length > 0 && page * pageLength < total };
}
function entries(list, rankStart) {
  return albums(list).map(({ content, index }) => ({
    content,
    rank: rankStart === void 0 ? null : rankStart + index,
    metric: null,
    recommendation: null
  }));
}
function section(id, title, icon, child) {
  return { type: "section", id, title, icon, subtitle: null, children: [child] };
}
function document(components) {
  return { kind: "document", document: { components } };
}
async function home(pageSize2) {
  const [charts, channels] = await Promise.allSettled([rankings(), categories()]);
  const components = [{
    type: "searchInput",
    id: "search",
    label: "搜索专辑",
    placeholder: "输入关键词或粘贴喜马拉雅专辑链接",
    submitLabel: "搜索"
  }];
  if (charts.status === "fulfilled") {
    const { ranks, first } = charts.value;
    const free = first.list.filter((item) => item.isPaid === false);
    const picks = free.length ? free : first.list;
    const items = entries(picks.slice(0, Math.min(pageSize2, 10)));
    if (items.length) {
      components.push(section(
        "picks",
        (first.title ?? "全站榜单") + (free.length ? " · 免费专辑" : ""),
        "hot",
        { type: "contentCollection", id: "featured", layout: "shelf", items, continuation: null }
      ));
    }
    components.push(section(
      "charts",
      "全站榜单",
      "ranking",
      { type: "categoryCollection", id: "ranks", layout: "chips", categories: ranks }
    ));
  }
  if (channels.status === "fulfilled" && channels.value.length) {
    components.push(section(
      "categories",
      "专辑分类",
      "category",
      { type: "categoryCollection", id: "channels", layout: "grid", categories: channels.value }
    ));
  }
  if (components.length === 1) throw new Error("喜马拉雅榜单与分类暂不可用");
  return document(components);
}
async function discover({ target, cursor, collectionId, pageSize: pageSize2 }) {
  if (cursor === null !== (collectionId === null)) throw new Error("发现分页参数不完整");
  if (target === null && cursor === null) return home(pageSize2);
  if (!target) throw new Error("发现目标无效");
  const id = "albums:" + target;
  if (collectionId !== null && collectionId !== id) throw new Error("发现列表不匹配");
  const start = offset(cursor, target);
  const category = /^category:([1-9]\d{0,18}):([123])$/u.exec(target);
  const rank = /^rank:([1-9]\d{0,18})$/u.exec(target);
  let list;
  let from;
  let more = false;
  const components = [];
  if (category) {
    const channel = category[1];
    const sort = category[2];
    const result = await categoryPage(channel, sort, start);
    list = result.list;
    more = result.more;
    from = start % pageLength;
    components.push({
      type: "tabs",
      id: "sort",
      selectedTabId: sort,
      tabs: sorts.map((label, i) => ({ id: String(i + 1), label, target: "category:" + channel + ":" + (i + 1) }))
    });
  } else if (rank) {
    list = (await chart(rank[1])).list;
    from = start;
  } else {
    throw new Error("发现目标无效");
  }
  const slice = list.slice(from, from + pageSize2);
  const items = entries(slice, rank ? start + 1 : void 0);
  const next = from + slice.length < list.length ? start + slice.length : more ? start - from + pageLength : null;
  const continuation = next === null ? null : { target, cursor: target + ":" + next };
  if (collectionId !== null) return { kind: "append", collectionId, items, continuation };
  components.push({ type: "contentCollection", id, layout: rank ? "ranking" : "coverGrid", items, continuation });
  return document(components);
}

// src/content-limits.ts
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

// src/tracks.mts
var pageSize = 200;
var groupSize = 1e3;
var deferredGroups = true;
function isPublicTrack(track) {
  if (audioFlag(track.isPublic) !== true || audioFlag(track.isNoCopyright) === true || audioAccess(track) === "denied") return false;
  const paid = audioFlag(track.isPaid ?? track.is_paid);
  return paid === false || paid === true && audioFlag(track.isFree ?? track.is_free) === true && audioFlag(track.isAuthorized ?? track.is_authorized) === true;
}
function episode(track, album, order) {
  const id = nativeId(track.trackId ?? track.track_id ?? track.id);
  const title = text(track.title);
  if (!id || !title || !audioMatches(track, id, album)) throw new Error("单集信息不匹配");
  return {
    id: trackId(album, id),
    order,
    title,
    url: trackPage(id),
    volumeTitle: null,
    wordCount: null,
    updatedAt: date(track.createdAt),
    isLocked: !isPublicTrack(track),
    attributes: []
  };
}
async function loadPage(album, isAsc, pageId) {
  const response = await request(mobile + "v1/album/track/v2", { albumId: album, pageId, pageSize, isAsc, device: "android" });
  const data = row(response.data);
  const total = count(data.totalCount);
  const tracks = rows(data.list);
  const start = (pageId - 1) * pageSize;
  if (data.pageId !== pageId || data.pageSize !== pageSize || total === null || total > contentLimits.catalogItems || tracks.length !== Math.min(pageSize, total - start)) {
    throw new Error("专辑目录不完整，请刷新后重试");
  }
  return { total, tracks };
}
async function getChapters({ id, groupId, supportsDeferredGroups }) {
  const album = albumId(id);
  const prefix = id + ":from:";
  const start = groupId === void 0 ? 0 : Number(nativeId(groupId.slice(prefix.length))) - 1;
  if (groupId !== void 0 && (!groupId.startsWith(prefix) || start < 0 || start >= contentLimits.catalogItems || start % groupSize !== 0)) throw new Error("专辑分组不存在");
  const info = await albumInfo(album);
  const isAsc = info.isRecordDesc !== true;
  const firstPage = start / pageSize + 1;
  const first = await loadPage(album, isAsc, firstPage);
  const total = first.total;
  if (total === 0 && groupId === void 0) return { items: [], groups: [] };
  if (start >= total) throw new Error("专辑分组不存在");
  const split = supportsDeferredGroups && total > 5e3;
  const length = split ? groupSize : total;
  const groups = Array.from({ length: Math.ceil(total / length) }, (_, order) => {
    const base = order * length;
    return {
      id: prefix + (base + 1),
      order,
      title: split ? "第 " + (base + 1) + "–" + Math.min(total, base + length) + " 集" : "节目"
    };
  });
  const current = groupId === void 0 ? groups[0] : groups.find((g) => g.id === groupId);
  if (!current) throw new Error("专辑分组不存在");
  const end = Math.min(total, start + length);
  const items = [];
  const seen = /* @__PURE__ */ new Set();
  const lastPage = Math.ceil(end / pageSize);
  for (let page = firstPage; page <= lastPage; page += 3) {
    const batch = await Promise.all(Array.from({ length: Math.min(3, lastPage - page + 1) }, (_, index) => page + index === firstPage ? first : loadPage(album, isAsc, page + index)));
    for (const result of batch) {
      if (result.total !== total) throw new Error("专辑目录已变化，请刷新");
      for (const track of result.tracks) {
        const item = episode(track, album, items.length);
        if (seen.has(item.id)) throw new Error("专辑目录包含重复单集");
        seen.add(item.id);
        items.push(item);
      }
    }
  }
  const loaded = { ...current, order: 0, episodes: items };
  return {
    items,
    groups: groupId ? [loaded] : groups.map((g) => g.order === 0 ? loaded : { ...g, deferred: true, episodes: [] })
  };
}
async function getContent({ id, chapterId }) {
  const album = albumId(id);
  const prefix = id + ":track:";
  const key = chapterId.startsWith(prefix) ? nativeId(chapterId.slice(prefix.length)) : null;
  if (!key) throw new Error("单集 ID 无效");
  const track = await request(mobile + "track/" + key, { device: "android" });
  if (!audioMatches(track, key, album)) throw new Error("单集与专辑不匹配");
  if (!isPublicTrack(track)) blocked("该单集未开放完整收听，请在喜马拉雅查看收听权限。");
  return {
    chapterId,
    contentKind: "audio",
    title: text(track.title),
    updatedAt: date(track.createdAt),
    text: null,
    pages: [],
    media: audio(track, key)
  };
}
export {
  activate,
  deferredGroups,
  discover,
  getChapters,
  getContent,
  getDetail,
  search,
  searchSuggestions
};
