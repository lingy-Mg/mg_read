/** 新版爱丽丝的发现、检索和阅读请求。缓存保存上游 JSON；封面在返回前由 Runtime 登记。 */
import type { PluginWebViewPage } from '@mgread/source-api';
import { setTimeout as delay } from 'node:timers/promises';
import type {
  ChapterContent, ChaptersRequest, ChaptersResult, ContentDetail, ContentReferenceRequest, ContentRequest,
  ContentSummary, DiscoverRequest, DiscoverResult, DiscoveryComponent, DiscoveryIcon, MgReadPluginContext,
  SearchRequest, SearchResult, SearchSuggestionsRequest, SearchSuggestionsResult,
} from './mgread-api.js';
import { PluginCache, type HtmlCachePolicy } from './html-cache.js';
import {
  catalogHtmlCachePolicy, detailHtmlCachePolicy, discoveryListingHtmlCachePolicy, hotSearchHtmlCachePolicy,
  searchListingHtmlCachePolicy,
} from './source-cache-policy.js';
import { browseCollectionId, browseFilters, browseState } from './source-browse-routes.js';
import {
  apiRecord, bookSummary, categories, chapters, chapterText, count, positiveId, popularQueries,
  requiredRecord, requiredRows, sourceDate, text, type ApiRecord, type SiteCategory,
} from './source-current-parsing.js';
import { buildHomeDiscoveryComponents, discoveryItems } from './source-discovery.js';
import { compactDiscoveryResult, discoveryPayloadBytes } from './source-discovery-budget.js';
import { boundedPageSize, decodePageCursor } from './source-parsing.js';

type ApiData = ApiRecord | readonly unknown[];
type Query = Readonly<Record<string, string | number>>;
type PageWindow = { readonly page: number; readonly offset: number };

interface BookPage {
  readonly items: readonly ContentSummary[];
  readonly total: number;
  readonly totalPages: number;
}

const apiPageSize = 30;
const currentRankings = [
  { id: 'hot', title: '热度榜', icon: 'hot', sort: 'hot' },
  { id: 'views', title: '阅读榜', icon: 'ranking', sort: 'view_count' },
  { id: 'favorites', title: '收藏榜', icon: 'star', sort: 'favorite_count' },
  { id: 'words', title: '字数榜', icon: 'books', sort: 'word_count' },
] as const satisfies readonly { id: string; title: string; icon: DiscoveryIcon; sort: string }[];

const browseSort = { default: 'updated_at', update_time: 'updated_at', word: 'word_count', hits: 'view_count' } as const;
const legacyBookRedirectPolicy = { ...detailHtmlCachePolicy, namespace: 'legacy-book-redirect' };
const readerNavigationTimeoutMs = 15_000;
const readerRenderTimeoutMs = 8_000;
// Official reader responses move one invisible run between paragraphs on
// reload. Match only the observed complete frame, preserving ordinary joiners.
const readerMarker = /\u2063{3}[\u200b\u200c]{256}\u2063{3}/gu;
const readerSnapshot = `
const visible = (element) => element && element.getClientRects().length > 0 &&
  getComputedStyle(element).visibility === 'visible';
const body = document.querySelector('article [class*="ChapterContent_content__"]');
const blocked = Array.from(document.querySelectorAll('dialog[open], [role="dialog"][aria-modal="true"]')).some(visible);
return {
  url: location.origin + location.pathname,
  title: body?.closest('[class*="page_content__"]')?.querySelector('h2')?.textContent ?? null,
  text: visible(body) && !blocked ? body.innerText.replace(${readerMarker}, '') : null,
};
`;

export class CurrentAliceSource {
  readonly #cache: PluginCache;
  // Runtime 每个来源共用一个 WebView，导航和读取必须在同一队列中完成。
  #readerQueue: Promise<void> = Promise.resolve();

  private constructor(
    private readonly context: MgReadPluginContext,
    private readonly origin: URL,
    private readonly siteCategories: readonly SiteCategory[],
  ) {
    this.#cache = new PluginCache(context.cacheDir, { logger: context.log });
  }

