/**
 * 275听书网的发现和搜索使用当前公开排行与专辑接口。
 * 旧书签保留原来的 /book/ 和 /play/ 读取路径。历史数字 ID 和新专辑 ID 无可靠映射，
 * 二者使用独立命名空间，避免将旧书签指向碰巧同号的其他专辑。
 */
import { albumApi } from './albums.mjs';
import { load } from 'cheerio';
import type { MgReadPluginContext } from '@mgread/source-api';

type Context = MgReadPluginContext;
type BrowserPageResponse = {
  readonly body: string;
  readonly sessionUserAgent?: string;
  readonly status: number;
};

const base = 'https://m.i275.com';
const ua = 'Mozilla/5.0 (Linux; Android 11; Pixel 5) AppleWebKit/537.36 Chrome/90.0.4430.91 Mobile Safari/537.36';
const sessionKey = 'i275-public';
let context: Context | undefined;
let albums: ReturnType<typeof albumApi>;
function albumId(id: string) { return /^album:([1-9]\d*)$/u.exec(id)?.[1]; }

export async function activate(next: Context): Promise<void> {
  context = next;
  albums = albumApi(next);
  next.log.info('source_activated');
}

export async function search(request: { query: string; cursor: string | null; pageSize: number }) {
  const query = request.query.trim();
  if (query === '') return frozen({ items: [], nextCursor: null, totalCount: 0 });
  return albums.search(query, request.cursor, clamp(request.pageSize));
}

export async function searchSuggestions(_request: { cursor: string | null; pageSize: number }) {
  return frozen({ items: [], nextCursor: null });
}

export async function discover(request: { target: string | null; cursor: string | null; collectionId: string | null; pageSize: number }) {
  if (request.target === null && (request.cursor !== null || request.collectionId !== null)) throw new Error('Initial discovery request is invalid.');
  if (request.target !== null && request.target !== 'home') throw new Error('Discovery target is invalid.');
  if (request.collectionId !== null && request.collectionId !== 'audio-home-list') throw new Error('Discovery collection is invalid.');
  const offset = request.cursor === null ? 0 : Number(/^home:(\d+)$/u.exec(request.cursor)?.[1]);
  if (!Number.isSafeInteger(offset) || offset < 0) throw new Error('Discovery cursor is invalid.');
  const size = request.target === null ? Math.min(10, clamp(request.pageSize)) : clamp(request.pageSize);
  const { values, total } = await albums.ranking(offset, size);
  const items = values.map(content => ({ content, rank: null, metric: null, recommendation: null }));
  const end = offset + items.length;
  const continuation = end < total ? { target: 'home', cursor: 'home:' + end } : null;
  if (request.collectionId !== null) return { kind: 'append' as const, collectionId: request.collectionId, items, continuation };
  return { kind: 'document' as const, document: { components: [{
    type: 'section', id: 'audio-home', title: '热门提取', subtitle: null, icon: 'audio',
    children: [{ type: 'contentCollection', id: 'audio-home-list', layout: 'coverGrid', items, continuation }],
  }] } };
}

export async function getDetail(request: { id: string }) {
  const key = albumId(request.id);
  if (key) return albums.detail(key);
  const id = contentId(request.id);
  const url = bookUrl(id);
  const $ = load(await fetchText(url));
  const title = clean($('h1.text-2xl').first().text()) || clean($('title').first().text()).replace(/\s*-\s*.*$/u, '');
  const cover = $('.bg-white .w-32 img,.bg-white .w-48 img,img[alt]').first().attr('src') ?? '';
  const description = clean($('.line-clamp-3').first().text());
  const meta = $('.mt-2 p').toArray().map((node) => clean($(node).text()));
  const status = meta.find((value) => value.startsWith('状态：'))?.slice(3).trim() ?? '';
  const chapters = parseChapters($, id);
  const item = summary(id, title, cover, description);
  return frozen({
    ...item,
    status: status.includes('完结') ? 'completed' : 'unknown',
    chapterCount: chapters.length || null,
    latestChapter: chapters.length === 0 ? null : {
      id: chapters.at(-1)?.id ?? null,
      title: chapters.at(-1)?.title ?? '',
      url: null,
      updatedAt: null,
    },
    aliases: [],
    catalogUrl: url,
  });
}

