/* @mgread-source-v1
{
  "id": "org.mgread.hgeme",
  "displayName": "无名小站",
  "version": "1.0.13",
  "pluginApi": 1,
  "icon": { "mediaType": "image/png", "encoding": "base64" },
  "sourceUrl": "https://www.hgeme.com/",
  "contentKinds": ["video"],
  "account": { "version": 1, "mode": "form" },
  "description": "在「我的」或发现页登录官网，查看站内收藏，浏览电影、剧集和动漫。选择磁力资源后由支持 BT 的 MgRead 版本解析播放。",
  "r18": false
}
*/

// Discovery and the form account share the existing site WebView. Project
// identity only on account calls. Credentials never leave the website.
const origin = 'https://www.hgeme.com';
const categories = new Map([['mv', '电影'], ['tv', '剧集'], ['ac', '动漫']]);
const groupId = 'mgread.btih.v1';
const loginId = 'hgeme-login';
const verifyId = 'hgeme-verify';
const logoutId = 'hgeme-logout';
const favorites = 'favorites';
const loginMessage = '请在「我的」或发现页登录无名小站，完成后返回并刷新。';
let ctx;
let lastDetail;
let lastListing;
const pending = new Map();
const namedScores = new Map();

export function activate(context) {
  ctx = context;
  pending.clear();
  namedScores.clear();
  lastDetail = null;
  lastListing = null;
}

const text = value => typeof value === 'string' ? value.replace(/\s+/gu, ' ').trim() : '';
function check(ok) {
  if (!ok) throw new Error('无名小站请求或页面格式无效。');
}

