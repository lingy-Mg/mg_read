/**
 * 番茄小说原生数据源。
 *
 * 职责：迁移旧书源中可落到公开 Source API 的搜索、分类、详情、目录、正文、封面和官方书架 ID 读取。
 * 生命周期：activate 只保存 Runtime 上下文；不注册设备、不保存登录凭据、不创建后台任务。
 * IO：公开 HTTP 接口统一经 ctx.http；详情缺封面时有界补取官网元数据，封面仅归一化一次后经 ctx.resource.proxy 交给 Runtime 数据面；新版通过受控账号会话取资料和书架，仅旧版 Context 在发现页提供原入口。
 * 稳定标识：作品使用 book_id，章节使用 item_id，均不会用标题或数组位置替代。
 * 边界：旧版 legado 设置页、设备签名、段评回调没有对应公开 Source API，因此不在本插件伪造。
 */
import type { MgReadPluginContext, PluginAccountProfile, PluginJsonValue } from '@mgread/source-api';

type Context = MgReadPluginContext;
type Json = Record<string, unknown>;
type Channel = readonly [id: string, title: string, gender: number];
type LoginState = 'loggedIn' | 'loggedOut' | 'unknown';
type BookshelfSnapshot = { readonly status: LoginState; readonly bookIds: readonly string[] };
type UserProfile = { readonly name: string; readonly id: string; readonly description: string; readonly avatar: string };
type UserSnapshot = { readonly status: LoginState; readonly profile: UserProfile | null };

const NOVEL_HOST = 'https://novel.snssdk.com';
const WEB_HOST = 'https://fanqienovel.com';
const LOGIN_URL = `${WEB_HOST}/`;
const USER_INFO_URL = `${WEB_HOST}/api/user/info/v2`;
const BOOKSHELF_URL = `${WEB_HOST}/reading/bookapi/bookshelf/info/v:version/?aid=1967&iid=0&version_code=57700&update_version_code=57700`;
const BROWSER_SESSION_KEY = 'fanqie-webview';
const BOOK_HOST = 'https://fq-book.netsite.cc';
const CONTENT_HOSTS = ['https://gofq.52dns.cc', 'https://pyfq.52dns.cc', BOOK_HOST] as const;
const USER_AGENT = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36';
const HEADERS = {
  'User-Agent': USER_AGENT,
  Accept: 'application/json, text/plain, */*',
} as const;
const WEB_HEADERS = {
  'User-Agent': USER_AGENT,
  Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
} as const;
const COVER_HEADERS = {
  Accept: 'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8',
  Referer: `${WEB_HOST}/`,
  'User-Agent': USER_AGENT,
} as const;
const CHANNELS: readonly Channel[] = [
  ['1', '都市', 1], ['2', '都市生活', 1], ['7', '玄幻', 1], ['8', '科幻', 1],
  ['10', '悬疑', 1], ['11', '乡村', 1], ['12', '仙侠', 1], ['13', '历史', 1],
  ['14', '游戏', 1], ['15', '奇幻', 1], ['16', '军事', 1], ['17', '灵异', 1],
  ['18', '同人', 1], ['19', '末世', 1], ['20', '轻小说', 1], ['21', '其他', 1],
  ['22', '古代言情', 2], ['23', '现代言情', 2], ['24', '青春校园', 2], ['25', '纯爱', 2],
  ['26', '幻想言情', 2], ['27', '悬疑推理', 2], ['28', '武侠', 2], ['29', '短篇', 1], ['30', '全本', 1],
] as const;

let context: Context | undefined;
let pageQueue: Promise<void> = Promise.resolve();

export async function activate(next: Context) {
  context = next;
  pageQueue = Promise.resolve();
  next.log.info('source_activated');
}