export async function getChapters(request: { id: string; refresh?: boolean }) {
  const key = albumId(request.id);
  if (key) return albums.chapters(key, request.refresh === true);
  const id = contentId(request.id);
  const $ = load(await fetchText(bookUrl(id)));
  const items = parseChapters($, id);
  if (items.length === 0) throw new Error('No audio chapters found.');
  return frozen({ items, groups: [frozen({ id: `group:${id}:default`, title: '默认线路', order: 0, episodes: items })] });
}

export async function getContent(request: { id: string; chapterId: string }) {
  const key = albumId(request.id);
  if (key) return albums.content(key, request.chapterId);
  const id = contentId(request.id);
  const chapter = parseChapterId(request.chapterId, id);
  const page = chapterUrl(id, chapter);
  const pageResponse = await fetchPage(page, page);
  const $ = load(pageResponse.body);
  const candidate = audioFromHtml(pageResponse.body)
    || $('audio source,audio').first().attr('src')
    || $('audio[data-src]').first().attr('data-src')
    || $('audio[data-url]').first().attr('data-url')
    || '';
  const upstream = absolute(candidate);
  if (upstream === null || !isAudio(upstream)) {
    requireContext().errors.raise({ code: 'source_media_resolution_failed', message: '音频地址不可用。' });
    throw new Error('Audio address is unavailable.');
  }
  const mediaHeaders = {
    Origin: base,
    Referer: page,
    'User-Agent': pageResponse.sessionUserAgent ?? ua,
  };
  return frozen({
    chapterId: request.chapterId,
    contentKind: 'audio',
    title: null,
    updatedAt: null,
    text: null,
    pages: [],
    media: {
      url: requireContext().resource.proxy({ kind: 'audio', url: upstream, headers: mediaHeaders }),
      resourceType: 'audio',
      resourcePolicy: 'sessionOnly',
      expiresAt: null,
      mimeType: mime(upstream),
      headers: mediaHeaders,
    },
  });
}

async function fetchText(url: string, referer = `${base}/`) {
  return (await fetchPage(url, referer)).body;
}

