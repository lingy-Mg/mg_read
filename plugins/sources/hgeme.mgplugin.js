/* @mgread-source-v1
{
  "id": "org.mgread.hgeme",
  "displayName": "无名小站",
  "version": "1.0.4",
  "pluginApi": 1,
  "sourceUrl": "https://www.hgeme.com/",
  "contentKinds": ["video"],
  "description": "在内置网页登录，浏览电影、剧集和动漫。先选磁力资源，再由支持 BT 的 MgRead 版本解析文件并播放。",
  "r18": false
}
*/

// The host WebView owns the website session. Only the visible catalog and
// canonical public BTIH leave the page, never credentials or signed seed URLs.
const origin = 'https://www.hgeme.com';
const categories = new Map([['mv', '电影'], ['tv', '剧集'], ['ac', '动漫']]);
const groupId = 'mgread.btih.v1';
const loginId = 'hgeme-login';
const verifyId = 'hgeme-verify';
const loginMessage = '请在无名小站发现页点击「网页登录」，登录完成后返回并刷新。';
let ctx;
let lastDetail;
let lastListing;
const pending = new Map();

export function activate(context) {
  ctx = context;
  pending.clear();
  lastDetail = null;
  lastListing = null;
}

const text = value => typeof value === 'string' ? value.replace(/\s+/gu, ' ').trim() : '';
function check(ok) {
  if (!ok) throw new Error('无名小站请求或页面格式无效。');
}

function project(detail, gateOnly = false) {
  const pick = (node, selector) => node?.querySelector(selector);
  const image = node => node?.getAttribute('data-src') || node?.getAttribute('data-original') || node?.getAttribute('src') || '';
  const many = selector => Array.from(document.querySelectorAll(selector));
  const visible = node => node.getClientRects().length > 0 && getComputedStyle(node).visibility !== 'hidden';
  const message = document.body?.innerText?.trim() || '';
  // Login, search and detail can all display a challenge over a populated
  // mobile page. Inspect it before projecting any catalog information.
  if (many('#challenge-running, #challenge-stage, #challenge-form, .cf-turnstile, iframe[src*="challenges.cloudflare.com"], iframe[src*="captcha"]').some(visible) ||
      /人机验证|浏览器验证|安全验证|请验证您是真人|验证您是人类|正在验证您|verify (?:that )?you are human|checking your browser/iu.test(message.slice(0, 1200)) ||
      /^(?:just a moment|attention required|请稍候|正在进行安全检查)/iu.test(document.title || '')) return { verify: true };
  if (many('form input[name="password"], input[type="password"]').some(visible) ||
      /^\/user\/(?:login|logout)\/?$/.test(location.pathname) ||
      /请先登录|登录后才能|用户名\/邮件地址|登录已过期|尚未登录/u.test(message.slice(0, 600))) {
    return { login: true };
  }
  if (gateOnly) return null;
  const href = location.href;
  if (detail) {
    const heading = many('main h1, .movie-title, h1').find(visible);
    if (!heading) return null;
    const links = many('a[href^="magnet:" i]').filter(visible);
    const rows = links.map(a => {
      const row = a.closest('tr, li, .list-group-item, .magnet-item, .resource-item');
      const cells = row?.cells;
      const field = selector => pick(row, selector)?.innerText?.trim();
      const label = a.title || field('.name, .title, .magnet-name') || cells?.[0]?.innerText?.trim() || a.innerText?.trim();
      const hash = new URL(a.href).searchParams.getAll('xt').find(x => /^urn:btih:[a-f0-9]{40}$/i.test(x));
      return { hash: hash?.slice(9).toLowerCase(), name: label || '',
        size: field('.size, .magnet-size') || cells?.[2]?.innerText?.trim() || '',
        seeds: field('.seeds, .seeders') || cells?.[4]?.innerText?.trim() || '' };
    });
    const poster = many('main img, .movie-poster img').find(img => image(img).includes('/img' + location.pathname.replace(/\/$/, '') + '/'));
    return {
      href, rows, title: heading.innerText, cover: image(poster),
      description: document.querySelector('main .movie-summary .summary, main .movie-summary')?.innerText || '',
      empty: /暂无磁力|暂无资源|没有磁力|磁力\s*0\b/u.test(document.querySelector('main')?.innerText || '')
    };
  }
  const anchors = many('a[href]');
  const cards = anchors.filter(a => /^\/(?:mv|tv|ac)\/[\w-]+\/?$/.test(a.pathname) && visible(a)).map(a => {
    const img = pick(a, 'img');
    const name = pick(a.closest('.v5d'), 'a.d16')?.innerText || a.title || img?.alt || a.innerText?.trim();
    return { path: a.pathname.replace(/\/$/, ''), origin: a.origin, name, cover: image(img), wide: a.classList.contains('carousel-link') };
  }).filter(card => card.name && card.origin === location.origin);
  const next = anchors.find(a => (a.rel === 'next' || a.getAttribute('aria-label') === '下一页' ||
    a.innerText?.trim() === '下一页') && visible(a));
  if (!cards.length) {
    if (!/暂无数据|没有找到|未找到|暂无结果|没有搜索到/u.test(message)) {
      return { pending: message ? 'content' : 'blank' };
    }
  }
  return { href, cards, next: next?.href || null };
}

