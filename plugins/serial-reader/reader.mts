/** Shared at build time only. A bundle has one adapter and one activation. */
import type { MgReadPluginContext } from '@mgread/source-api';
import type { load as parse } from 'cheerio/slim';

export type Page = { $: ReturnType<typeof parse>, url: URL, html: string };
export type Card = { path: string, title: string, cover?: string, author?: string, description?: string };
export type Chapter = { path: string, title: string, locked?: boolean, volume?: string };
type Request = { path: string, body?: string };
export type Reader = {
  read(path: string, body?: string): Promise<Page>;
  json<T>(path: string): Promise<T>;
  blocked(): never;
};
type Site = {
  book: RegExp;
  chapter: RegExp;
  images: RegExp;
  sniffImages?: boolean;
  coverParent?: string;
  skipListCovers?: boolean;
  coverFromBook?: boolean;
  aliases?: string[];
  home?: string;
  links?: string;
  cardTitle?(node: ReturnType<Page['$']>): string;
  title?: string;
  author?: string;
  intro?: string;
  cover?: string;
  catalog?: string;
  chapters?: string;
  reverse?: boolean;
  text?: string;
  pages?: string;
  omit?: string;
  normalize?(path: string): string;
  search(query: string, page: number, home: () => Promise<Page>): Request | Promise<Request>;
  results?(page: Page): Card[];
  nextSearch?(page: Page): boolean;
  details?(page: Page): Partial<Card>;
  list?(page: Page, reader: Reader): Promise<Chapter[]>;
  gallery?(page: Page, reader: Reader): Promise<string[]>;
  onDetail?(path: string): string;
  onChapter?(path: string): string;
  nextText?(page: Page): string | undefined;
  root?(reader: Reader): Promise<Card[]>;
  api?: string;
};

export function clean(value?: string) {
  return value?.replace(/\s+/gu, ' ').trim() ?? '';
}