export async function search(request: { query: string; cursor: string | null; pageSize: number }) {
  const query = clean(request.query);
  if (!query) return frozen({ items: [], nextCursor: null, totalCount: 0 });
  const page = cursorPage(request.cursor, 'search');
  const pageSize = clamp(request.pageSize);
  const urls = [
    `${BOOK_HOST}/search?query=${encodeURIComponent(query)}&page=${page}`,
    `${NOVEL_HOST}/api/novel/channel/homepage/search/search/v2/?device_platform=android&parent_enterfrom=novel_channel_search.tab.&offset=${(page - 1) * pageSize}&limit=${pageSize}&aid=1967&q=${encodeURIComponent(query)}`,
  ];
  for (const url of urls) {
    try {
      const data = object((await getJson(url, HEADERS)).data);
      const items = parseSearchResults(data).slice(0, pageSize);
      if (items.length > 0 || url === urls[urls.length - 1]) {
        const hasMore = booleanValue(data.has_more) || items.length >= pageSize;
        return frozen({ items: items.map(summary).filter(notNull), nextCursor: hasMore ? `search:${page + 1}` : null, totalCount: null });
      }
    } catch {
      // 旧版首先使用 fq-book；失败后继续尝试番茄公开接口。
    }
  }
  return frozen({ items: [], nextCursor: null, totalCount: null });
}

export async function searchSuggestions(_request: { cursor: string | null; pageSize: number }) {
  return frozen({ items: [], nextCursor: null });
}

// A single state probe supplies the profile and shortcuts. The shelf is lazy.
export const account = {
  async getState() {
    const snapshot = await readUserSnapshot();
    if (snapshot.status !== 'loggedIn' || (!snapshot.profile?.name && !snapshot.profile?.id)) {
      return { status: snapshot.status === 'loggedOut' ? 'signedOut' as const : 'unknown' as const, components: [] };
    }
    return {
      status: 'signedIn' as const,
      components: [accountProfile(snapshot)],
      entries: [{ id: 'shelf', label: '番茄书架', icon: 'books' as const, target: 'bookshelf' }],
    };
  },
  async getPage(request) {
    if (request.target !== 'bookshelf') throw new Error('Unknown account page.');
    return openBookshelf(request);
  },
} satisfies import('@mgread/source-api').PluginAccountModule;

export async function discover(request: {
  target: string | null;
  cursor: string | null;
  collectionId: string | null;
  pageSize: number;
}) {
  if (request.target === null) {
    const legacy = requireContext().account ? [] : [accountSection(await readHomeUserSnapshot())];
    return frozen({
      kind: 'document' as const,
      document: {
        components: [...legacy, {
          type: 'section' as const,
          id: 'fanqie-channels', title: '番茄小说', subtitle: '公开分类', icon: 'book',
          children: [{
            type: 'categoryCollection' as const,
            id: 'fanqie-channel-list', layout: 'chips' as const,
            categories: CHANNELS.map(([id, title]) => ({ id, title, target: `channel:${id}`, count: null, url: null, icon: 'book' })),
          }],
        }],
      },
    });
  }
  if (!requireContext().account) {
    if (request.target === 'login') return openLogin();
    if (request.target === 'bookshelf') return openBookshelf(request);
  }
  const channel = CHANNELS.find(([id]) => request.target === `channel:${id}`);
  if (!channel) throw new Error('Discovery target is invalid.');
  const page = cursorPage(request.cursor, request.target);
  const pageSize = clamp(request.pageSize);
  const url = `${NOVEL_HOST}/api/novel/channel/homepage/new_category/book_list/v1/?parent_enterfrom=novel_channel_category.tab.&aid=1967&offset=${(page - 1) * pageSize}&limit=${pageSize}&category_id=${channel[0]}&gender=${channel[2]}`;
  const data = object((await getJson(url, HEADERS)).data);
  const values = records(data.data).map(summary).filter(notNull).slice(0, pageSize);
  const collectionId = `fanqie:${channel[0]}`;
  const items = values.map((content) => frozen({ content, rank: null, metric: null, recommendation: null }));
  const continuation = values.length >= pageSize ? frozen({ target: request.target, cursor: `${request.target}:${page + 1}` }) : null;
  if (request.collectionId !== null) {
    if (request.collectionId !== collectionId) throw new Error('Discovery collection is invalid.');
    return frozen({ kind: 'append' as const, collectionId, items, continuation });
  }
  return frozen({
    kind: 'document' as const,
    document: { components: [{
      type: 'section' as const, id: `${collectionId}:section`, title: channel[1], subtitle: null, icon: 'book',
      children: [{ type: 'contentCollection' as const, id: collectionId, layout: 'coverGrid' as const, items, continuation }],
    }] },
  });
}