function project(mode) {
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
  // After verification the phone site can show a restricted-content screen
  // with only an "立即登录" button. It is not an editable login form.
  if (/登录后访问受限内容|您正在查看受限内容，请登录后继续/u.test(message.slice(0, 600))) {
    return { login: true, prompt: true };
  }
  if (mode === 'gate') return null;
  const href = location.href;
  if (mode === 'account' || mode === 'favorites') {
    // The account menu is collapsed until the avatar is tapped. Its links
    // attest the session even when this layout omits the display name.
    const links = many('a[href]').filter(a => a.origin === location.origin && !a.closest('main'));
    const has = path => links.some(a => a.pathname === path);
    if (has('/user/login')) return has('/user/logout') ? { pending: 'account' } : { login: true };
    if (!has('/user/logout') || !has('/user/account')) return { pending: 'account' };
    if (mode === 'account') {
      const name = document.querySelector('#user_load .un0 b')?.textContent?.trim() || '';
      return { href, name, favorites: has('/user/favorite') };
    }
    if (!document.querySelector('main .favorite_head')) return { pending: 'favorites' };
    if (many('main .card-empty').some(node => visible(node) && node.innerText.trim() === '暂无内容')) {
      return { href, cards: [], next: null };
    }
  }
  if (mode === 'detail') {
    const heading = many('main h1, .movie-title, h1').find(visible);
    if (!heading) return null;
    const links = many('a[href^="magnet:" i]').filter(visible);
    const rows = links.map(a => {
      const row = a.closest('tr, li, .list-group-item, .magnet-item, .resource-item');
      const cells = row?.cells;
      const field = (selector, column) => pick(row, selector)?.innerText?.trim() || cells?.[column]?.innerText?.trim() || '';
      // On phones the release title and the magnet action are different
      // links. On desktop the same fields occupy separate table columns.
      const title = pick(row, 'p a.svg-tf, td:first-child a, .magnet-name, .resource-name, .name, .title');
      const label = [title?.title, title?.innerText, cells?.[0]?.innerText, a.title, a.innerText]
        .map(s => s?.trim()).find(s => s && !/^(?:磁力(?:链接|下载)?|下载|种子|离线)$|(?:magnet:|https?:\/\/)/iu.test(s));
      const hash = new URL(a.href).searchParams.getAll('xt').find(x => /^urn:btih:[a-f0-9]{40}$/i.test(x));
      return { hash: hash?.slice(9).toLowerCase() || '', name: label || '', size: field('.size, .magnet-size', 2),
        published: field('.bottom .end, .publish-time', 3), seeds: field('.seeds-num, .seeds, .seeders', 4),
        peers: field('.peers-num, .leechers', 5), completed: field('.completed-num, .completed', 6) };
    });
    const poster = many('main img, .movie-poster img').find(img => image(img).includes('/img' + location.pathname.replace(/\/$/, '') + '/'));
    const info = many('.content-top .content-rt p').filter(visible).map(p => p.innerText.trim());
    const ratings = many('.ratings-items .rating-main').filter(visible).map(block => {
      const parent = block.closest('.rating-rt-col, .rating-item');
      return { label: pick(parent, '.rating-name')?.innerText || '', score: pick(block, '.rating-score')?.innerText || '',
        votes: pick(block, '.rating-meta')?.innerText || '' };
    });
    return {
      href, rows, title: heading.innerText, cover: image(poster), info, ratings,
      quality: document.querySelector('.content-head .meta-tags')?.innerText || '',
      updated: document.querySelector('.content-head .otherbox')?.innerText?.match(/更新于\s*(.+)/u)?.[1] || '',
      description: document.querySelector('main .movie-summary .summary, main .movie-summary')?.innerText || '',
      empty: /暂无磁力|暂无资源|没有磁力|磁力\s*0\b/u.test(document.querySelector('main')?.innerText || '')
    };
  }
  const anchors = many(mode === 'favorites' ? 'main a[href]' : 'a[href]');
  const cards = anchors.filter(a => /^\/(?:mv|tv|ac)\/[\w-]+\/?$/.test(a.pathname) && visible(a)).map(a => {
    const img = pick(a, 'img');
    const field = selector => pick(a, selector)?.innerText?.trim() || '';
    const name = field('.card-title, .carousel-title, .content h3') || pick(a.closest('.v5d'), 'a.d16')?.innerText ||
      a.title || img?.alt || a.innerText?.trim();
    const search = field('.int');
    const rating = search.match(/评分[：:]\s*([^\n]+)/u)?.[1] || '';
    return { path: a.pathname.replace(/\/$/, ''), origin: a.origin, name, cover: image(img), wide: a.classList.contains('carousel-link'),
      facts: field('.card-tags') || field('.int p'), rating: field('.card-score'), heat: field('.card-hot'),
      douban: field('.douban-score, .card-douban') || rating.match(/豆瓣\s*([\d.]+)/u)?.[1] || '',
      imdb: field('.imdb-score, .card-imdb') || rating.match(/IMDb\s*([\d.]+)/iu)?.[1] || '',
      quality: field('.card-badge.is-quality'), status: field('.card-status'),
      magnets: field('.card-badge.is-bt'), shares: field('.card-badge.is-wp'), streams: field('.card-badge.is-play'),
      description: field('.carousel-desc') || search.match(/主演[：:][^\n]+/u)?.[0] || '' };
  }).filter(card => card.name && card.origin === location.origin);
  const next = anchors.find(a => (a.rel === 'next' || a.getAttribute('aria-label') === '下一页' ||
    a.innerText?.trim() === '下一页') && visible(a));
  if (!cards.length) {
    if (mode === 'favorites' || !/暂无数据|没有找到|未找到|暂无结果|没有搜索到/u.test(message)) {
      return { pending: message ? 'content' : 'blank' };
    }
  }
  return { href, cards, next: next?.href || null };
}