async function read(url, detail = false, progress = {}) {
  if (!ctx.webview?.withPage) return ctx.errors.raise({ code: 'interaction_required', message: loginMessage });
  progress.step = '打开内置网页';
  const snapshot = await ctx.webview.withPage({ timeoutMs: 25000 }, async page => {
    // The unauthenticated landing page can redirect twice before the
    // original navigation completes. Only accept this site's login routes.
    const loginRoute = current => current.origin === origin && /^\/user\/(login|logout)\/?$/.test(current.pathname);
    progress.step = '访问网站';
    try {
      await page.navigate(url);
    } catch (error) {
      const current = await page.getUrl().catch(() => null);
      if (current && loginRoute(new URL(current))) return { login: true };
      throw error;
    }
    const deadline = Date.now() + (url === origin + '/' ? 5000 : 10000);
    let emptyAt;
    do {
      progress.step = '检查页面地址';
      const address = await page.getUrl();
      if (!address || address === 'about:blank') {
        await new Promise(resolve => setTimeout(resolve, 200));
        continue;
      }
      const current = new URL(address);
      check(current.origin === origin);
      // WebView executes an async function body, not a standalone expression.
      progress.step = '读取网页';
      const data = await page.executeJavaScript('return (' + project.toString() + ')(' + detail + ');');
      if (data?.login) return data;
      if (data?.verify) return data;
      if (data && !data.pending) {
        progress.step = '核对页面';
        const actual = new URL(data.href);
        const wanted = new URL(url);
        check(actual.origin === origin && actual.pathname.replace(/\/$/, '') === wanted.pathname.replace(/\/$/, '') &&
          actual.searchParams.get('q') === wanted.searchParams.get('q') &&
          actual.searchParams.get('page') === wanted.searchParams.get('page'));
        if (!detail || data.rows.length || data.empty) return data;
        emptyAt ??= Date.now();
        if (Date.now() - emptyAt > 2500) break;
      }
      progress.step = data?.pending === 'blank' ? '载入网站页面' : '等待影片列表';
      await new Promise(resolve => setTimeout(resolve, 200));
    } while (Date.now() < deadline);
    throw new Error('无名小站尚未加载资源，请稍后刷新。');
  });
  if (snapshot.login || snapshot.verify) {
    lastDetail = null;
    lastListing = null;
    if (snapshot.verify) progress.verify = true;
    return null;
  }
  return snapshot;
}

function needLogin() {
  return ctx.errors.raise({ code: 'interaction_required', message: loginMessage });
}

async function login(dialog) {
  check(ctx.dialog && [loginId, verifyId].includes(dialog.id) && ['submit', 'cancel'].includes(dialog.action));
  if (dialog.action === 'submit') {
    lastDetail = null;
    lastListing = null;
    await ctx.webview.withPage({ visible: true }, async page => {
      // Keep the original challenge/form and its in-progress inputs. A new
      // WebView may have been created since discovery if the old one was evicted.
      const address = await page.getUrl().catch(() => null);
      if (address && new URL(address).origin === origin) {
        const state = await page.executeJavaScript('return (' + project.toString() + ')(false, true);').catch(() => null);
        if (state?.verify || state?.login) return;
      }
      await page.navigate(origin + (dialog.id === verifyId ? '/' : '/user/login'));
    });
  }
  // A direct form's "done" causes an immediate hidden discovery refresh,
  // interrupting the human verification that has only just opened.
  return { kind: 'document', document: { components: [] }, dialogReply: {
    state: dialog.action === 'submit' ? 'stay' : 'done',
    message: dialog.action === 'submit' ? '请在网页完成验证和登录，返回后刷新发现页。' : '已取消。', retryAfterSeconds: 0
  } };
}