async function openLogin() {
  await withPage(async (page) => {
    await page.navigate(LOGIN_URL, { timeoutMs: 45_000 });
    await page.show({ timeoutMs: 15_000 });
  });
  requireContext().log.info('login_page_opened');
  return statusDocument('番茄网页登录已打开', '请在官方 WebView 中完成登录，再返回发现主页刷新账号资料和书架入口。');
}

async function openBookshelf(request: { cursor: string | null; collectionId: string | null; pageSize: number }) {
  const collectionId = 'fanqie:bookshelf';
  if ((request.cursor === null) !== (request.collectionId === null) ||
      (request.collectionId !== null && request.collectionId !== collectionId)) throw new Error('书架分页参数无效。');
  const offset = bookshelfOffset(request.cursor);
  const snapshot = await readBookshelfSnapshot();
  const privateShelf = !!requireContext().account;
  if (privateShelf) {
    if (snapshot.status === 'loggedOut') requireContext().errors.raise('interaction_required');
    if (snapshot.status !== 'loggedIn') throw new Error('暂时无法读取番茄书架，请稍后刷新。');
    if (snapshot.bookIds.length === 0 && request.collectionId === null) {
      return statusDocument('书架还是空的', '在番茄小说将作品加入书架后，回来刷新即可查看。');
    }
  }
  if (snapshot.status === 'loggedOut') return statusDocument('番茄未登录', '请先使用“登录番茄小说”在官方 WebView 中完成登录。');
  if (snapshot.status !== 'loggedIn') return statusDocument('登录状态无法确认', '番茄书架接口没有返回明确的登录状态，请先在官方 WebView 中完成登录，然后重试。');
  const pageSize = privateShelf ? Math.min(12, clamp(request.pageSize)) : clamp(request.pageSize);
  const ids = snapshot.bookIds.slice(offset, offset + pageSize);
  const details = (await Promise.all(ids.map(async (bookId) => {
    try {
      // Do not disclose an entire private reading list to a third-party detail service.
      if (privateShelf) return parseWebDetail(await getText(`${WEB_HOST}/page/${bookId}`, WEB_HEADERS), bookId);
      return await getDetail({ id: `novel:${bookId}` });
    } catch {
      requireContext().log.warn('bookshelf_detail_failed');
      return null;
    }
  }))).filter(notNull);
  if (ids.length && !details.length) throw new Error('暂时无法加载书架作品，请稍后刷新。');
  const nextOffset = offset + ids.length;
  const continuation = nextOffset < snapshot.bookIds.length
    ? frozen({ target: 'bookshelf', cursor: `bookshelf:${nextOffset}` })
    : null;
  const items = details.map((content) => frozen({ content, rank: null, metric: null, recommendation: null }));
  if (request.collectionId !== null) {
    return frozen({ kind: 'append' as const, collectionId, items, continuation });
  }
  const unavailable = ids.length - details.length;
  const count = `共 ${snapshot.bookIds.length} 本` + (unavailable ? ` · 本页有 ${unavailable} 本暂未加载` : '');
  return frozen({
    kind: 'document' as const,
    document: { components: [{
      type: 'section' as const, id: 'fanqie-bookshelf:section', title: privateShelf ? '全部作品' : '番茄书架',
      subtitle: privateShelf ? count : `已读取 ${snapshot.bookIds.length} 本书的 ID，并通过来源接口加载详情。`, icon: 'books',
      children: [{ type: 'contentCollection' as const, id: collectionId, layout: 'coverGrid' as const, items, continuation }],
    }] },
  });
}

async function readUserSnapshot(): Promise<UserSnapshot> {
  const {status, data} = await requestBrowserJson(USER_INFO_URL, 8_000);
  if (status !== 'loggedIn' || data === null) return { status, profile: null };
  return {
    status,
    profile: {
      name: clean(text(data.name)).slice(0, 80),
      id: text(data.id).slice(0, 80),
      description: clean(text(data.desc)).slice(0, 240),
      avatar: text(data.avatar),
    },
  };
}

