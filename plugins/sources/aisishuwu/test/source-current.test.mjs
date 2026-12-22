/** 新版访客 API 的公开书号、目录与分页回归。 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { collectDiscoveryContent, collectDiscoveryContinuations, createSourceTestHarness } from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';

const first = {
  id: 42, book_no: 810042, title: '测试小说', cover_url: '/api/v1/media/test-cover', category_id: 25,
  author: { pen_name: '测试作者' }, synopsis: '测试简介', word_count: 5050, chapter_count: 5,
  has_paid_chapters: true, free_chapter_count: 4, tags: [{ name: '旅途' }],
};
const books = [first, { ...first, id: 43, book_no: 810043, title: '另一作品' }];
const chapters = [
  { chapter_no: 920042, display_title: '第1章 开篇', is_free: true, published_at: '2026-11-26T18:00:00+08:00' },
  { chapter_no: 920043, display_title: '第2章 行程', is_free: true },
  { chapter_no: 920044, title: '第3章 后续', is_free: false, is_unlocked: false },
  { chapter_no: 920045, title: '第4章 官网章节', is_free: true },
  { chapter_no: 920046, title: '第5章 官网章节', is_free: true },
];
const request = (target, extra = {}) => ({ target, cursor: null, collectionId: null, pageSize: 1, ...extra });
const ok = (data) => Response.json({ code: 200, data });

async function fixture(t, webview) {
  const requests = [];
  const harness = await createSourceTestHarness({
    plugin: webview === undefined ? plugin : {
      ...plugin, activate: (context) => plugin.activate({ ...context, webview }),
    },
    pluginId: 'org.mgread.aisishuwu', version: '0.2.24',
    fetch: async (input) => {
      const url = new URL(input);
      requests.push(url);
      switch (url.pathname) {
        case '/api/v1/categories': return ok([
          { id: 25, name: '科幻', slug: 'legacy-71', is_active: true },
          { id: 31, name: '历史', slug: 'history', is_active: true },
        ]);
        case '/api/v1/books': {
          const page = Number(url.searchParams.get('page'));
          return ok({ books: page === 1 ? books : [{ ...first, id: 44, book_no: 810044 }], page, total: 3, total_pages: 2 });
        }
        case '/api/v1/search/books': {
          const items = url.searchParams.get('q') === '测试小说' ? [books[1], first] : [];
          return Response.json({ code: 0, data: { items, page: 1, total: items.length, total_pages: items.length ? 1 : 0 } });
        }
        case '/api/v1/books/by-no/810042': return ok({ id: 42, book_no: 810042 });
        case '/api/v1/books/42': return ok(first);
        case '/novel/42.html': return new Response(null, { status: 301, headers: { Location: '/books/810042' } });
        case '/novel/43.html': return new Response(null, { status: 301, headers: { Location: 'https://example.com/books/810042' } });
        case '/novel/44.html': return new Response(null, { status: 404 });
        case '/api/v1/books/42/chapters': return ok(chapters);
        case '/api/v1/chapters/920042': return ok({
          chapter: { book_id: 42, ...chapters[0] }, can_read: true, content: '<p>第一段<br>换行</p><p>第二段</p><script>ignore()</script>',
        });
        case '/api/v1/chapters/920043': return ok({ chapter: { book_id: 43, ...chapters[1] }, can_read: true, content: '<p>其他作品</p>' });
        case '/api/v1/chapters/920044': return ok({ chapter: { book_id: 42, ...chapters[2] }, can_read: false, content: '' });
        case '/api/v1/chapters/920045':
        case '/api/v1/chapters/920046':
        case '/api/v1/chapters/920048': return Response.json({ code: 'READER_TICKET_REQUIRED' }, { status: 403 });
        case '/api/v1/chapters/920047': return Response.json({ code: 'ACCESS_DENIED' }, { status: 403 });
        case '/search': return new Response('<div class="filter-line"><span class="filter-label">热门搜索</span><button class="filter-option">旅途</button></div>');
        default: throw new Error(`Unexpected request ${url.pathname}`);
      }
    },
  });
  t.after(harness.cleanup);
  return { requests, resourceRequests: harness.resourceRequests };
}

test('maps the legacy category to the new site and exhausts each page before advancing', async (t) => {
  const { requests, resourceRequests } = await fixture(t);
  const root = await plugin.discover(request(null));
  assert.ok(collectDiscoveryContent(root).length > 0);
  const target = await plugin.discover(request('browse:71:word'));
  assert.equal(target.document.components[0].groups[0].selectedOptionId, '71');
  assert.equal(target.document.components[0].groups[1].selectedOptionId, 'word');
  const [next] = collectDiscoveryContinuations(target);
  const inside = await plugin.discover(request(next.target, next));
  const [after] = collectDiscoveryContinuations(inside);
  const following = await plugin.discover(request(after.target, after));
  assert.deepEqual([target, inside, following].flatMap(collectDiscoveryContent).map((book) => book.id), [
    'novel:book:810042', 'novel:book:810043', 'novel:book:810044',
  ]);
  assert.deepEqual(collectDiscoveryContinuations(following), []);
  assert.deepEqual(requests.filter((url) => url.searchParams.get('category_id') === '25')
    .map((url) => [url.searchParams.get('sort_by'), url.searchParams.get('page')]), [['word_count', '1'], ['word_count', '2']]);
  assert.ok(resourceRequests.every((cover) => cover.url === 'https://www.alicesw.com/api/v1/media/test-cover'));
});

test('reads one stable public book and its complete catalog with guest access checks', async (t) => {
  const { requests } = await fixture(t);
  const query = '测试小说';
  const search = await plugin.search({ query, cursor: null, pageSize: 1 });
  const id = search.items[0].id;
  assert.equal(id, 'novel:book:810042');
  assert.equal((await plugin.search({ query, cursor: search.nextCursor, pageSize: 1 })).items[0].id, 'novel:book:810043');
  assert.equal((await plugin.search({ query: '没有命中', cursor: null, pageSize: 5 })).nextCursor, null);
  assert.deepEqual((await plugin.searchSuggestions({ cursor: null, pageSize: 3 })).items, [{ query: '旅途', metric: null }]);

  const [detail, catalog] = await Promise.all([plugin.getDetail({ id }), plugin.getChapters({ id })]);
  assert.equal(detail.url, 'https://www.alicesw.com/books/810042');
  assert.equal(detail.access, 'mixed');
  assert.deepEqual(detail.categories, ['科幻']);
  assert.deepEqual(catalog.items.map(({ order, isLocked }) => [order, isLocked]), [[0, false], [1, false], [2, true], [3, false], [4, false]]);
  assert.equal(requests.filter((url) => url.pathname === '/api/v1/books/by-no/810042').length, 1);
  const [free, foreign, locked] = catalog.items;
  assert.equal((await plugin.getContent({ id, chapterId: free.id })).text, '第一段\n换行\n\n第二段');
  await assert.rejects(plugin.getContent({ id, chapterId: foreign.id }), /章节身份不一致/u);
  await assert.rejects(plugin.getContent({ id, chapterId: locked.id }), /未向访客开放/u);
});

test('resolves old bookshelf IDs only through same-site book redirects', async (t) => {
  const { requests } = await fixture(t);
  const id = 'novel:42';
  const [detail, catalog] = await Promise.all([plugin.getDetail({ id }), plugin.getChapters({ id })]);
  assert.equal(detail.id, id);
  assert.equal(detail.catalogUrl, 'https://www.alicesw.com/books/810042');
  assert.equal(catalog.items.length, 5);
  const firstChapter = await plugin.getContent({ id, chapterId: catalog.items[0].id });
  assert.equal(firstChapter.chapterId, catalog.items[0].id);
  assert.equal(requests.filter((url) => url.pathname === '/novel/42.html').length, 1);
  await assert.rejects(plugin.getDetail({ id: 'novel:43' }), /重新搜索/u);
  await assert.rejects(plugin.getDetail({ id: 'novel:44' }), /重新搜索/u);
  await assert.rejects(plugin.getContent({ id, chapterId: 'chapter:legacy' }), /从作品新目录/u);
});

test('reads chapter pages through the shared WebView only when the API requires a reader session', async (t) => {
  let currentUrl;
  const events = [];
  const rendered = new Set();
  const page = {
    async navigate(url) {
      currentUrl = url;
      events.push(`navigate:${new URL(url).pathname}`);
    },
    async executeJavaScript(script) {
      const url = currentUrl;
      await new Promise((resolve) => setImmediate(resolve));
      const loading = !rendered.has(url);
      rendered.add(url);
      if (!loading) events.push(`read:${new URL(url).pathname}`);
      const body = {
        getClientRects: () => [{}],
        innerText: '第一段\n\n第二段',
        closest: () => ({ querySelector: () => ({ textContent: '官网章节' }) }),
      };
      const document = {
        querySelector: () => loading ? null : body,
        querySelectorAll: () => [],
      };
      return new Function('document', 'location', 'getComputedStyle', script)(document, new URL(url), () => ({ visibility: 'visible' }));
    },
  };
  await fixture(t, { async open() { return page; } });
  const id = 'novel:book:810042';
  const chapterIds = ['chapter:read:920045', 'chapter:read:920046'];
  const results = await Promise.all(chapterIds.map((chapterId) => plugin.getContent({ id, chapterId })));
  assert.deepEqual(results.map((chapter) => chapter.chapterId), chapterIds);
  assert.ok(results.every((chapter) => chapter.text === '第一段\n\n第二段' && chapter.title === '官网章节'));
  assert.deepEqual(events, ['navigate:/read/920045', 'read:/read/920045', 'navigate:/read/920046', 'read:/read/920046']);
  await assert.rejects(plugin.getContent({ id, chapterId: 'chapter:read:920047' }), { code: 'source_access_blocked' });
  assert.equal(events.length, 4);
});

test('rejects a chapter outside the catalog and refuses a redirected reader page', async (t) => {
  let opened = 0;
  await fixture(t, { async open() {
    opened++;
    return {
      async navigate() {},
      async executeJavaScript() { return { url: 'https://www.alicesw.com/read/920048', title: '其他作品', text: '正文' }; },
    };
  } });
  const id = 'novel:book:810042';
  await assert.rejects(plugin.getContent({ id, chapterId: 'chapter:read:920048' }), /目录未包含本章/u);
  assert.equal(opened, 0);
  await assert.rejects(plugin.getContent({ id, chapterId: 'chapter:read:920045' }), /地址与请求章节不一致/u);
  assert.equal(opened, 1);
});

test('keeps host errors distinct from an explicit chapter lock and releases the legacy queue', async (t) => {
  let code;
  await fixture(t, { async open() {
    return { async navigate() { throw Object.assign(new Error('WebView failed'), { code }); } };
  } });
  for (code of ['timeout', 'unsupported', 'cancelled', 'interaction_required']) {
    await assert.rejects(plugin.getContent({ id: 'novel:book:810042', chapterId: 'chapter:read:920045' }), { code });
  }
});

test('guest rereads normalize only complete moving reader markers in the official snapshot', async (t) => {
  const original = '甲\u200b\u200c\u200d\u2063\n\n乙' + '\u200b'.repeat(256);
  const marker = '\u2063'.repeat(3) + '\u200c\u200b'.repeat(128) + '\u2063'.repeat(3);
  const samples = [marker + original, original + marker, original + marker.slice(1)];
  await fixture(t, {
    async withPage(options, action) {
      assert.equal(options.network, 'source');
      let url;
      return action({
        async navigate(target) { url = target; },
        async executeJavaScript(script) {
          const body = { getClientRects: () => [{}], closest: () => null, innerText: samples.shift() };
          const dom = { querySelector: () => body, querySelectorAll: () => [] };
          return new Function('document', 'location', 'getComputedStyle', script)(dom, new URL(url), () => ({ visibility: 'visible' }));
        },
      });
    },
  });
  for (const expected of [original, original, original + marker.slice(1)]) {
    const result = await plugin.getContent({ id: 'novel:book:810042', chapterId: 'chapter:read:920045' });
    assert.equal(result.text, expected);
  }
});

test('uses the host page lease for an official reader chapter when available', async (t) => {
  let count = 0;
  await fixture(t, {
    async open() { throw new Error('legacy page should not be acquired'); },
    async withPage(options, read) {
      count++;
      assert.ok(options.timeoutMs > 0);
      let url;
      return read({
        async navigate(value) { url = value; },
        async executeJavaScript() { return { url, text: '会话内正文', title: '章节' }; },
      });
    },
  });
  const result = await plugin.getContent({ id: 'novel:book:810042', chapterId: 'chapter:read:920045' });
  assert.equal(result.text, '会话内正文');
  assert.equal(count, 1);
});
