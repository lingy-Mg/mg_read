import type {
  MgReadPluginContext, PluginAccountModule, PluginChaptersRequest, PluginDialogSubmission,
} from '@mgread/source-api';
import {
  cookieExportForm,
  cookieImportForm,
  handleDialog,
  loginForm,
  logoutForm,
} from './auth.mts';
import {
  buildListingUrl,
  type Filter,
  encodeFilter,
  filterComponents,
  filterSectionTitle,
  parseFilter,
  typeTitleMap,
} from './filters.mts';
import {
  parseDetailPage,
  parseHomeTableRows,
  parseListingCards,
  parseNextPage,
  parseResourcePage,
  parseSearchCards,
  summary,
} from './parser.mts';
import { accountProbe, isMemberListing, loginMessage, SessionStore, type Session } from './session.mts';
import { check, origin, text } from './utils.mts';

const groupId = 'mgread.btih.v1';
let ctx: MgReadPluginContext;
let store: SessionStore;

export function activate(context: MgReadPluginContext) {
  store?.retire();
  ctx = context;
  store = new SessionStore(context);
}

type PageRequest = { cursor: string | null; pageSize: number };
type DiscoverRequest = PageRequest & {
  target: string | null;
  collectionId: string | null;
  dialog?: PluginDialogSubmission;
};

const listings = new WeakMap<Session, { url: string; until: number; html: string }>();

async function listing({ cursor, pageSize }: PageRequest, query: string | null, filter: Filter | null) {
  const scope = filter ? encodeFilter(filter) : 'search:' + query;
  const position = cursor == null ? [scope, 1, 0] : JSON.parse(cursor);
  check(Array.isArray(position) && position.length === 3);
  const [key, page, offset] = position;
  check(key === scope && Number.isSafeInteger(page) && page > 0 && Number.isSafeInteger(offset) && offset >= 0);

  const url = buildListingUrl(filter, query, page);
  const session = await store.load();
  const cached = listings.get(session);
  let html: string;
  if (offset > 0 && cached?.url === url && cached.until > Date.now()) {
    html = cached.html;
  } else {
    html = await store.html(session, url);
    listings.set(session, { url, until: Date.now() + 30000, html });
  }

  const genreLabel = filter?.type ? typeTitleMap.get(filter.type) : null;
  const all = !filter
    ? parseSearchCards(ctx, html)
    : (filter.cat === 'all' ? parseHomeTableRows(ctx, html, genreLabel) : parseListingCards(ctx, html, genreLabel));
  const items = all.slice(offset, offset + pageSize);
  const end = offset + items.length;
  const next = end < all.length ? [scope, page, end] : [scope, parseNextPage(html, page), 0];
  return { items, nextCursor: next[1] && items.length ? JSON.stringify(next) : null };
}

export async function search(request: PageRequest & { query: string }) {
  const query = text(request.query);
  if (!query) return { items: [], nextCursor: null, totalCount: 0 };
  return { ...await listing(request, query, null), totalCount: null };
}

export async function searchSuggestions() {
  return { items: [], nextCursor: null };
}

function requiresLogin(error: unknown) {
  return (error as { code?: string })?.code === 'interaction_required';
}

export async function discover(request: DiscoverRequest) {
  if (request.dialog) return handleDialog(ctx, store, request.dialog);
  const { target, collectionId, cursor } = request;
  const filter = parseFilter(target);
  check(filter && (collectionId == null ? cursor == null : collectionId === 'results' && target && cursor));

  try {
    const result = await listing(request, null, filter);
    const items = result.items.map(content => ({ content, rank: null, metric: null, recommendation: null }));
    const continuation = result.nextCursor ? { target: encodeFilter(filter), cursor: result.nextCursor } : null;
    if (collectionId != null) return { kind: 'append', collectionId, items, continuation };
    const section = {
      type: 'section', id: 'results-section', title: filterSectionTitle(filter), subtitle: null, icon: 'video',
      children: [{ type: 'contentCollection', id: 'results', layout: 'coverGrid', items, continuation }],
    };
    return { kind: 'document', document: { components: [...filterComponents(filter), section] } };
  } catch (error) {
    if (target != null || !ctx.dialog || !requiresLogin(error)) throw error;
    return {
      kind: 'document',
      document: {
        components: [
          { type: 'text', id: 'login-tip', text: loginMessage },
          loginForm(),
          cookieImportForm(ctx),
        ],
      },
    };
  }
}