async function readHomeUserSnapshot(): Promise<UserSnapshot> {
  try {
    return await readUserSnapshot();
  } catch {
    requireContext().log.warn('account_status_unavailable');
    return { status: 'unknown', profile: null };
  }
}

async function readBookshelfSnapshot(): Promise<BookshelfSnapshot> {
  const {status, data} = await requestBrowserJson(BOOKSHELF_URL);
  if (status !== 'loggedIn') return { status, bookIds: [] };
  if (!Array.isArray(data?.book_shelf_info)) return { status: 'unknown', bookIds: [] };
  const shelf = data.book_shelf_info;
  const bookIds = [...new Set(shelf.flatMap((entry) => {
    if (!isObject(entry)) return [];
    const bookId = text(entry.book_id);
    return /^[1-9]\d*$/u.test(bookId) ? [bookId] : [];
  }))];
  if (shelf.length && !bookIds.length) return { status: 'unknown', bookIds: [] };
  return { status: 'loggedIn', bookIds };
}

type BrowserJsonResponse = { readonly status: LoginState; readonly data: Json | null };

async function requestBrowserJson(url: string, timeoutMs = 30_000): Promise<BrowserJsonResponse> {
  const browser = requireContext().browser;
  const request = {
    url,
    method: 'GET' as const,
    headers: { Accept: 'application/json, text/plain, */*' },
    body: null,
    timeoutMs,
    maxResponseBytes: 2 * 1024 * 1024,
  };
  const session = requireContext().account?.session;
  const raw = session
    ? await session.fetch({ id: url === USER_INFO_URL ? 'me' : 'shelf' })
    : typeof browser.session?.fetch === 'function'
    ? await browser.session.fetch(request)
    : await browser.sessionV1.request({
        ...request, version: 1, sessionKey: BROWSER_SESSION_KEY,
        interaction: 'silent', presentation: 'hidden', transport: 'http',
      });
  const unknown = { status: 'unknown' as const, data: null };
  const loggedOut = { status: 'loggedOut' as const, data: null };
  if (!isObject(raw) || typeof raw.status !== 'number') return unknown;
  if (raw.status === 401) return loggedOut;
  if (raw.status < 200 || raw.status >= 300 || typeof raw.body !== 'string') return unknown;
  try {
    // 长 ID 若以 JSON 整数返回，保留原始数字才能打开正确的作品。
    const value: unknown = JSON.parse(raw.body, (key, item, context?: {source?: string}) =>
      (key === 'id' || key === 'book_id') && typeof item === 'number' ? context?.source ?? item : item);
    if (!isObject(value)) return unknown;
    const code = value.code;
    if (code === -1 || code === '-1' || code === 101119 || code === '101119') return loggedOut;
    if ((code !== 0 && code !== '0') || !isObject(value.data)) return unknown;
    return { status: 'loggedIn', data: value.data };
  } catch {
    return unknown;
  }
}

function statusDocument(title: string, subtitle: string) {
  return frozen({
    kind: 'document' as const,
    document: { components: [{ type: 'section' as const, id: `fanqie-status:${title}`, title, subtitle, icon: 'books', children: [] }] },
  });
}

function accountProfile(snapshot: UserSnapshot): PluginAccountProfile {
  const loggedIn = snapshot.status === 'loggedIn';
  const title = loggedIn ? '番茄已登录' : snapshot.status === 'loggedOut' ? '番茄未登录' : '登录状态待确认';
  const profile = snapshot.profile;
  const avatar = profile?.avatar && safeUrl(profile.avatar)
    ? requireContext().resource.proxy({ kind: 'image', url: profile.avatar, headers: COVER_HEADERS })
    : null;
  return {
    type: 'profileCard', id: 'fanqie-account-profile',
    name: loggedIn ? profile?.name || '番茄用户' : title,
    subtitle: loggedIn ? profile?.description || null :
      snapshot.status === 'loggedOut' ? '登录后可查看个人资料和官方书架' : '当前无法确认账号状态，请刷新重试',
    badge: loggedIn ? '已登录' : snapshot.status === 'loggedOut' ? '未登录' : '待确认',
    avatarUrl: avatar,
    details: loggedIn && profile?.id ? [{ label: '用户 ID', value: profile.id }] : [],
  };
}