async function read(url, mode = 'list', progress = {}) {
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
      if (current && loginRoute(new URL(current))) {
        // A login redirect may itself be stopped by a challenge.
        const gate = await page.executeJavaScript('return (' + project.toString() + ')("gate");').catch(() => null);
        return gate?.verify ? gate : { login: true };
      }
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
      const data = await page.executeJavaScript('return (' + project.toString() + ')(' + JSON.stringify(mode) + ');');
      if (data?.login) return data;
      if (data?.verify) return data;
      if (data && !data.pending) {
        progress.step = '核对页面';
        const actual = new URL(data.href);
        const wanted = new URL(url);
        check(actual.origin === origin && actual.pathname.replace(/\/$/, '') === wanted.pathname.replace(/\/$/, '') &&
          actual.searchParams.get('q') === wanted.searchParams.get('q') &&
          actual.searchParams.get('page') === wanted.searchParams.get('page'));
        if (mode !== 'detail' || data.rows.length || data.empty) return data;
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
    namedScores.clear();
    if (snapshot.verify) progress.verify = true;
    return null;
  }
  return snapshot;
}

function needLogin() {
  return ctx.errors.raise({ code: 'interaction_required', message: loginMessage });
}

function loginButton(verify, description = '完成网页登录后，关闭网页并刷新账号。') {
  return {
    type: 'formDialog', id: verify ? verifyId : loginId,
    label: verify ? '网页验证' : '网页登录', title: '登录无名小站', direct: true,
    description, fields: [], requestLabel: null, submitLabel: '打开官网'
  };
}

async function identity() {
  const progress = {};
  try {
    const profile = await read(origin + '/', 'account', progress);
    if (profile) return { status: 'signedIn', profile };
    return { status: progress.verify ? 'unknown' : 'signedOut', verify: progress.verify };
  } catch (error) {
    if (error?.code === 'cancelled') throw error;
    // A visible login window, network error or changed menu does not mean
    // the user signed out. A later explicit refresh will recheck the site.
    return { status: 'unknown' };
  }
}

export const account = {
  async getState() {
    const { status, profile, verify } = await identity();
    if (!profile) return { status, components: [loginButton(verify)] };
    const name = text(profile.name);
    const components = name ? [{
      type: 'profileCard', id: 'hgeme-profile', name: name.slice(0, 80),
      avatarUrl: null, subtitle: null, badge: null, details: []
    }] : [];
    components.push({
      type: 'formDialog', id: logoutId, label: '退出登录', title: '退出无名小站？',
      description: '退出内置网页的当前账号。站内收藏和本地播放记录会保留。',
      fields: [], requestLabel: null, submitLabel: '退出登录'
    });
    const entries = profile.favorites ? [{ id: favorites, label: '站内收藏', target: favorites, icon: 'star' }] : [];
    return { status, components, entries };
  },
  async getPage(request) {
    const { target, collectionId, cursor } = request;
    check(target === favorites && ((collectionId == null && cursor == null) || (collectionId === favorites && cursor != null)));
    return collectionPage(request, '站内收藏');
  }
};

async function logout(dialog) {
  check(ctx.dialog && ['submit', 'cancel'].includes(dialog.action) && !Object.keys(dialog.values).length);
  const reply = (state, message, accountChanged = false) => ({
    kind: 'document', document: { components: [] },
    dialogReply: { state, message, retryAfterSeconds: 0, ...(accountChanged ? { accountChanged: true } : {}) }
  });
  if (dialog.action === 'cancel') return reply('done', '已取消。');
  const unconfirmed = () => reply('error', '暂时无法确认退出结果，请关闭网页并刷新账号。');
  const before = await identity();
  if (before.status === 'unknown') return unconfirmed();
  if (before.status === 'signedIn') {
    // Only an explicit confirmation may follow this site's logout link.
    // A redirect can interrupt navigation, so recheck before claiming success.
    try {
      await ctx.webview.withPage({ timeoutMs: 15000 }, page => page.navigate(origin + '/user/logout'));
    } catch (error) {
      if (error?.code === 'cancelled') throw error;
    }
    if ((await identity()).status !== 'signedOut') return unconfirmed();
  }
  return reply('done', '已退出无名小站。', true);
}