async function fetchPage(url: string, referer: string): Promise<BrowserPageResponse> {
  const current = requireContext();
  const sessionRequest = current.browser?.sessionV1?.request;
  if (typeof sessionRequest === 'function') {
    try {
      const raw = await sessionRequest.call(current.browser.sessionV1, {
        version: 1,
        sessionKey,
        url,
        method: 'GET',
        headers: { Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8', Referer: referer },
        body: null,
        interaction: 'silent',
        presentation: 'hidden',
        transport: 'http',
        timeoutMs: 30_000,
        maxResponseBytes: 2 * 1024 * 1024,
      }) as Partial<BrowserPageResponse>;
      const status = raw.status;
      if (typeof raw.body !== 'string' || typeof status !== 'number' || !Number.isInteger(status) || status < 200 || status >= 300) {
        throw new Error('Source request failed.');
      }
      return raw as BrowserPageResponse;
    } catch (error) {
      if (!isUnsupportedBrowserSession(error)) throw error;
    }
  }
  const response = await current.http.fetch(url, {
    headers: {
      Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      Origin: base,
      Referer: referer,
      'User-Agent': ua,
    },
  });
  if (!response.ok) throw new Error('Source request failed.');
  return { body: await response.text(), status: response.status, sessionUserAgent: ua };
}

function parseChapters($: ReturnType<typeof load>, book: string) {
  const values: { id: string; title: string }[] = [];
  const seen = new Set<string>();
  $(`a[href^="/play/${book}/"]`).each((_, node) => {
    const href = $(node).attr('href') ?? '';
    const match = new RegExp(`/play/${book}/(\\d+)\\.html`, 'u').exec(href);
    const title = clean($(node).find('.text-sm.text-gray-700').first().text()) || clean($(node).text());
    if (!match?.[1] || title === '' || seen.has(match[1])) return;
    seen.add(match[1]);
    values.push({ id: match[1], title });
  });
  return values.map((value, index) => frozen({
    id: `audio:${book}:${value.id}`,
    title: value.title,
    order: index,
    url: chapterUrl(book, value.id),
    volumeTitle: '默认线路',
    wordCount: null,
    updatedAt: null,
    isLocked: null,
    attributes: [],
  }));
}

function summary(id: string, title: string, cover: string, description: string) {
  return frozen({
    id: `audio:${id}`,
    title,
    contentKind: 'audio',
    coverOrientation: 'portrait',
    author: null,
    url: bookUrl(id),
    coverUrl: proxyImage(cover),
    description: description || null,
    language: 'zh-CN',
    status: 'unknown',
    access: 'free',
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: ['有声小说'],
    tags: [],
    attributes: [],
  });
}

function audioFromHtml(html: string) {
  const patterns = [
    /url\s*:\s*["']([^"']+\.(?:mp3|m4a|aac|flac|wav|ogg|opus|ape|wma)(?:\?[^"']*)?)["']/iu,
    /audio_url\s*[=:]\s*["']([^"']+)["']/iu,
    /file\s*[=:]\s*["']([^"']+)["']/iu,
    /(https?:\/\/[^"'<>\\\s]+\.(?:mp3|m4a|aac|flac|wav|ogg|opus|ape|wma)(?:\?[^"'<>\\\s]*)?)/iu,
  ];
  for (const pattern of patterns) {
    const value = pattern.exec(html)?.[1];
    if (value) return value.replaceAll('\\/', '/').replaceAll('\\u0026', '&').replaceAll('\\x26', '&').replaceAll('&amp;', '&');
  }
  return '';
}

function bookUrl(id: string) { return `${base}/book/${id}.html`; }
function chapterUrl(book: string, chapter: string) { return `${base}/play/${book}/${chapter}.html`; }
function contentId(id: string) {
  const value = /^audio:(\d+)$/u.exec(id)?.[1];
  if (value === undefined) throw new Error('Content ID is invalid.');
  return value;
}
function parseChapterId(id: string, book: string) {
  const value = new RegExp(`^audio:${book}:(\\d+)$`, 'u').exec(id)?.[1];
  if (value === undefined) throw new Error('Chapter ID is invalid.');
  return value;
}
function proxyImage(value: string) {
  const url = absolute(value);
  return url === null ? null : requireContext().resource.proxy({ kind: 'image', url, headers: { Referer: `${base}/` } });
}
function absolute(value: string) {
  const raw = value.trim();
  if (raw === '') return null;
  try { return new URL(raw.replaceAll('\\/', '/'), base).toString(); } catch { return null; }
}
function isAudio(url: string) { return /\.(?:mp3|m4a|aac|flac|wav|ogg|opus|ape|wma)(?:$|[?#])/iu.test(url); }
function mime(url: string) {
  if (/\.m4a(?:$|[?#])/iu.test(url)) return 'audio/mp4';
  if (/\.aac(?:$|[?#])/iu.test(url)) return 'audio/aac';
  if (/\.flac(?:$|[?#])/iu.test(url)) return 'audio/flac';
  return 'audio/mpeg';
}
function isUnsupportedBrowserSession(error: unknown) {
  if (error !== null && typeof error === 'object' && 'code' in error && error.code === 'unsupported') return true;
  return /browser session capability|unsupported/iu.test(error instanceof Error ? error.message : String(error));
}
function clean(value: string) { return value.replace(/\s+/gu, ' ').trim(); }
function clamp(value: number) { return Math.max(1, Math.min(50, Math.floor(value))); }
function frozen<T>(value: T): T { return Object.freeze(value); }
function requireContext(): Context { if (context === undefined) throw new Error('Source is not activated.'); return context; }