// Only the legacy discovery host needs the standalone account section.
function accountSection(snapshot: UserSnapshot) {
  const actions = snapshot.status === 'loggedIn'
    ? [
        { id: 'bookshelf', title: '查看番茄书架', target: 'bookshelf', count: null, url: null, icon: 'books' as const },
        { id: 'login', title: '打开番茄小说', target: 'login', count: null, url: null, icon: 'globe' as const },
      ]
    : [
        { id: 'login', title: '登录番茄小说', target: 'login', count: null, url: null, icon: 'globe' as const },
      ];
  return frozen({
    type: 'section' as const,
    id: 'fanqie-account',
    title: '我的番茄账号',
    subtitle: null,
    icon: 'books' as const,
    children: [accountProfile(snapshot), {
      type: 'categoryCollection' as const,
      id: 'fanqie-account-actions',
      layout: 'chips' as const,
      categories: actions,
    }],
  });
}

function bookshelfOffset(cursor: string | null): number {
  if (cursor === null) return 0;
  const value = Number(cursor.startsWith('bookshelf:') ? cursor.slice('bookshelf:'.length) : '');
  if (!Number.isSafeInteger(value) || value < 1) throw new Error('Cursor is invalid.');
  return value;
}

export async function getDetail(request: { id: string }) {
  const id = contentId(request.id);
  try {
    const data = findBook(await getJson(`${BOOK_HOST}/info?book_id=${id}`, HEADERS));
    let item = summary({ ...data, book_id: id });
    if (item) {
      if (!item.coverUrl) {
        try {
          const web = parseWebDetail(await getText(`${WEB_HOST}/page/${id}`, WEB_HEADERS), id);
          if (web?.coverUrl) item = frozen({ ...item, coverUrl: web.coverUrl });
        } catch {
          requireContext().log.warn(`detail_cover_unavailable:${id}`);
        }
      }
      return frozen({ ...item, description: clean(text(data.abstract || data.intro)) || null, chapterCount: number(data.chapter_number) || null, latestChapter: latestChapter(data, id), aliases: [], catalogUrl: `${WEB_HOST}/api/reader/directory/detail?bookId=${id}` });
    }
  } catch {
    // fq-book 不是唯一公开详情来源，继续使用网页元数据。
  }
  const fallback = parseWebDetail(await getText(`${WEB_HOST}/page/${id}`, WEB_HEADERS), id);
  if (!fallback) throw new Error('Book detail is unavailable.');
  return frozen({ ...fallback, aliases: [], catalogUrl: `${WEB_HOST}/api/reader/directory/detail?bookId=${id}` });
}

export async function getChapters(request: { id: string }) {
  const id = contentId(request.id);
  const data = object((await getJson(`${WEB_HOST}/api/reader/directory/detail?bookId=${id}`, HEADERS)).data);
  const items: Array<{ id: string; title: string; order: number; url: null; volumeTitle: string | null; wordCount: null; updatedAt: string | null; isLocked: false; attributes: never[] }> = [];
  const volumes = Array.isArray(data.chapterListWithVolume) ? data.chapterListWithVolume : [];
  for (const [volumeIndex, raw] of volumes.entries()) {
    for (const chapter of records(raw)) {
      const itemId = text(chapter.itemId || chapter.item_id);
      if (!/^\d+$/u.test(itemId)) continue;
      items.push({ id: `novel:${id}:${itemId}`, title: clean(text(chapter.title)) || `第${items.length + 1}章`, order: items.length, url: null, volumeTitle: `第${volumeIndex + 1}卷`, wordCount: null, updatedAt: timestamp(chapter.firstPassTime || chapter.first_pass_time), isLocked: false, attributes: [] });
    }
  }
  if (items.length === 0) {
    for (const raw of Array.isArray(data.allItemIds) ? data.allItemIds : []) {
      const itemId = text(raw);
      if (/^\d+$/u.test(itemId)) items.push({ id: `novel:${id}:${itemId}`, title: `第${items.length + 1}章`, order: items.length, url: null, volumeTitle: null, wordCount: null, updatedAt: null, isLocked: false, attributes: [] });
    }
  }
  const groups = [...new Set(items.map((item) => item.volumeTitle).filter((value): value is string => value !== null))].map((title, index) => frozen({ id: `group:${id}:${index}`, title, order: index, episodes: items.filter((item) => item.volumeTitle === title).map((item, order) => frozen({ ...item, order })) }));
  return frozen({ items: Object.freeze(items.map(frozen)), groups });
}

