/**
 * 听中国听书 Node 数据源。
 *
 * 职责：调用 www.i275.com 的搜索、排行和专辑目录接口，提供搜索、发现、详情、章节和播放。
 * 生命周期：activate 保存当前 Runtime 上下文；播放地址只在当前插件进程内按书籍/章节缓存。
 * IO：站点请求走 ctx.http，目录明确给出的音频地址通过 ctx.resource.proxy 输出。
 * 发现：首页封面比例不一，内容区使用按原图高度排布的封面网格。
 * 缓存：章节投影进入 Runtime 注入的持久化插件缓存，一天内直接命中；过期章节先返回旧目录并后台刷新。
 * 缓存：音频地址和可播放状态只在当前进程保留，重启或过期后从目录重新读取。
 */
import { PluginCache, type PluginCachePolicy } from '@mgread/plugin-cache';
import type { MgReadPluginContext } from '@mgread/source-api';
import { contentLimits } from './content-limits.js';

type Json = Record<string, unknown>;
type Context = MgReadPluginContext;

const base = 'https://www.i275.com';
const appHeaders = { Accept: 'application/json,text/plain,*/*', Referer: `${base}/` };
const coverHeaders = { Accept: 'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8', Referer: `${base}/` };
const audioHeaders = { Accept: '*/*', Origin: base, Referer: `${base}/` };
const categories = Object.freeze([['extract', '热门提取', 'extract'], ['play', '热门播放', 'play']] as const);
const homeSections = categories;
const playbackCacheTtlMs = 10 * 60 * 1000;
const playbackExpirySafetyMs = 5 * 1000;
const chapterPageConcurrency = 6;
const chapterPageSize = 2000;
const rankingCacheTtlMs = 5 * 60 * 1000;
const chapterCachePolicy = Object.freeze({
  namespace: 'audio-chapters-v3',
  staleAfterMs: 24 * 60 * 60 * 1000,
  serveStaleWhileRevalidate: true,
  allowStaleOnError: true,
} satisfies PluginCachePolicy);
const refreshChapterCachePolicy = {
  ...chapterCachePolicy,
  staleAfterMs: -1,
  serveStaleWhileRevalidate: false,
  allowStaleOnError: false,
};

type Playback = { url: string; expiresAt: number | null };
type AlbumPlayback = { loadedAt: number; tracks: Map<string, Playback> };
type ChapterResult = Readonly<{ items: readonly ReturnType<typeof chapter>[]; groups: readonly unknown[] }>;

let context: Context | undefined;
let chapterCache: PluginCache | undefined;
const albumPlayback = new Map<string, AlbumPlayback>();
const chapterLoads = new Map<string, Promise<ChapterResult>>();
const rankingSnapshots = new Map<string, { readonly expiresAt: number; readonly values: Json[] }>();
const rankingLoads = new Map<string, Promise<Json[]>>();
const metadataById = new Map<string, Json>();

export async function activate(next: Context): Promise<void> {
  context = next;
  chapterCache = new PluginCache(next.cacheDir, { logger: next.log });
  albumPlayback.clear();
  chapterLoads.clear();
  rankingSnapshots.clear();
  rankingLoads.clear();
  metadataById.clear();
  next.log.info('source_activated');
}

export async function search(request: { query: string; cursor: string | null; pageSize: number }) {
  if (request.cursor !== null) throw new Error('Search cursor is unsupported.');
  if (request.query.trim() === '') return frozen({ items: [], nextCursor: null, totalCount: 0 });
  const data = await fetchJson(`${base}/tingyou-app/search?keyword=${encodeURIComponent(request.query.trim())}&page=1&client=h5`);
  const values = records(object(data.data).items).sort((left, right) => Number(Boolean(right.album_id)) - Number(Boolean(left.album_id)));
  rememberMetadata(values);
  return frozen({ items: values.slice(0, clamp(request.pageSize)).map((value) => summary(value)), nextCursor: null, totalCount: values.length });
}

export async function searchSuggestions(_request: { cursor: string | null; pageSize: number }) { return frozen({ items: [], nextCursor: null }); }