  static async open(context: MgReadPluginContext, origin: string): Promise<CurrentAliceSource | null> {
    const base = new URL(origin);
    const url = new URL('/api/v1/categories', base);
    const response = await context.http.fetch(url, { headers: { Accept: 'application/json' } });
    if (response.status === 404) return null;
    const siteCategories = categories(await apiData(context, response, url));
    return new CurrentAliceSource(context, base, siteCategories);
  }

  async discover(request: DiscoverRequest): Promise<DiscoverResult> {
    const pageSize = boundedPageSize(request.pageSize);
    const result = request.target === null ? await this.#discoverHome(request, pageSize) : await this.#discoverList(request, request.target, pageSize);
    const projected = compactDiscoveryResult(result);
    if (projected !== result) {
      this.context.log.debug(`source_discover_payload_compacted bytesBefore=${discoveryPayloadBytes(result)} bytesAfter=${discoveryPayloadBytes(projected)}`);
    }
    return projected;
  }

  async #discoverHome(request: DiscoverRequest, pageSize: number): Promise<DiscoverResult> {
    if (request.cursor !== null || request.collectionId !== null) throw new Error('首页发现请求无效。');
    const page = { page: 1, offset: 0 };
    const [originals, popular, latest] = await Promise.all([
      this.#books('/books', { original: 1, sort_by: 'created_at', sort_order: 'desc' }, page),
      this.#books('/books', { sort_by: 'hot', sort_order: 'desc' }, page),
      this.#books('/books', { sort_by: 'updated_at', sort_order: 'desc' }, page),
    ]);
    const limit = Math.min(pageSize, 12);
    const visible = (result: BookPage) => result.items.slice(0, limit).map((book) => this.#registerCover(book));
    const components = buildHomeDiscoveryComponents({
      featured: [], originals: visible(originals), popular: visible(popular), latest: visible(latest),
    }, this.siteCategories, currentRankings);
    return { kind: 'document', document: { components } };
  }