export async function getContent(request: { id: string; chapterId: string }) {
  const id = contentId(request.id);
  const itemId = chapterNative(request.chapterId, id);
  for (const host of CONTENT_HOSTS) {
    try {
      const candidate = findContent(await getJson(`${host}/content?item_id=${itemId}`, HEADERS));
      const value = candidate ? formatContent(candidate) : '';
      if (value) return frozen({ chapterId: request.chapterId, contentKind: 'novel' as const, title: null, updatedAt: null, text: value, pages: [], media: null });
    } catch {
      // 代理节点按顺序回退。
    }
  }
  throw new Error('Chapter content is unavailable.');
}

async function getJson(url: string, headers: Readonly<Record<string, string>>): Promise<Json> {
  const response = await requireContext().http.fetch(url, { headers });
  if (!response.ok) throw new Error('Source request failed.');
  let value: unknown;
  try { value = await response.json(); } catch { throw new Error('Source response is invalid.'); }
  if (!isObject(value)) throw new Error('Source response is invalid.');
  return value;
}

async function getText(url: string, headers: Readonly<Record<string, string>>): Promise<string> {
  const response = await requireContext().http.fetch(url, { headers });
  if (!response.ok) throw new Error('Source request failed.');
  return response.text();
}

function parseSearchResults(data: Json): Json[] {
  const results: Json[] = [];
  const seen = new Set<string>();
  const tabs = Array.isArray(data.search_tabs) ? data.search_tabs : [];
  for (const tab of tabs) {
    if (!isObject(tab) || !Array.isArray(tab.data)) continue;
    for (const entry of tab.data) {
      const books = isObject(entry) && entry.book_data !== undefined ? recordsOrObjectValues(entry.book_data) : isObject(entry) && entry.book_info !== undefined ? recordsOrObjectValues(entry.book_info) : [];
      addBooks(books, results, seen);
    }
  }
  if (results.length === 0) addBooks(recordsOrObjectValues(data.ret_data || data.book_data || data.book_info), results, seen);
  return results;
}

function addBooks(values: Json[], target: Json[], seen: Set<string>) {
  for (const value of values) {
    const nested = value.book_id || value.bookId
      ? [value]
      : value.book_data !== undefined
        ? recordsOrObjectValues(value.book_data)
        : value.book_info !== undefined
          ? recordsOrObjectValues(value.book_info)
          : [];
    for (const book of nested) {
      const id = text(book.book_id || book.bookId);
      if (!/^\d+$/u.test(id) || seen.has(id)) continue;
      seen.add(id); target.push(book);
    }
  }
}

function recordsOrObjectValues(value: unknown): Json[] {
  if (Array.isArray(value)) return value.filter(isObject);
  return isObject(value) ? Object.values(value).filter(isObject) : [];
}

function summary(value: Json): Record<string, PluginJsonValue> | null {
  const id = text(value.book_id || value.bookId);
  const title = clean(text(value.book_name || value.title || value.name));
  if (!/^\d+$/u.test(id) || !title) return null;
  const cover = replaceCover(text(value.thumb_url || value.cover || value.cover_url));
  const statusCode = number(value.creation_status);
  const status = statusCode === 1 ? 'completed' : statusCode === 4 ? 'hiatus' : 'ongoing';
  return frozen({
    id: `novel:${id}`, title, contentKind: 'novel', coverOrientation: 'portrait', author: clean(text(value.author)) || null,
    url: `${WEB_HOST}/page/${id}`, coverUrl: cover ? requireContext().resource.proxy({ kind: 'image', url: cover, headers: COVER_HEADERS }) : null,
    description: clean(text(value.abstract || value.book_abstract_v2 || value.intro)) || null, language: 'zh-CN', status, access: 'free',
    wordCount: number(value.word_number) || null, chapterCount: number(value.chapter_number) || null, publishedAt: null,
    updatedAt: timestamp(value.last_update_time || value.update_time), latestChapter: null,
    categories: text(value.category) ? [clean(text(value.category))] : [], tags: text(value.tags) ? text(value.tags).split(',').map(clean).filter(Boolean) : [], attributes: [],
  });
}