export async function discover(request: { target: string | null; cursor: string | null; collectionId: string | null; pageSize: number }) {
  if (request.target === null) {
    if (request.cursor !== null || request.collectionId !== null) throw new Error('Initial discovery request is invalid.');
    return rootDocument(request.pageSize);
  }
  if (request.target === 'category:popular' || request.target.startsWith('home:')) {
    const entry = homeSections.find(([key]) => request.target === 'home:' + key || (key === 'extract' && request.target === 'category:popular'));
    if (entry === undefined) throw new Error('Discovery target is invalid.');
    const prefix = request.target + ':offset:';
    const raw = request.cursor?.startsWith(prefix) ? request.cursor.slice(prefix.length) : '';
    const offset = request.cursor === null ? 0 : /^\d+$/u.test(raw) ? Number(raw) : NaN;
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > 10000) throw new Error('Discovery cursor is invalid.');
    const values = await loadRanking(entry[2]);
    return homePage(entry, request.target, values, offset, clamp(request.pageSize), request.collectionId);
  }
  const category = categories.find(([id]) => request.target === `category:${id}`);
  if (category === undefined) throw new Error('Discovery target is invalid.');
  const page = pageFromCursor(request.cursor, request.target);
  const [id, label, upstreamCategory] = category;
  const values = (await loadRanking(upstreamCategory)).slice((page - 1) * clamp(request.pageSize));
  const collectionId = `audio:${id}`;
  const items = values.slice(0, clamp(request.pageSize)).map((value) => frozen({ content: summary(value), rank: null, metric: null, recommendation: null }));
  const continuation = values.length > clamp(request.pageSize) && page < 50 ? frozen({ target: request.target, cursor: `${request.target}:${page + 1}` }) : null;
  if (request.collectionId !== null) {
    if (request.collectionId !== collectionId) throw new Error('Discovery collection is invalid.');
    return frozen({ kind: 'append' as const, collectionId, items, continuation });
  }
  return frozen({ kind: 'document' as const, document: { components: [section(collectionId, label, items, continuation)] } });
}

export async function getDetail(request: { id: string }) {
  const id = contentId(request.id);
  const remembered = metadataById.get(id);
  if (remembered !== undefined) return detail(summary(remembered, id));
  for (const snapshot of rankingSnapshots.values()) {
    const match = snapshot.values.find((item) => String(item.album_id) === id || text(item.book_id) === id || text(item.id) === id);
    if (match !== undefined) return detail(summary(match, id));
  }
  const tracks = await chapterPage(id, 1, 1);
  const first = tracks.list[0];
  if (first === undefined || text(first.album_name) === '') throw new Error('Album details are unavailable.');
  const fallback = { id, album_id: id, title: first.album_name, cover_url: first.cover_url, count: tracks.count };
  let value: Json = fallback;
  if (first !== undefined && text(first.album_name) !== '') {
    try {
      const search = await fetchJson(`${base}/tingyou-app/search?keyword=${encodeURIComponent(text(first.album_name))}&page=1&client=h5`);
      const searchItems = records(object(search.data).items);
      const match = searchItems.find((item) => String(item.album_id) === id || text(item.book_id) === id || text(item.id) === id);
      if (match !== undefined) value = match;
      rememberMetadata(searchItems);
    } catch {
      // Keep the chapter-derived detail when metadata search is unavailable.
    }
  }
  return detail(summary(value, id));
}

export async function getChapters(request: { id: string; refresh?: boolean }) {
  return readChapters(contentId(request.id), request.refresh === true);
}

function readChapters(id: string, refresh: boolean): Promise<ChapterResult> {
  return requireChapterCache().getOrFetchJson(
    id,
    refresh ? refreshChapterCachePolicy : chapterCachePolicy,
    async () => ({ value: await loadChapters(id), storedAtMs: Date.now() }),
    decodeChapters,
  );
}

function loadChapters(id: string): Promise<ChapterResult> {
  const existing = chapterLoads.get(id);
  if (existing !== undefined) return existing;
  const pending = fetchChapters(id).finally(() => {
    if (chapterLoads.get(id) === pending) chapterLoads.delete(id);
  });
  chapterLoads.set(id, pending);
  return pending;
}

async function fetchChapters(id: string): Promise<ChapterResult> {
  const ctx = requireContext();
  const first = await chapterPage(id, 1);
  const total = Math.min(positive(first.count, first.list.length), contentLimits.catalogItems);
  const pageCount = Math.ceil(total / chapterPageSize);
  const pages = [first, ...(await chapterPages(id, pageCount))];
  const items: ReturnType<typeof chapter>[] = [];
  const tracks = new Map<string, Playback>();
  const seen = new Set<string>();
  for (const value of pages.flatMap(page => page.list).slice(0, contentLimits.catalogItems)) {
    const item = chapter(id, value, items.length);
    if (seen.has(item.id)) continue;
    seen.add(item.id);
    items.push(item);
    const audioUrl = [value.audio_url, value.audio_url2].map(nullable).map(imageUrl).find(url => url !== null);
    if (!item.isLocked && audioUrl != null) tracks.set(item.id, { url: audioUrl, expiresAt: urlExpiresAt(audioUrl) });
  }
  if (context === ctx) {
    albumPlayback.delete(id);
    albumPlayback.set(id, { loadedAt: Date.now(), tracks });
    if (albumPlayback.size > 16) {
      const oldest = albumPlayback.keys().next().value;
      if (oldest !== undefined) albumPlayback.delete(oldest);
    }
  }
  const groups = items.length === 0
    ? []
    : [frozen({ id: `group:${id}:default`, title: '节目', order: 0, episodes: items })];
  return frozen({ items, groups });
}