type Movie = ReturnType<typeof parseDetailPage> & {
  intro?: string;
  catalog?: ReturnType<typeof resolveChapters>;
};

// Detail and catalog can arrive concurrently. Share one movie page within the
// same session, and only start fetching release pages from the catalog request.
const details = new WeakMap<Session, { id: string; until: number; page: Promise<Movie> }>();

async function detailFor(session: Session, id: string, refresh?: boolean): Promise<Movie> {
  const match = /^m:([a-zA-Z0-9]+)$/.exec(id);
  check(match);
  const cached = details.get(session);
  if (!refresh && cached?.id === id && cached.until > Date.now()) return cached.page;
  const page = store.html(session, '/m_' + match[1] + '.html').then(html => {
    const parsed = parseDetailPage(html);
    check(parsed.title, '未能解析影片详情标题。');
    return parsed;
  });
  details.set(session, { id, until: Date.now() + 30000, page });
  try {
    return await page;
  } catch (error) {
    if (details.get(session)?.page === page) details.delete(session);
    throw error;
  }
}

export async function getDetail({ id, refresh }: { id: string; refresh?: boolean }) {
  const session = await store.load();
  const movie = await detailFor(session, id, refresh);
  store.assertCurrent(session);
  const description = [movie.description, movie.intro].filter(Boolean).join('\n\n') || null;
  return {
    ...summary(ctx, id, movie.title, movie.cover, { author: movie.author, categories: movie.categories, description }),
    aliases: [],
    catalogUrl: origin + '/m_' + id.slice(2) + '.html',
  };
}

async function resolveChapters(session: Session, movie: Movie) {
  const hashes = new Set<string>();
  const items = [];
  // Limit concurrent requests, not the number of releases. Preserve page order
  // and do not cache a partial catalog if a request failed or the account changed.
  for (let start = 0; start < movie.rows.length; start += 4) {
    const rows = await Promise.all(movie.rows.slice(start, start + 4).map(async row => {
      const html = await store.html(session, row.resourcePath, 8000);
      return { ...row, ...parseResourcePage(html) };
    }));
    for (const row of rows) {
      if (!movie.intro && row.intro) movie.intro = row.intro;
      if (!row.hash || hashes.has(row.hash)) continue;
      hashes.add(row.hash);
      items.push({
        id: 'btih:' + row.hash,
        title: [row.size, row.date, row.name].filter(Boolean).join(' · '),
        order: items.length,
        url: null,
        volumeTitle: '磁力资源',
        wordCount: null,
        updatedAt: null,
        isLocked: false,
        attributes: [],
      });
    }
  }
  if (movie.rows.length && !items.length) {
    ctx.errors.raise({ code: 'source_media_resolution_failed', message: '未能读取磁力资源，请刷新后重试。' });
  }
  return items;
}

export async function getChapters({ id, groupId: requested, refresh }: PluginChaptersRequest) {
  check(requested == null || requested === groupId);
  const session = await store.load();
  const movie = await detailFor(session, id, refresh);
  movie.catalog ??= resolveChapters(session, movie).catch(error => {
    delete movie.catalog;
    throw error;
  });
  const items = await movie.catalog;
  store.assertCurrent(session);
  return {
    items,
    groups: items.length ? [{ id: groupId, title: '磁力资源', order: 0, episodes: items }] : [],
  };
}

export async function getContent() {
  ctx.errors.raise({
    code: 'source_media_resolution_failed',
    message: '请在支持 BT 的 MgRead 详情页选择磁力资源，再选要播放的文件。',
  });
}

export const account: PluginAccountModule = {
  async getState() {
    const session = await store.load();
    if (!Object.keys(session.cookies).length) return { status: 'signedOut', components: [loginForm()] };
    try {
      const html = await store.html(session, accountProbe);
      if (isMemberListing(html)) {
        return {
          status: 'signedIn',
          components: [logoutForm()],
          entries: [{ id: 'cookies', label: '管理 Cookie', target: 'cookies' }],
        };
      }
    } catch (error) {
      if (requiresLogin(error)) {
        return { status: 'signedOut', components: [loginForm('登录会话已失效，请重新登录。')] };
      }
    }
    return { status: 'unknown', components: [logoutForm()] };
  },
  async getPage({ target, collectionId, cursor }) {
    check(target === 'cookies' && collectionId == null && cursor == null);
    if (!Object.keys((await store.load()).cookies).length) ctx.errors.raise('interaction_required');
    return { kind: 'document', document: { components: [cookieImportForm(ctx), cookieExportForm()] } };
  },
};