function findBook(root: Json): Json {
  const queue: Json[] = [root]; const seen = new Set<Json>();
  let selected: Json | undefined;
  while (queue.length > 0) {
    const current = queue.shift()!;
    if (seen.has(current)) continue;
    seen.add(current);
    if (selected === undefined && text(current.book_name || current.name)) selected = current;
    for (const value of Object.values(current)) if (isObject(value)) queue.push(value);
  }
  if (selected === undefined) return {};
  if (text(selected.thumb_url || selected.cover || selected.cover_url)) return selected;
  const cover = findCover(root);
  return cover === null ? selected : { ...selected, thumb_url: cover };
}

function findCover(root: Json): string | null {
  const queue: Json[] = [root]; const seen = new Set<Json>();
  while (queue.length > 0) {
    const current = queue.shift()!;
    if (seen.has(current)) continue;
    seen.add(current);
    const cover = text(current.thumb_url || current.cover || current.cover_url);
    if (cover !== '') return cover;
    for (const value of Object.values(current)) if (isObject(value)) queue.push(value);
  }
  return null;
}

function latestChapter(value: Json, bookId: string) {
  const itemId = text(value.last_chapter_item_id || value.last_item_id); const title = clean(text(value.last_chapter_title));
  return title ? { id: /^\d+$/u.test(itemId) ? `novel:${bookId}:${itemId}` : null, title, url: null, updatedAt: null } : null;
}

function parseWebDetail(html: string, id: string): Record<string, PluginJsonValue> | null {
  const name = parseWebTitle(text(readJsonLd(html, 'headline') || readTag(html, 'title')));
  if (!name) return null;
  const authorValue = readJsonLd(html, 'author');
  const author = isObject(authorValue) ? text(authorValue.name) : Array.isArray(authorValue) && isObject(authorValue[0]) ? text(authorValue[0].name) : text(authorValue);
  const image = readJsonLd(html, 'image');
  const cover = (Array.isArray(image) ? image.map(text).find(safeUrl) : text(image)) || readMeta(html, 'og:image');
  return summary({ book_id: id, book_name: name, author, thumb_url: cover, abstract: readMeta(html, 'description') });
}

function readJsonLd(html: string, key: string): unknown {
  const match = /<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/iu.exec(html);
  if (!match) return null;
  try { return (JSON.parse(match[1] ?? '{}') as Json)[key]; } catch { return null; }
}

function readMeta(html: string, property: string): string {
  const pattern = new RegExp(`<meta[^>]+(?:name|property)=["']${escapeRegExp(property)}["'][^>]+content=["']([^"']*)["']`, 'iu');
  return decode((pattern.exec(html)?.[1] ?? '').trim());
}

function readTag(html: string, tag: string): string { return decode((new RegExp(`<${tag}[^>]*>([\\s\\S]*?)<\\/${tag}>`, 'iu').exec(html)?.[1] ?? '').trim()); }
function parseWebTitle(value: string): string { return clean(value.split('_')[0] ?? '').replace(/完整版在线免费阅读$/u, '').replace(/小说$/u, '').replace(/[《》]/gu, '').trim(); }

function findContent(root: unknown): string {
  if (typeof root === 'string') return root;
  if (Array.isArray(root)) for (const value of root) { const found = findContent(value); if (found) return found; }
  if (isObject(root)) {
    if (typeof root.content === 'string' && root.content) return root.content;
    for (const value of Object.values(root)) { const found = findContent(value); if (found) return found; }
  }
  return '';
}