function decodeChapters(value: unknown): ChapterResult | undefined {
  if (!isObject(value) || !Array.isArray(value.items) || !Array.isArray(value.groups)) return undefined;
  if (!value.items.every(isObject) || !value.groups.every(isObject)) return undefined;
  return value as ChapterResult;
}

async function chapterPages(id: string, pageCount: number) {
  const pages = [] as Awaited<ReturnType<typeof chapterPage>>[];
  for (let start = 2; start <= pageCount; start += chapterPageConcurrency) {
    const batch = await Promise.all(
      Array.from({ length: Math.min(chapterPageConcurrency, pageCount - start + 1) }, (_, offset) => chapterPage(id, start + offset)),
    );
    pages.push(...batch);
  }
  return pages;
}

export async function getContent(request: { id: string; chapterId: string }) {
  const ctx = requireContext();
  const id = contentId(request.id);
  chapterIdFrom(request.chapterId, id);
  const snapshot = albumPlayback.get(id);
  const cached = snapshot?.tracks.get(request.chapterId);
  if (snapshot === undefined || Date.now() - snapshot.loadedAt >= playbackCacheTtlMs
      || (cached?.expiresAt != null && cached.expiresAt <= Date.now() + playbackExpirySafetyMs)) {
    await loadChapters(id);
  }
  const playback = albumPlayback.get(id)?.tracks.get(request.chapterId);
  if (playback === undefined) {
    ctx.errors.raise({ code: 'source_media_resolution_failed', message: '目录未提供可播放的音频地址。' });
    throw new Error('Audio address is unavailable.');
  }
  const { url, expiresAt } = playback;
  return frozen({
    chapterId: request.chapterId, contentKind: 'audio', title: null, updatedAt: null, text: null, pages: [],
    media: {
      url: ctx.resource.proxy({ kind: 'audio', url, headers: audioHeaders }),
      resourceType: 'audio',
      resourcePolicy: expiresAt === null ? 'sessionOnly' : 'refreshable',
      expiresAt: expiresAt === null ? null : new Date(expiresAt).toISOString(),
      mimeType: mime(url),
      headers: audioHeaders,
    },
  });
}

function urlExpiresAt(value: string): number | null {
  try {
    const parsed = new URL(value);
    for (const key of ['expiresAt', 'expireAt', 'expires', 'expireTime', 'expiration', 'e']) {
      const result = timestamp(parsed.searchParams.get(key));
      if (result !== null) return result;
    }
    const authKey = parsed.searchParams.get('auth_key');
    const embedded = authKey?.split('-')[1];
    return timestamp(embedded);
  } catch { return null; }
}

function timestamp(value: unknown): number | null {
  if (value === null || value === undefined || value === '') return null;
  const numeric = typeof value === 'number' ? value : Number(value);
  if (Number.isFinite(numeric) && numeric > 0) {
    const milliseconds = numeric < 100_000_000_000 ? numeric * 1000 : numeric;
    return milliseconds;
  }
  const parsed = Date.parse(String(value));
  return Number.isFinite(parsed) ? parsed : null;
}