export function imageOf($: Page['$'], selector: string) {
  const node = $(selector).first();
  return node.attr('data-original') || node.attr('data-src') || node.attr('data-lazy-src')
    || node.attr('src') || node.attr('style')?.match(/url\(['"]?([^)'"]+)/i)?.[1];
}

function encode(kind: string, path: string) {
  return kind + ':' + Buffer.from(path).toString('base64url');
}

function decode(id: string, kind: string, pattern: RegExp) {
  const path = Buffer.from(id.slice(kind.length + 1), 'base64url').toString();
  if (encode(kind, path) !== id || !pattern.test(path)) throw Error('Invalid source identity');
  return path;
}

function pickTitle(value: string) {
  return clean(value).replace(/^(?:阅读《|\[[^\]]+\])/u, '')
    .replace(/(?:》$|(?:漫画)?封面(?:图片)?$|最新章节$)/u, '').trim();
}

function chapterText({ $ }: Page, selector: string, omit?: string) {
  const body = $(selector).first().clone();
  body.find('script,style,noscript,iframe,ins,button,form,nav,aside,.ad,.ads,.advertisement,[hidden],.chapter-nav').remove();
  if (omit) body.find(omit).remove();
  body.find('br,hr').replaceWith('\n');
  body.find('p,div,li,blockquote').append('\n');
  const text = body.text().split(/\r?\n/).map(clean).filter(line =>
    line && !/^(?:[（(【]?(?:本章未完|本章尚未结束|章节未完|请点击下一页|请翻页|本章完[】）)]?$)|最新网址[：:]|请记住本站|手机用户请浏览|章节错误[，,]|上一章\s*目录|返回目录$)/u.test(line)
  ).join('\n');
  if (!text || /^(?:请先登录|本章需要|本章为VIP|请购买|付费章节|请开启JavaScript|正在加载)/iu.test(text)) throw Error('No public chapter text');
  return text;
}

type Window = { cursor: string | null, pageSize: number };
type Manifest = { id: string, displayName: string, sourceUrl: string, contentKinds: string[] };
export function createReader(load: typeof parse, manifest: Manifest, site: Site) {
  const { displayName: sourceName, id: pluginId, sourceUrl, contentKinds } = manifest;
  const contentKind = contentKinds[0]!;
  const origin = new URL(sourceUrl).origin;
  const origins = new Set([origin, ...(site.aliases ?? [])]);
  const pages = new Set(origins);
  if (site.api) pages.add(site.api);
  let ctx: MgReadPluginContext;

  function link(value: string | undefined, base = sourceUrl, allowed = origins) {
    if (!value || !URL.canParse(value, base)) return;
    const url = new URL(value, base);
    if (!allowed.has(url.origin) || url.username || url.password) return;
    url.hash = '';
    return url;
  }
  function picture(value: string | undefined, referer: string) {
    if (!value || !URL.canParse(value, referer)) return null;
    const url = new URL(value, referer);
    if (!/^https?:$/.test(url.protocol) || url.port || url.username || url.password ||
        !site.images.test(url.hostname) || url.pathname === '/' ||
        /(?:nocover|defaultimg|placeholder|spacer|loading|blank)\.(?:gif|jpe?g|png)/i.test(url.pathname)) return null;
    // As in a browser, do not send an HTTPS page address to an HTTP CDN.
    const headers: Record<string, string> = url.protocol === 'http:' && referer.startsWith('https:')
      ? { Accept: 'image/*' } : { Referer: referer, Accept: 'image/*' };
    return ctx.resource.proxy({ kind: 'image', url: url.href, headers,
      ...(site.sniffImages ? { resourceTransform: 'sniff-image-content-type-v1' } : {}) });
  }
  async function request(path: string, body?: string) {
    const url = link(path, sourceUrl, pages);
    if (!url) throw Error('Unexpected origin');
    const fetchPage = () => ctx.http.fetch(url.href, {
      headers: { Referer: sourceUrl, ...(body === undefined ? {} : { 'Content-Type': 'application/x-www-form-urlencoded' }) },
      ...(body === undefined ? {} : { method: 'POST', body }),
    });
    // Only retry a transient failure of a read. Never repeat a form submission.
    let response: Response;
    try {
      response = await fetchPage();
    } catch (error) {
      if (body !== undefined || !(error instanceof TypeError)) throw error;
      response = await fetchPage();
    }
    if (body === undefined && [502, 503, 504, 520].includes(response.status)) {
      await response.body?.cancel();
      response = await fetchPage();
    }
    if ([401,403,429].includes(response.status)) ctx.errors.raise('source_access_blocked');
    if (!response.ok) throw Error('Upstream HTTP ' + response.status);
    const finalUrl = link(response.url || url.href, sourceUrl, pages);
    if (!finalUrl) throw Error('Unexpected redirect');
    const bytes = new Uint8Array(await response.arrayBuffer());
    const charset = /charset\s*=\s*["']?(gb2312|gb18030|gbk)/i.test(
      (response.headers.get('content-type') ?? '') + new TextDecoder().decode(bytes.subarray(0, 2048)));
    const html = new TextDecoder(charset ? 'gb18030' : 'utf8').decode(bytes);
    if (/<title>\s*(Just a moment|Attention Required|安全验证|请稍候)/i.test(html)) ctx.errors.raise('source_access_blocked');
    return { url: finalUrl, html };
  }
  const reader: Reader = {
    async read(path, body) {
      const result = await request(path, body);
      return { ...result, $: load(result.html) };
    },
    async json<T>(path: string) { return JSON.parse((await request(path)).html) as T; },
    blocked() { return ctx.errors.raise('interaction_required'); },
  };

  function metadata(page: Page): Card {
    const { $, url } = page;
    const meta = (name: string) => clean($('meta[property="' + name + '"],meta[name="' + name + '"]').first().attr('content'));
    const text = (selector?: string) => selector ? clean($(selector).first().text()) : '';
    return {
      path: url.pathname,
      title: text(site.title) || meta('og:novel:book_name') || text('h1') || meta('og:title'),
      author: (text(site.author) || meta('og:novel:author') || meta('author')).replace(/^作\s*者\s*[：:]\s*/, ''),
      description: text(site.intro) || meta('og:description'),
      cover: (site.cover && imageOf($, site.cover)) || meta('og:image'),
      ...site.details?.(page),
    };
  }

  // Many index pages use separate image and text links for the same work.
  // Merge those links by the canonical site key before slicing a page.
  function cards(page: Page) {
    const { $, url } = page;
    const all = new Map<string, Card>();
    $(site.links ?? 'a[href]').each((_, node) => {
      const a = $(node);
      const href = link(a.attr('href'), url.href);
      if (!href) return;
      const path = site.normalize?.(href.pathname) ?? href.pathname;
      if (!site.book.test(path)) return;
      const previous = all.get(path);
      const img = a.find('img:not([src^="data:"])').filter((_, el) => !!($(el).attr('src') || $(el).attr('data-src') || $(el).attr('data-original'))).first();
      const cover = a.attr('data-original') || img.attr('data-original') || img.attr('data-src') || img.attr('data-lazy-src') ||
        (site.coverParent && a.closest(site.coverParent).find('img').first().attr('src')) ||
        a.find('[style*="url("]').first().attr('style')?.match(/url\(['"]?([^)'"]+)/)?.[1] || img.attr('src');
      const title = pickTitle(site.cardTitle?.(a) || a.attr('title') || a.find('h1,h3,h4,.itemTitle,.name,.title,.bookname,.book-title,.book-name,.comic-name').first().text() ||
        img.attr('title') || img.attr('alt') || a.find('span').first().text() || a.text())
        .replace(/漫画$/, contentKind === 'manga' ? '' : '漫画');
      const item = previous ?? { path, title: '' };
      if (!site.skipListCovers && cover && !item.cover && !cover.startsWith('data:') && URL.canParse(cover, url)) item.cover = new URL(cover, url).href;
      if (title && !/^(?:[.…]+|阅读全文|立即阅读|查看详情|开始阅读|点击阅读|阅读|详情|更多|封面|目录|最新章节|在线阅读|加入书架|收藏|blank|第\d+话)$/.test(title)
        && (!item.title || (!item.cover && a.children().length === 0 && title.length < item.title.length))) item.title = title;
      all.set(path, item);
    });
    return [...all.values()].filter(item => item.title);
  }

  function summary(card: Card) {
    if (!site.book.test(card.path) || !clean(card.title)) throw Error('Invalid work');
    const url = new URL(card.path, sourceUrl).href;
    return {
      id: encode('work', card.path), contentKind, title: clean(card.title), author: clean(card.author) || null,
      url, coverUrl: picture(card.cover, url), coverOrientation: 'portrait', description: clean(card.description) || null,
      language: null, categories: [], tags: [], attributes: [], access: 'unknown', status: 'unknown',
      wordCount: null, chapterCount: null, latestChapter: null, publishedAt: null, updatedAt: null,
    };
  }

  // Short per-activation snapshots keep discovery continuations stable and share
  // the detail document with catalog requests. No chapter text is cached here.
  function snapshot<T>(fetch: (key: string) => Promise<T>) {
    let current: { key: string, until: number, value: Promise<T> } | undefined;
    function get(key: string, refresh = false) {
      if (!refresh && current && key === current.key && Date.now() < current.until) return current.value;
      const value = fetch(key);
      current = { key, value, until: Date.now() + 60_000 };
      value.catch(() => { if (current?.value === value) current = undefined; });
      return value;
    }
    get.clear = () => { current = undefined; };
    return get;
  }
  const home = snapshot(() => reader.read(site.home ?? '/'));
  const featured = snapshot(async () => site.root ? site.root(reader) : cards(await home('')));
  const book = snapshot(path => reader.read(site.onDetail?.(path) ?? path));
  async function summaries(rows: Card[]) {
    // Some lists are text only. Fetch a small preview from the public profile,
    // without making the entire listing depend on those extra requests.
    const result = rows.map(summary);
    if (site.coverFromBook && !result.some(item => item.coverUrl)) {
      await Promise.all(rows.slice(0, 2).map(async (row, i) => {
        try {
          const card = metadata(await book(row.path));
          result[i] = summary({ ...card, path: row.path, title: row.title });
        } catch { ctx.log.warn('source_preview_unavailable'); }
      }));
    }
    return result;
  }
  function catalogUrl(page: Page) {
    if (!site.catalog) return page.url;
    const next = link(page.$(site.catalog).first().attr('href'), page.url.href);
    if (!next) throw Error('Missing catalog link');
    return next;
  }

  async function catalog(page: Page) {
    const items: Chapter[] = [];
    const seen = new Set<string>();
    let next: URL | undefined = catalogUrl(page);
    while (next) {
      if (seen.has(next.href)) throw Error('Catalog pagination loop');
      seen.add(next.href);
      const current: Page = next.href === page.url.href ? page : await reader.read(next.href);
      const { $, url } = current;
      const start = items.length;
      $(site.chapters!).each((_, node) => {
        const a = $(node);
        const path = link(a.attr('href'), url.href)?.pathname;
        const title = clean(a.attr('title') || a.text());
        if (path && site.chapter.test(path) && title) {
          const locked = a.is('.locked,.vip') || a.closest('li').is('.locked,.vip') || a.find('.lock,.vip').length > 0;
          items.push({ title, path, locked: locked || undefined });
        }
      });
      if (items.length === start) throw Error('Empty catalog page');
      const forward = $('a[href]').filter((_, node) => /^(?:下一页|下页|下頁|下一頁)[>»›]*$/.test(clean($(node).text()))).first();
      const nextLink = forward.attr('href');
      next = nextLink && !/^(?:javascript:|#)/i.test(nextLink) ? link(nextLink, url.href) : undefined;
      if (next && next.href === url.href) next = undefined;
      const count = $('.pagination .page-link').first().text().match(/^(\d+)\s*\/\s*(\d+)$/);
      if (count && Number(count[1]) < Number(count[2])) {
        next = link('index_' + (Number(count[1]) + 1) + '.html', url.href);
      }
    }
    return site.reverse ? items.reverse() : items;
  }
  const chapters = snapshot(async path => {
    const page = await book(path);
    const rows = await (site.list ? site.list(page, reader) : catalog(page));
    // "Latest" blocks often repeat chapters before the complete ascending list.
    const unique = new Map<string, Chapter>();
    for (const row of [...rows].reverse()) {
      if (!site.chapter.test(row.path) || !clean(row.title)) throw Error('Invalid chapter');
      unique.set(row.path, row);
    }
    if (!unique.size) throw Error('Empty catalog');
    return [...unique.values()].reverse().map((row, order) => ({
      id: encode('chapter', row.path), order, title: clean(row.title),
      // API-only chapter keys are not website links.
      url: site.onChapter ? null : new URL(row.path, sourceUrl).href,
      volumeTitle: row.volume || null, isLocked: row.locked ?? null, wordCount: null, updatedAt: null, attributes: [],
    }));
  });

  async function novel(page: Page) {
    const blocks: string[] = [];
    const seen = new Set<string>();
    for (;;) {
      if (seen.has(page.url.href)) throw Error('Chapter pagination loop');
      seen.add(page.url.href);
      blocks.push(chapterText(page, site.text!, site.omit));
      const { $, url } = page;
      const href = site.nextText ? site.nextText(page) : $('a[href]').filter((_, node) =>
        /^下(?:一)?[页頁章][>»›]*$/.test(clean($(node).text()))).first().attr('href');
      const next = link(href, url.href);
      if (!next) break;
      if (!site.nextText) {
        const base = (path: string) => path.replace(/_\d+(?=\.(?:s?html?)$|\/$)/i, '');
        if (next.pathname === url.pathname || base(next.pathname) !== base(url.pathname)) break;
      }
      page = await reader.read(next.href);
    }
    return blocks.join('\n');
  }

  return {
    async activate(next: MgReadPluginContext) {
      ctx = next;
      for (const cache of [home, featured, book, chapters]) cache.clear();
      ctx.log.info('source_activated');
    },
    async discover({ target, collectionId, cursor, pageSize }: Window & { target: string | null, collectionId: string | null }) {
      if ((target !== null && target !== 'home') || (collectionId !== null && collectionId !== 'works') ||
          (cursor !== null && !/^home:\d+$/.test(cursor))) throw Error('Invalid discovery request');
      const offset = Number(cursor?.slice(5) ?? 0);
      const rows = await featured('');
      if (!rows.length) throw Error('Empty discovery');
      const slice = await summaries(rows.slice(offset, offset + Math.min(pageSize, target ? 40 : 12)));
      const items = slice.map(content => ({ content, rank: null, metric: null, recommendation: null }));
      const end = offset + items.length;
      const continuation = end < rows.length ? { target: 'home', cursor: 'home:' + end } : null;
      if (collectionId) return { kind: 'append', collectionId, items, continuation };
      return { kind: 'document', document: { components: [{
        type: 'section', id: 'selection', title: sourceName, subtitle: null, icon: 'recommendation',
        children: [{ type: 'contentCollection', id: 'works', layout: 'coverGrid', items, continuation }],
      }] } };
    },
    async search({ query, cursor, pageSize }: Window & { query: string }) {
      if (cursor !== null && !/^search:\d+:\d+$/.test(cursor)) throw Error('Invalid search cursor');
      const [, part, skip] = cursor?.split(':') ?? [];
      const index = Number(part ?? 1), offset = Number(skip ?? 0);
      const req = await site.search(query.trim(), index, () => home(''));
      const page = await reader.read(req.path, req.body);
      const rows = site.book.test(page.url.pathname) ? [metadata(page)] : site.results?.(page) ?? cards(page);
      rows.sort((a, b) => Number(b.title === query.trim()) - Number(a.title === query.trim()));
      const items = await summaries(rows.slice(offset, offset + pageSize));
      const end = offset + items.length;
      const nextCursor = end < rows.length ? 'search:' + index + ':' + end :
        rows.length && site.nextSearch?.(page) ? 'search:' + (index + 1) + ':0' : null;
      return { items, nextCursor, totalCount: null };
    },
    async searchSuggestions() { return { items: [], nextCursor: null }; },
    async getDetail({ id }: { id: string }) {
      const path = decode(id, 'work', site.book);
      const page = await book(path);
      return { ...summary({ ...metadata(page), path }), aliases: [], catalogUrl: site.onDetail ? null : catalogUrl(page).href };
    },
    async getChapters({ id, refresh }: { id: string, refresh?: boolean }) {
      const path = decode(id, 'work', site.book);
      if (refresh) await book(path, true);
      return { items: await chapters(path, refresh) };
    },
    async getContent({ id, chapterId }: { id: string, chapterId: string }) {
      const path = decode(id, 'work', site.book);
      const key = decode(chapterId, 'chapter', site.chapter);
      const chapter = (await chapters(path)).find(item => item.id === chapterId);
      if (!chapter) throw Error('Chapter does not belong to work');
      if (chapter.isLocked) reader.blocked();
      const page = await reader.read(site.onChapter?.(key) ?? key);
      const result = { chapterId, contentKind, title: chapter.title, updatedAt: null };
      if (contentKind === 'novel') return { ...result, text: await novel(page), pages: [] };
      const images = site.gallery ? await site.gallery(page, reader) :
        page.$(site.pages!).toArray().map(node => {
          const img = page.$(node);
          return img.attr('data-original') || img.attr('data-src') || img.attr('src') || '';
        });
      if (!images.length) throw Error('No public pages');
      const pages = images.map((value, index) => {
        const referer = chapter.url ?? new URL(path, sourceUrl).href;
        const url = picture(value, referer);
        if (!url) throw Error('Invalid page image');
        return { url, id: encode('image', key + '/' + new URL(value, referer).pathname), index,
          resourcePolicy: 'sessionOnly', width: null, height: null, expiresAt: null, mimeType: null };
      });
      return { ...result, text: null, pages };
    },
  };
}