  async #discoverList(request: DiscoverRequest, target: string, pageSize: number): Promise<DiscoverResult> {
    const ranking = currentRankings.find((entry) => target === `ranking:${entry.id}`);
    const state = ranking === undefined ? browseState(target, this.siteCategories) : null;
    const category = this.siteCategories.find((entry) => entry.id === state?.categoryId);
    const collectionId = state === null ? `ranking-books:${ranking!.id}` : browseCollectionId(state);
    if (request.collectionId !== null && (request.collectionId !== collectionId || request.cursor === null)) {
      throw new Error('发现续页请求无效。');
    }
    const window = decodeWindow(request.cursor);
    const page = await this.#books('/books', {
      ...(category === undefined ? {} : { category_id: category.siteId }),
      ...(state?.original === true ? { original: 1 } : {}),
      sort_by: ranking?.sort ?? (state?.original === true ? 'created_at' : browseSort[state!.order]),
      sort_order: 'desc',
    }, window);
    const { visible, nextCursor } = pageItems(page, window, pageSize);
    const items = discoveryItems(visible.map((content) => this.#registerCover(content)));
    const continuation = nextCursor === null ? null : { target, cursor: nextCursor };
    if (request.collectionId !== null) return { kind: 'append', collectionId, items, continuation };
    const title = ranking?.title ?? category?.title ?? (state?.original === true ? '原创专区' : '最新小说');
    const components: DiscoveryComponent[] = [];
    if (state !== null && !state.original) components.push(browseFilters(state, this.siteCategories));
    components.push({
      type: 'section', id: `source-results-section:${collectionId}`, title, subtitle: null,
      children: [{ type: 'contentCollection', id: collectionId, layout: 'list', items, continuation }],
    });
    return { kind: 'document', document: { components } };
  }

  async search(request: SearchRequest): Promise<SearchResult> {
    const window = decodeWindow(request.cursor);
    const pageSize = boundedPageSize(request.pageSize);
    const query = request.query.trim();
    const page = await this.#books('/search/books', { q: query, sort: 'relevance' }, window);
    const sorted = window.page === 1 ? { ...page, items: [...page.items].sort((a, b) => Number(b.title === query) - Number(a.title === query)) } : page;
    const { visible, nextCursor } = pageItems(sorted, window, pageSize);
    return { items: visible.map((book) => this.#registerCover(book)), nextCursor, totalCount: page.total };
  }

  async searchSuggestions(request: SearchSuggestionsRequest): Promise<SearchSuggestionsResult> {
    const page = decodePageCursor(request.cursor, 'search-suggestions-page');
    const pageSize = boundedPageSize(request.pageSize);
    if (page > 1) return { items: [], nextCursor: null };
    const url = new URL('/search?sort=latest', this.origin);
    const html = await this.#cache.getOrFetchText(url, hotSearchHtmlCachePolicy, async () => {
      const response = await this.context.http.fetch(url, { headers: { Accept: 'text/html' } });
      checkResponse(this.context, response, url);
      return response.text();
    });
    return { items: popularQueries(html).slice(0, pageSize).map((query) => ({ query, metric: null })), nextCursor: null };
  }

  async getDetail(request: ContentReferenceRequest): Promise<ContentDetail> {
    const { bookNo, siteId } = await this.#bookIdentity(request.id);
    const book = requiredRecord(await this.#cachedApi(`/books/${siteId}`, {}, detailHtmlCachePolicy), '作品详情');
    if (book.id !== siteId || book.book_no !== bookNo) throw new Error('爱丽丝返回的作品身份不一致。');
    const summary = bookSummary(book, this.origin, this.siteCategories);
    return this.#registerCover({ ...summary, id: request.id, aliases: [], catalogUrl: summary.url });
  }

  async getChapters(request: ChaptersRequest): Promise<ChaptersResult> {
    const { siteId } = await this.#bookIdentity(request.id);
    return { items: chapters(await this.#bookCatalog(siteId), this.origin) };
  }

  async getContent(request: ContentRequest): Promise<ChapterContent> {
    const chapterNo = numberFromId(request.chapterId, /^chapter:read:(\d+)$/u);
    if (chapterNo === null) throw new Error('官网改版后旧章节编号已失效，请从作品新目录打开章节。');
    const { siteId } = await this.#bookIdentity(request.id);
    const url = new URL(`/api/v1/chapters/${chapterNo}`, this.origin);
    const readerUrl = new URL(`/read/${chapterNo}`, this.origin).href;
    const response = await this.context.http.fetch(url, { headers: { Accept: 'application/json' } });
    if (response.status === 403) {
      const error = apiRecord(await response.json().catch(() => null));
      if (error?.code === 'READER_TICKET_REQUIRED') {
        const entry = requiredRows(await this.#bookCatalog(siteId), '目录').find((row) => row.chapter_no === chapterNo);
        if (entry === undefined) throw new Error('爱丽丝的作品目录未包含本章。');
        if (entry.is_free === false && entry.is_unlocked !== true) {
          this.context.errors.raise({ code: 'source_access_blocked', message: '爱丽丝未向访客开放本章。', annotation: readerUrl });
        }
        const browser = this.context.webview;
        if (typeof browser.withPage === 'function') {
          // Only guest chapters can use a separate anonymous browser profile.
          const route = entry.is_free === true ? { network: 'source' as const } : {};
          return browser.withPage({ timeoutMs: 60_000, ...route }, page =>
            this.#readOfficialChapter(request.chapterId, readerUrl, entry, page));
        }
        // Older Runtime versions only serialize individual commands.
        const read = this.#readerQueue.then(() => this.#readOfficialChapter(request.chapterId, readerUrl, entry));
        this.#readerQueue = read.then(() => undefined, () => undefined);
        return read;
      }
    }
    const data = requiredRecord(await apiData(this.context, response, url), '章节正文');
    const chapter = requiredRecord(data.chapter, '章节资料');
    if (chapter.book_id !== siteId || chapter.chapter_no !== chapterNo) throw new Error('爱丽丝返回的章节身份不一致。');
    if (data.can_read !== true) {
      this.context.errors.raise({
        code: 'source_access_blocked', message: '爱丽丝未向访客开放本章。', annotation: readerUrl,
      });
    }
    const body = text(chapterText(data.content)?.replace(readerMarker, ''));
    if (body === null) throw new Error('爱丽丝未返回可阅读的章节正文。');
    return {
      chapterId: request.chapterId, contentKind: 'novel', title: text(chapter.display_title) ?? text(chapter.title),
      updatedAt: sourceDate(chapter.updated_at) ?? sourceDate(chapter.published_at), text: body, pages: [],
    };
  }

  #bookCatalog(siteId: number): Promise<ApiData> {
    return this.#cachedApi(`/books/${siteId}/chapters`, {}, catalogHtmlCachePolicy);
  }

  async #readOfficialChapter(chapterId: string, readerUrl: string, entry: ApiRecord, current?: PluginWebViewPage): Promise<ChapterContent> {
    // Preserve the host's navigation/timeout/cancellation code for the reader.
    // Only an explicit access denial from the official API is a locked chapter.
    const page = current ?? await this.context.webview.open({ visible: false, timeoutMs: readerNavigationTimeoutMs });
    await page.navigate(readerUrl, { timeoutMs: readerNavigationTimeoutMs });
    const deadline = Date.now() + readerRenderTimeoutMs;
    do {
      const snapshot = requiredRecord(await page.executeJavaScript(readerSnapshot, {
        timeoutMs: Math.max(1, deadline - Date.now()),
      }), '官网阅读页面');
      if (snapshot.url !== readerUrl) throw new Error('爱丽丝官网阅读页地址与请求章节不一致。');
      const body = text(snapshot.text);
      if (body !== null) {
        return {
          chapterId, contentKind: 'novel', title: text(snapshot.title) ?? text(entry.display_title) ?? text(entry.title),
          updatedAt: sourceDate(entry.published_at), text: body, pages: [],
        };
      }
      await delay(250);
    } while (Date.now() < deadline);
    throw new Error('爱丽丝官网阅读页未在期限内显示本章正文，请检查网络或在官网确认页面状态。');
  }

  async #bookIdentity(id: string): Promise<{ bookNo: number; siteId: number }> {
    const bookNo = numberFromId(id, /^novel:book:(\d+)$/u) ?? await this.#resolveLegacyBook(id);
    const data = requiredRecord(await this.#cachedApi(`/books/by-no/${bookNo}`, {}, detailHtmlCachePolicy), '作品编号');
    const siteId = positiveId(data.id);
    if (siteId === null || data.book_no !== bookNo) throw new Error('爱丽丝无法解析该作品的公开书号。');
    return { bookNo, siteId };
  }

  async #resolveLegacyBook(id: string): Promise<number> {
    const oldId = numberFromId(id, /^novel:(\d+)$/u);
    if (oldId === null) throw new Error('作品编号无效。');
    const legacyUrl = new URL(`/novel/${oldId}.html`, this.origin);
    return this.#cache.getOrFetchJson(legacyUrl.href, legacyBookRedirectPolicy, async () => {
      const response = await this.context.http.fetch(legacyUrl, { redirect: 'manual', headers: { Accept: 'text/html' } });
      const location = response.headers.get('location');
      await response.body?.cancel();
      if (response.status === 401 || response.status === 403 || response.status === 429) {
        checkResponse(this.context, response, legacyUrl);
      }
      if (response.status >= 300 && response.status < 400 && location !== null) {
        const redirect = new URL(location, legacyUrl);
        const bookNo = numberFromId(redirect.pathname, /^\/books\/(\d+)$/u);
        if (redirect.origin === this.origin.origin && !redirect.username && !redirect.password && bookNo !== null) {
          return { value: bookNo, storedAtMs: Date.now() };
        }
      }
      throw new Error('官网未提供该旧作品的新版地址，请重新搜索该作品。');
    }, (value) => positiveId(value) ?? undefined);
  }

  async #books(path: '/books' | '/search/books', query: Query, window: PageWindow): Promise<BookPage> {
    const isSearch = path === '/search/books';
    const policy = isSearch ? searchListingHtmlCachePolicy : discoveryListingHtmlCachePolicy;
    const data = requiredRecord(await this.#cachedApi(path, { ...query, page: window.page, page_size: apiPageSize }, policy), '作品列表');
    const total = count(data.total);
    const totalPages = count(data.total_pages);
    if (total === null || totalPages === null || data.page !== window.page) throw new Error('爱丽丝返回的分页信息无效。');
    const rows = requiredRows(isSearch ? data.items : data.books, '作品列表');
    const books = rows.map((row) => bookSummary(row, this.origin, this.siteCategories));
    const unique = new Map(books.map((book) => [book.id, book]));
    return { items: [...unique.values()], total, totalPages };
  }

  #cachedApi(path: string, query: Query, policy: HtmlCachePolicy): Promise<ApiData> {
    const url = new URL(`/api/v1${path}`, this.origin);
    for (const [key, value] of Object.entries(query)) url.searchParams.set(key, String(value));
    return this.#cache.getOrFetchJson(url.href, policy, async () => ({
      value: await this.#readApi(url),
      storedAtMs: Date.now(),
    }), decodeApiData);
  }

  async #readApi(url: URL): Promise<ApiData> {
    const response = await this.context.http.fetch(url, { headers: { Accept: 'application/json' } });
    return apiData(this.context, response, url);
  }

  #registerCover<T extends ContentSummary>(content: T): T {
    if (content.coverUrl === null) return content;
    const coverUrl = this.context.resource.proxy({ kind: 'image', url: content.coverUrl, headers: { Accept: 'image/*' } });
    return { ...content, coverUrl };
  }
}