async function login(dialog) {
  check(ctx.dialog && [loginId, verifyId].includes(dialog.id) && ['submit', 'cancel'].includes(dialog.action));
  if (dialog.action === 'submit') {
    lastDetail = null;
    lastListing = null;
    namedScores.clear();
    await ctx.webview.withPage({ visible: true, timeoutMs: 65000 }, async page => {
      // Keep the original challenge/form and its in-progress inputs. A new
      // WebView may have been created since discovery if the old one was evicted.
      const inspect = async () => {
        const address = await page.getUrl().catch(() => null);
        if (!address || new URL(address).origin !== origin) return null;
        return page.executeJavaScript('return (' + project.toString() + ')("gate");').catch(() => null);
      };
      let state = await inspect();
      if (!state?.verify && !state?.login) {
        await page.navigate(origin + '/user/login');
        state = await inspect();
      }
      if (state?.verify) {
        // Leave verification to the user. Only follow the site's ordinary
        // sign-in prompt after it replaces the challenge in this same window.
        try {
          await page.waitForText({ text: '立即登录', timeoutMs: 40000 });
        } catch (error) {
          if (error?.code === 'timeout') return;
          throw error;
        }
        state = await inspect();
      }
      if (state?.prompt) await page.navigate(origin + '/user/login');
    });
  }
  // A direct form's "done" causes an immediate hidden discovery refresh,
  // interrupting the human verification that has only just opened.
  return { kind: 'document', document: { components: [] }, dialogReply: {
    state: dialog.action === 'submit' ? 'stay' : 'done',
    message: dialog.action === 'submit' ? '请在网页完成登录，关闭后刷新「我的」或发现页。' : '已取消。', retryAfterSeconds: 0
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

// Only two public values per film. Never request details while drawing the
// wall or keep whole search responses alive just to restore named scores.
function scoresFor(id, incoming, privateList = false) {
  const score = value => /^(?:10(?:\.0+)?|[0-9](?:\.\d+)?)$/u.test(text(value)) ? text(value) : '';
  const douban = score(incoming.douban);
  const imdb = score(incoming.imdb);
  if (privateList) return { douban, imdb };
  const now = Date.now();
  const prior = namedScores.get(id);
  if (prior && prior.until <= now) namedScores.delete(id);
  const current = namedScores.get(id);
  if (!douban && !imdb) return current || {};
  const entry = { douban: douban || current?.douban, imdb: imdb || current?.imdb, until: now + 30 * 60 * 1000 };
  namedScores.delete(id);
  namedScores.set(id, entry);
  if (namedScores.size > 512) namedScores.delete(namedScores.keys().next().value);
  return entry;
}

function list(data, privateList = false) {
  const entries = new Map();
  for (const card of data.cards) {
    const match = /^\/(mv|tv|ac)\/([\w-]+)$/.exec(card.path);
    if (card.origin !== origin || !match || !text(card.name)) continue;
    const id = match[1] + ':' + match[2];
    const previous = entries.get(id);
    if (!previous || (card.cover && (!previous.cover || !card.wide))) entries.set(id, card);
  }
  return [...entries].map(([id, card]) => {
    const item = summary(id, text(card.name), card.cover, card.wide);
    item.description = text(card.description) || null;
    // Mobile cards publish a single unlabelled score. Search and detail pages
    // can supply two named scores. Reuse those only for the same content ID.
    const { douban, imdb } = scoresFor(id, card, privateList);
    item.attributes = attributes([
      ['videoFacts', '影片信息', card.facts], ['quality', '画质', card.quality], ['episodeStatus', '更新', card.status],
      ['doubanRating', '豆瓣', douban], ['imdbRating', 'IMDb', imdb], ['rating', '评分', douban || imdb ? '' : card.rating],
      ['heat', '热度', card.heat], ['magnetCount', '磁力', card.magnets], ['shareCount', '网盘', card.shares],
      ['streamCount', '播放', card.streams]
    ]);
    return item;
  });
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
  const privateList = category === favorites;
  const url = new URL(privateList ? '/user/favorite' : category ? '/' + category : '/search', origin);
  if (!category) url.search = new URLSearchParams({ q: query, type: page === 1 ? '' : '0', mode: '1' }).toString();
  if (page > 1) url.searchParams.set('page', String(page));
  // The site returns 48 cards per category page. Continue within the same
  // verified page without reloading it for each smaller app-side batch.
  // A new session must never resume another user's cached favorites.
  const data = !privateList && offset && lastListing?.url === url.href && lastListing.until > Date.now()
    ? lastListing.data : await read(url.href, privateList ? 'favorites' : 'list');
  if (!data) return needLogin();
  if (!privateList && !offset) lastListing = { url: url.href, until: Date.now() + 30000, data };
  const all = list(data, privateList);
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
  if (request.dialog) return request.dialog.id === logoutId ? logout(request.dialog) : login(request.dialog);
  const { target, collectionId } = request;
  if (target == null) {
    check(request.cursor == null && collectionId == null);
    const progress = {};
    let data;
    let description = '在官网完成登录，返回后刷新发现页。';
    try {
      data = await read(origin + '/', 'list', progress);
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
      return { kind: 'document', document: { components: [loginButton(progress.verify, description)] } };
    }
    const components = [{ type: 'categoryCollection', id: 'channels', layout: 'chips',
      categories: [...categories].map(([id, title]) => ({ id, title, target: id, count: null, url: null, icon: 'video' })) }];
    // Mixed orientations intentionally fall back to the host's list view.
    // Keep the site's poster wall and wide features in separate collections.
    const items = home.slice(0, request.pageSize);
    const posters = items.filter(item => item.coverOrientation !== 'landscape').map(wrap);
    const wide = items.filter(item => item.coverOrientation === 'landscape').map(wrap);
    if (posters.length) components.push(section('home', '首页推荐', posters));
    if (wide.length) components.push(section('featured', '焦点推荐', wide));
    return { kind: 'document', document: { components } };
  }
  check(categories.has(target) && (collectionId == null || collectionId === target));
  return collectionPage(request, categories.get(target));
}

async function collectionPage(request, title) {
  const { target, collectionId } = request;
  const { items: entries, nextCursor } = await listing(request, null, target);
  const items = entries.map(wrap);
  const continuation = nextCursor ? { target, cursor: nextCursor } : null;
  if (collectionId != null) return { kind: 'append', collectionId, items, continuation };
  if (target === favorites && !items.length) {
    return { kind: 'document', document: { components: [{ type: 'text', id: 'favorites-empty', text: '暂无站内收藏' }] } };
  }
  return { kind: 'document', document: { components: [section(target, title, items, continuation)] } };
}

function attributes(fields) {
  return fields.filter(([, , value]) => text(value) && !/^[-—]+$/u.test(text(value)))
    .map(([key, label, value]) => ({ key, label, value: text(value) }));
}

function releaseAttributes(row) {
  const quality = text(row.name).match(/(?:^|[^0-9])((?:4320|2160|1440|1080|720|576|540|480)[pi]|[48]K)(?![a-z0-9])/iu)?.[1];
  return attributes([
    ['resolution', '清晰度', quality?.toUpperCase()], ['size', '大小', row.size], ['published', '发布', row.published],
    ['seeds', '做种', row.seeds], ['peers', '下载', row.peers], ['completed', '完成', row.completed]
  ]);
}

async function detailFor(id, refresh) {
  const path = pathFor(id);
  if (!refresh && lastDetail?.id === id && lastDetail.until > Date.now()) return lastDetail.data;
  if (pending.has(id)) return pending.get(id);
  const task = (async () => {
    const data = await read(origin + path, 'detail');
    if (!data) return needLogin();
    check(text(data.title));
    const releases = new Map();
    for (const row of data.rows) {
      if (!/^[0-9a-f]{40}$/.test(row.hash) || releases.has(row.hash)) continue;
      const title = text(row.name) || '磁力资源 ' + (releases.size + 1);
      releases.set(row.hash, { id: 'btih:' + row.hash, title, order: releases.size, url: null, volumeTitle: '磁力资源',
        wordCount: null, updatedAt: null, isLocked: false, attributes: releaseAttributes(row) });
    }
    const items = [...releases.values()];
    const ratings = {};
    const fields = [['quality', '画质', data.quality], ['discoveryUpdatedLabel', '更新', data.updated]];
    for (const { label, score, votes } of data.ratings) {
      if (!/^\d+(?:\.\d+)?%?$/u.test(text(score)) || !text(label)) continue;
      const source = text(label);
      if (source === '豆瓣') ratings.douban = text(score);
      if (source === 'IMDb') ratings.imdb = text(score);
      fields.push(['score' + fields.length, source, [source, text(score), text(votes)].filter(Boolean).join(' ')]);
    }
    for (const line of data.info) {
      const label = text(line).match(/^(导演|主演|类型|地区|语言|上映日期|片长|集数)[：:]/u)?.[1];
      if (label) fields.push(['info' + fields.length, label, line]);
    }
    scoresFor(id, ratings);
    const result = { detail: { ...summary(id, text(data.title), data.cover), description: text(data.description) || null,
      attributes: attributes(fields), aliases: [], catalogUrl: origin + path }, items };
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

/* @mgread-source-icon
iVBORw0KGgoAAAANSUhEUgAAALQAAAC0CAMAAAAKE/YAAAAA8FBMVEUAAACbm5ubm5ucnJybm5ubm5ubm5ubm5ubm5ubm5ub
m5ubm5ubm5ubm5uam5qampqampqampqampr////+/v7+/f36+vr29vb+7vXw8PDw5/Lq6urk4+Te3N/8zN/Y2NjR0NLKysr6
psjCwcLSq9G5ubmzsrP5i7irq6ujo6OcnJz4aqibm5uampqXl5eTk5Ove7uQkJD3PpmCe4d2bnz3JY+bRqv3FY1qYXH7Cov2
CoznCI9fVGj2AIj2AIDRCZNZTGKKIZ+5A5RMPVeID5ygA5mIBZyIAZyCAZxBMUx9AJk7KUcyGkAiATUHACMAAAJtc5lIAAAA
E3RSTlMAAgQVJjVCUmR1g42UnKi5zeT8J2Pl9AAADdJJREFUeNrs10uPokwUBmAuXtrpVm6CMUDQGAmSKiqVmUUvvsUkrgwg
///ffFV1cJweiqSnu9CexLMRLyEPb845oPaoRz3qUY/6VOma3pb2L5SuG4be+egL45n3cmCaI1Gmaf768gvCdQCbk6dvC9tx
HNfF2HVdx7Gtl9l0JL79WomDeDR9thzMysU5cuEAISwO7MVsbHD3V2GL/EYzizlRjl1e+Frwntudl8n93VeyObO5E7QI5VCo
fUHtV8I95mztvsVTG89BDF5cEEJ5kctrgRGjX+DW1Lhn2kCeWsBhMlQQStAh3W2SJI6jKI7jZLPbZ3lBaYHBjRF2Zua92NAY
ExtjDGIGPuw30XrlLZdeW+IgWIXJLsOUXNyMzdK+i9pgZAsQiGVZZJtwBVL/TcEVBOtkn3P3lX3jsCFmc34hE5ptQ7/1LjvF
P+Vw5i7ohW2Pbxs2xDx1LmSSxoEAA1FeEHm4Q7Ro2c/G7fYImI0Fxi15HzGORCx3r7c5RZyNsTPRbneP1A1tDDHnBc0iHvLy
ncX7ZLUtSI4Ee3azpc3CmboiZkQPid9L7meHe1pA2HNokVuYv2EsYi62bF8A+S/ZcUYhbNsE9eDmObQGzcK/JwN76QVb2CPY
GYN6WLNhidbAdB/A+H2keNiICLU7GVptaKYNrUE2H4v52iNhRqGxp6AeMGcwk0N4HcCPhh3sKBpYDf1steY1xPw5tbelCPET
DtshczBnq0+bYR43oHZHg6l17VmYaRooMEPYCcFc7ZiaPtAQPkHOYFamhn3NMhnEPHaxy3sDzKrUG9ghL4OgdbE4UJHDDKpT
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
*/