async function fetchJson(url: string): Promise<Json> {
  const response = await requireContext().http.fetch(url, { headers: appHeaders });
  if (!response.ok) throw new Error('Source request failed.');
  const value: unknown = await response.json(); if (!isObject(value)) throw new Error('Source response is invalid.'); return value;
}
async function chapterPage(id: string, page: number, pageSize = chapterPageSize) {
  const data = await fetchJson(`${base}/api/albums/${encodeURIComponent(id)}/tracks?user_id=-1&page=${page}&page_size=${pageSize}`); const value = object(data);
  return { count: number(value.total) || records(value.data).length, list: records(value.data) };
}
async function rootDocument(pageSize: number) {
  const components: object[] = [];
  const rankings = await Promise.all(homeSections.map((entry) => loadRanking(entry[2])));
  for (const [index, entry] of homeSections.entries()) {
    const values = rankings[index] ?? [];
    if (values.length === 0) continue;
    const result = homePage(entry, 'home:' + entry[0], values, 0, Math.min(clamp(pageSize), 4), null);
    if (result.kind === 'document') components.push(...result.document.components);
  }
  components.push({ type: 'section', id: 'audio-categories', title: '听书分类', subtitle: '按题材选择想听的内容', icon: 'explore', children: [{ type: 'categoryCollection', id: 'audio-categories-list', layout: 'chips', categories: categories.map(([id, title]) => ({ id, title, target: `category:${id}`, count: null, url: null, icon: 'audio' })) }] });
  return frozen({ kind: 'document' as const, document: { components } });
}
async function loadRanking(type: string): Promise<Json[]> {
  const cached = rankingSnapshots.get(type);
  if (cached !== undefined && cached.expiresAt > Date.now()) return cached.values;
  const pending = rankingLoads.get(type);
  if (pending !== undefined) return pending;
  const task = fetchJson(`${base}/tingyou-app/rank?type=${encodeURIComponent(type)}&limit=50`)
    .then((data) => records(object(data.data).items).sort((left, right) => Number(Boolean(right.album_id)) - Number(Boolean(left.album_id))))
    .then((values) => { rankingSnapshots.set(type, { expiresAt: Date.now() + rankingCacheTtlMs, values }); return values; });
  rankingLoads.set(type, task);
  try { return await task; } finally { if (rankingLoads.get(type) === task) rankingLoads.delete(type); }
}
function homePage(entry: typeof homeSections[number], target: string, values: Json[], offset: number, size: number, collectionId: string | null) {
  const id = 'audio:' + entry[2];
  if (collectionId !== null && collectionId !== id) throw new Error('Discovery collection is invalid.');
  const items = values.slice(offset, offset + size).map(value => ({ content: summary(value), rank: null, metric: null, recommendation: null }));
  const next = offset + items.length;
  const continuation = next < values.length ? { target, cursor: target + ':offset:' + next } : null;
  if (collectionId !== null) return { kind: 'append' as const, collectionId, items, continuation };
  return { kind: 'document' as const, document: { components: [section(id, entry[1], items, continuation, 'coverGrid')] } };
}
function section(id: string, title: string, items: readonly unknown[], continuation: unknown, layout = 'coverGrid', icon = 'audio', subtitle: string | null = null) { return { type: 'section', id: `${id}:section`, title, subtitle, icon, children: [{ type: 'contentCollection', id, layout, items, continuation }] }; }
function summary(value: Json, idOverride?: string) {
  rememberMetadata([value]);
  const albumId = number(value.album_id);
  const id = idOverride ?? (albumId > 0 ? String(albumId) : (text(value.id) || text(value.bookId))); if (id === '') throw new Error('Source item has no ID.');
  const count = number(value.count);
  const cover = imageUrl(nullable(value.cover_url) ?? nullable(value.bookImage) ?? nullable(value.image));
  const teller = nullable(value.teller);
  const title = text(value.title) || text(value.bookTitle) || '未命名音频';
  const author = teller ?? nullable(value.author) ?? nullable(value.bookAnchor);
  const bookId = text(value.book_id) || text(value.id) || id;
  const albumTarget = albumId > 0 ? String(albumId) : id;
  const attributes = sourceAttributes(value, teller);
  return frozen({ id: `audio:${id}`, title, contentKind: 'audio', coverOrientation: 'portrait', author, url: `${base}/book.html?id=${encodeURIComponent(albumTarget)}&bid=${encodeURIComponent(bookId)}&title=${encodeURIComponent(title)}&cover=${encodeURIComponent(cover ?? '')}&author=${encodeURIComponent(author ?? '')}&teller=${encodeURIComponent(teller ?? '')}&count=${count}`, coverUrl: cover === null ? null : requireContext().resource.proxy({ kind: 'image', url: cover, headers: coverHeaders }), description: nullable(value.description) ?? nullable(value.bookDesc) ?? nullable(value.desc), language: 'zh-CN', status: 'unknown', access: 'unknown', wordCount: null, chapterCount: count || null, publishedAt: null, updatedAt: null, latestChapter: count > 0 ? { id: null, title: `共${count}集`, url: null, updatedAt: null } : null, categories: nullable(value.cat) === null ? [] : [nullable(value.cat) as string], tags: [], attributes });
}
function sourceAttributes(value: Json, teller: string | null) {
  const attributes: { key: string; label: string; value: string }[] = [];
  if (teller !== null) attributes.push({ key: 'teller', label: '主播', value: teller });
  const source = nullable(value.source); if (source !== null) attributes.push({ key: 'source', label: '来源', value: source });
  if (value.extracted === true) attributes.push({ key: 'extracted', label: '站内资源', value: '已提取' });
  const userCount = number(value.user_count); if (userCount > 0) attributes.push({ key: 'user_count', label: '提取人数', value: String(userCount) });
  const playCount = number(value.play_count); if (playCount > 0) attributes.push({ key: 'play_count', label: '播放次数', value: String(playCount) });
  return attributes;
}
function rememberMetadata(values: readonly Json[]) {
  for (const value of values) {
    const albumId = number(value.album_id);
    if (albumId > 0) metadataById.set(String(albumId), value);
    const bookId = text(value.book_id) || text(value.id);
    if (bookId !== '') metadataById.set(bookId, value);
  }
}
function detail(item: ReturnType<typeof summary>) { return frozen({ ...item, aliases: [], catalogUrl: item.url }); }
function chapter(bookId: string, value: Json, order: number) {
  const id = text(value.id) || text(value.track_no);
  if (id === '') throw new Error('Source chapter has no ID.');
  const isLocked = number(value.price) > 0 || value.is_paid === true || value.is_locked === true;
  return frozen({
    id: `audio:${bookId}:${id}`, title: text(value.title) || `第${order + 1}集`, order,
    url: `${base}/book.html?id=${encodeURIComponent(bookId)}&track=${encodeURIComponent(id)}`,
    volumeTitle: null, wordCount: null, updatedAt: normalizeTimestamp(value.created_at), isLocked, attributes: [],
  });
}
function contentId(id: string) { const match = /^audio:([^:]+)$/u.exec(id); if (match?.[1] === undefined) throw new Error('Content ID is invalid.'); return match[1]; }
function chapterIdFrom(id: string, bookId: string) { const match = new RegExp(`^audio:${escape(bookId)}:([^:]+)$`, 'u').exec(id); if (match?.[1] === undefined) throw new Error('Chapter ID is invalid.'); return match[1]; }
function pageFromCursor(cursor: string | null, target: string) { if (cursor === null) return 1; const value = Number(new RegExp(`^${escape(target)}:(\\d+)$`, 'u').exec(cursor)?.[1]); if (!Number.isSafeInteger(value) || value < 2 || value > 50) throw new Error('Discovery cursor is invalid.'); return value; }
function imageUrl(value: string | null) { if (value === null) return null; try { const url = new URL(value, base); return ['http:', 'https:'].includes(url.protocol) && url.username === '' && url.password === '' ? url.toString() : null; } catch { return null; } }
function mime(url: string) { return /\.m4a(?:$|\?)/iu.test(url) ? 'audio/mp4' : /\.aac(?:$|\?)/iu.test(url) ? 'audio/aac' : 'audio/mpeg'; }
function clamp(value: number) { return Math.max(1, Math.min(100, Math.floor(value))); }
function positive(value: number, fallback: number) { return Number.isSafeInteger(value) && value > 0 ? value : fallback; }
function object(value: unknown): Json { return isObject(value) ? value : {}; }
function records(value: unknown): Json[] { return Array.isArray(value) ? value.filter(isObject) : []; }
function text(value: unknown) { return typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : ''; }
function nullable(value: unknown) { const result = text(value); return result === '' ? null : result; }
function number(value: unknown) { const result = Number(value); return Number.isFinite(result) && result >= 0 ? result : 0; }
function normalizeTimestamp(value: unknown): string | null { const raw = text(value); if (raw === '') return null; const candidate = /(?:Z|[+-]\d{2}:?\d{2})$/u.test(raw) ? raw : `${raw}Z`; const parsed = Date.parse(candidate); return Number.isNaN(parsed) ? null : new Date(parsed).toISOString(); }
function isObject(value: unknown): value is Json { return value !== null && typeof value === 'object' && !Array.isArray(value); }
function frozen<T>(value: T): T { return Object.freeze(value); }
function escape(value: string) { return value.replace(/[.*+?^${}()|[\]\\]/gu, '\\$&'); }
function requireContext(): Context { if (context === undefined) throw new Error('Source is not activated.'); return context; }
function requireChapterCache(): PluginCache { if (chapterCache === undefined) throw new Error('Source is not activated.'); return chapterCache; }