function decodeApiData(value: unknown): ApiData | undefined {
  return Array.isArray(value) ? value : apiRecord(value);
}

function checkResponse(context: MgReadPluginContext, response: Response, url: URL): void {
  if (response.status === 401 || response.status === 403 || response.status === 429) {
    context.errors.raise({ code: 'source_access_blocked', message: `爱丽丝限制了本次访问（HTTP ${response.status}）。` });
  }
  if (!response.ok) throw new Error(`爱丽丝请求失败（HTTP ${response.status}，${url.pathname}）。`);
}

async function apiData(context: MgReadPluginContext, response: Response, url: URL): Promise<ApiData> {
  checkResponse(context, response, url);
  let payload: unknown;
  try {
    payload = await response.json();
  } catch {
    throw new Error(`爱丽丝未返回有效的接口响应（${url.pathname}）。`);
  }
  const envelope = apiRecord(payload);
  const data = decodeApiData(envelope?.data);
  if ((envelope?.code !== 200 && envelope?.code !== 0) || data === undefined) {
    throw new Error(`爱丽丝返回了无效结果（${url.pathname}）。`);
  }
  return data;
}

function numberFromId(id: string, format: RegExp): number | null {
  const number = format.exec(id)?.[1];
  return number === undefined ? null : positiveId(Number(number));
}

function decodeWindow(cursor: string | null): PageWindow {
  if (cursor === null) return { page: 1, offset: 0 };
  const match = /^alice-page:(\d+):(\d+)$/u.exec(cursor);
  const page = positiveId(Number(match?.[1]));
  const offset = count(Number(match?.[2]));
  if (page === null || offset === null || offset >= apiPageSize) throw new Error('爱丽丝分页游标无效。');
  return { page, offset };
}

function pageItems(data: BookPage, window: PageWindow, pageSize: number) {
  const { page, offset } = window;
  if (offset > data.items.length) throw new Error('爱丽丝分页游标超出列表范围。');
  const visible = data.items.slice(offset, offset + pageSize);
  const nextOffset = offset + visible.length;
  const nextCursor = nextOffset < data.items.length ? `alice-page:${page}:${nextOffset}`
    : page < data.totalPages ? `alice-page:${page + 1}:0` : null;
  return { visible, nextCursor };
}