function cover(value) {
  let url;
  try { url = new URL(value, origin); } catch { return null; }
  if (url.origin !== 'https://img.1234cdn.com' || url.username || url.password || url.search || url.hash ||
      !/^\/img\/(?:mv|tv|ac)\/[\w-]+\/[\w.-]+\.(?:webp|jpg|png|avif)$/i.test(url.pathname)) return null;
  return ctx.resource.proxy({ kind: 'image', url: url.href, headers: {
    Referer: origin + '/', 'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/152.0.0.0 Mobile Safari/537.36'
  } });
}

function pathFor(id) {
  const match = /^(mv|tv|ac):([a-zA-Z0-9_-]+)$/.exec(id);
  check(match);
  return '/' + match[1] + '/' + match[2];
}

function summary(id, title, image, wide = false) {
  return {
    id, title, contentKind: 'video', coverOrientation: wide ? 'landscape' : 'portrait', author: null,
    url: origin + pathFor(id), coverUrl: cover(image), description: null, language: 'zh-CN',
    status: 'unknown', access: 'unknown', wordCount: null, chapterCount: null, publishedAt: null,
    updatedAt: null, latestChapter: null, categories: [categories.get(id.split(':')[0])], tags: [], attributes: []
  };
}

function list(data) {
  const entries = new Map();
  for (const card of data.cards) {
    const match = /^\/(mv|tv|ac)\/([\w-]+)$/.exec(card.path);
    if (card.origin !== origin || !match || !text(card.name)) continue;
    const id = match[1] + ':' + match[2];
    const previous = entries.get(id);
    if (!previous || (card.cover && (!previous.cover || !card.wide))) entries.set(id, card);
  }
  return [...entries].map(([id, card]) => summary(id, text(card.name), card.cover, card.wide));
}

function nextPage(data, query, category) {
  if (!data.next) return null;
  const next = new URL(data.next, origin);
  const here = new URL(data.href);
  const page = Number(next.searchParams.get('page'));
  if (next.origin !== origin || next.pathname !== here.pathname || !Number.isSafeInteger(page) ||
      page !== Number(here.searchParams.get('page') || '1') + 1) return null;
  if (!category && next.searchParams.get('q') !== query) return null;
  return page;
}

// A cursor names the query/category and an offset within the real site page.
// Remote pagination is advanced only when an actual next-page link exists.
async function listing({ cursor, pageSize }, query, category) {
  const scope = category || 'search:' + query;
  const [key, page, offset] = cursor == null ? [scope, 1, 0] : JSON.parse(cursor);
  check(key === scope && Number.isSafeInteger(page) && page > 0 && Number.isSafeInteger(offset) && offset >= 0);
  const url = new URL(category ? '/' + category : '/search', origin);
  if (!category) url.search = new URLSearchParams({ q: query, type: page === 1 ? '' : '0', mode: '1' }).toString();
  if (page > 1) url.searchParams.set('page', String(page));
  // The site returns 48 cards per category page. Continue within the same
  // verified page without reloading it for each smaller app-side batch.
  const data = offset && lastListing?.url === url.href && lastListing.until > Date.now()
    ? lastListing.data : await read(url.href);
  if (!data) return needLogin();
  if (!offset) lastListing = { url: url.href, until: Date.now() + 30000, data };
  const all = list(data);
  const items = all.slice(offset, offset + pageSize);
  const end = offset + items.length;
  const next = end < all.length ? [scope, page, end] : [scope, nextPage(data, query, category), 0];
  return { items, nextCursor: next[1] && items.length ? JSON.stringify(next) : null };
}

export async function search(request) {
  const query = text(request.query);
  if (!query) return { items: [], nextCursor: null, totalCount: 0 };
  return { ...await listing(request, query, null), totalCount: null };
}
export async function searchSuggestions() { return { items: [], nextCursor: null }; }

function section(id, title, items, continuation = null) {
  return { type: 'section', id: id + '-section', title, subtitle: null, icon: 'video', children: [
    { type: 'contentCollection', id, layout: 'coverGrid', items, continuation }
  ] };
}
const wrap = content => ({ content, rank: null, metric: null, recommendation: null });