function formatContent(value: string): string {
  const content = value.replace(/##收听有声版[\s\S]*$/u, '').replace(/<tt_keyword_ad[\s\S]*?<\/tt_keyword_ad>/giu, ' ');
  if (!/<[^>]+>/u.test(content)) return plainText(content);
  const paragraphs: string[] = [];
  const block = /<p\b[^>]*>([\s\S]*?)<\/p>|<div\b[^>]*data-fanqie-type=["']image["'][^>]*>[\s\S]*?<\/div>/giu;
  for (const match of content.matchAll(block)) {
    const textValue = stripHtml(match[1] ?? '');
    if (textValue) paragraphs.push(textValue);
  }
  return paragraphs.length > 0 ? paragraphs.join('\n\n') : plainText(content);
}

function plainText(value: string): string {
  const decoded = decode(value.replace(/<br\s*\/?\s*>/giu, '\n').replace(/<[^>]+>/gu, ' '));
  return decoded.split(/\r?\n+/u).map((line) => line.replace(/^　+/u, '').trim()).filter(Boolean).join('\n\n');
}

function stripHtml(value: string): string { return plainText(value); }
function decode(value: string): string { return value.replaceAll('&nbsp;', ' ').replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&#39;', "'").replaceAll('&apos;', "'"); }
function replaceCover(value: string): string { if (!safeUrl(value)) return ''; const url = new URL(value); return `https://p6-novel.byteimg.com/origin${url.pathname.replace(/~.*$/u, '')}`; }
function withPage<T>(action: (page: import('@mgread/source-api').PluginWebViewPage) => Promise<T>): Promise<T> {
  const browser = requireContext().webview;
  if (typeof browser.withPage === "function") return browser.withPage({ visible: true, timeoutMs: 120_000 }, action);
  // Older Runtime versions only serialize individual commands.
  const run = pageQueue.then(async () => action(await browser.open({ visible: true, timeoutMs: 30_000 })));
  pageQueue = run.then(() => undefined, () => undefined);
  return run;
}
function contentId(id: string): string { const value = /^novel:(\d+)$/u.exec(id)?.[1]; if (!value) throw new Error('Content ID is invalid.'); return value; }
function chapterNative(id: string, bookId: string): string { const value = new RegExp(`^novel:${bookId}:(\\d+)$`, 'u').exec(id)?.[1]; if (!value) throw new Error('Chapter ID is invalid.'); return value; }
function cursorPage(cursor: string | null, target: string): number { if (cursor === null) return 1; const page = Number(cursor.startsWith(`${target}:`) ? cursor.slice(target.length + 1) : ''); if (!Number.isSafeInteger(page) || page < 2) throw new Error('Cursor is invalid.'); return page; }
function timestamp(value: unknown): string | null { const numeric = number(value); return numeric > 0 ? new Date(numeric < 1e12 ? numeric * 1000 : numeric).toISOString() : null; }
function clean(value: string): string { return decode(value).replace(/<[^>]+>/gu, ' ').replace(/\s+/gu, ' ').trim(); }
function text(value: unknown): string { return typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : ''; }
function number(value: unknown): number { return typeof value === 'number' && Number.isFinite(value) ? value : typeof value === 'string' ? Number(value) || 0 : 0; }
function booleanValue(value: unknown): boolean { return value === true || value === 1 || value === '1' || value === 'true'; }
function object(value: unknown): Json { return isObject(value) ? value : {}; }
function records(value: unknown): Json[] { return Array.isArray(value) ? value.filter(isObject) : []; }
function isObject(value: unknown): value is Json { return value !== null && typeof value === 'object' && !Array.isArray(value); }
function safeUrl(value: string): boolean { try { return ['http:', 'https:'].includes(new URL(value).protocol); } catch { return false; } }
function escapeRegExp(value: string): string { return value.replace(/[.*+?^${}()|[\]\\]/gu, '\\$&'); }
function notNull<T>(value: T | null): value is T { return value !== null; }
function clamp(value: number): number { return Math.max(1, Math.min(50, Math.floor(value))); }
function frozen<T>(value: T): T { return Object.freeze(value); }
function requireContext(): Context { if (!context) throw new Error('Source is not activated.'); return context; }