export async function discover(request) {
  if (request.dialog) return login(request.dialog);
  const { target, collectionId } = request;
  if (target == null) {
    check(request.cursor == null && collectionId == null);
    const progress = {};
    let data;
    let description = '在官网完成登录，返回后刷新发现页。';
    try {
      data = await read(origin + '/', false, progress);
    } catch (error) {
      // A failed first navigation must not make the official login entry
      // inaccessible. Leave cancellations and missing capabilities intact.
      if (!ctx.dialog || /(?:^|_)unsupported$/.test(error?.code) ||
          ['cancelled', 'interaction_required', 'source_access_blocked'].includes(error?.code)) throw error;
      lastDetail = null;
      description = progress.step + '未完成。请检查网络，或打开官网确认登录后刷新。';
    }
    // An empty shell or a search-style "no results" message cannot confirm
    // a successful login (also used by the app's Cookie import check).
    const home = data && list(data);
    if (!home?.length) {
      if (!ctx.dialog) return needLogin();
      if (progress.verify) description = '请到官网完成验证，返回后刷新发现页。';
      return { kind: 'document', document: { components: [{
        type: 'formDialog', id: progress.verify ? verifyId : loginId,
        label: progress.verify ? '网页验证' : '网页登录', title: '登录无名小站', direct: true,
        description, fields: [], requestLabel: null, submitLabel: '打开官网'
      }] } };
    }
    const components = [{ type: 'categoryCollection', id: 'channels', layout: 'chips',
      categories: [...categories].map(([id, title]) => ({ id, title, target: id, count: null, url: null, icon: 'video' })) }];
    const items = home.slice(0, Math.min(10, request.pageSize)).map(wrap);
    if (items.length) components.push(section('home', '首页推荐', items));
    return { kind: 'document', document: { components } };
  }
  check(categories.has(target) && (collectionId == null || collectionId === target));
  const { items: entries, nextCursor } = await listing(request, null, target);
  const items = entries.map(wrap);
  const continuation = nextCursor ? { target, cursor: nextCursor } : null;
  if (collectionId != null) return { kind: 'append', collectionId, items, continuation };
  return { kind: 'document', document: { components: [section(target, categories.get(target), items, continuation)] } };
}

async function detailFor(id, refresh) {
  const path = pathFor(id);
  if (!refresh && lastDetail?.id === id && lastDetail.until > Date.now()) return lastDetail.data;
  if (pending.has(id)) return pending.get(id);
  const task = (async () => {
    const data = await read(origin + path, true);
    if (!data) return needLogin();
    check(text(data.title));
    const releases = new Map();
    for (const row of data.rows) {
      if (!/^[0-9a-f]{40}$/.test(row.hash) || releases.has(row.hash) || !text(row.name)) continue;
      const prefix = [text(row.size), /^[0-9]+$/.test(row.seeds) ? '做种 ' + row.seeds : ''].filter(Boolean);
      const title = [...prefix, text(row.name)].join(' · ');
      releases.set(row.hash, { id: 'btih:' + row.hash, title, order: releases.size, url: null, volumeTitle: '磁力资源',
        wordCount: null, updatedAt: null, isLocked: false, attributes: [] });
    }
    const items = [...releases.values()];
    const result = { detail: { ...summary(id, text(data.title), data.cover), description: text(data.description) || null,
      aliases: [], catalogUrl: origin + path }, items };
    lastDetail = { id, until: Date.now() + 30000, data: result };
    return result;
  })();
  pending.set(id, task);
  try { return await task; } finally { pending.delete(id); }
}

export async function getDetail({ id, refresh }) { return (await detailFor(id, refresh)).detail; }
export async function getChapters({ id, groupId: requested, refresh }) {
  check(requested == null || requested === groupId);
  const { items } = await detailFor(id, refresh);
  return { items, groups: items.length ? [{ id: groupId, title: '磁力资源', order: 0, episodes: items }] : [] };
}
export async function getContent() {
  // Old hosts and background downloaders cannot open a release as an HTTP episode.
  ctx.errors.raise({ code: 'source_media_resolution_failed', message: '请在支持 BT 的 MgRead 详情页选择磁力资源，再选要播放的文件。' });
}
