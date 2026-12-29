import assert from 'node:assert/strict';
import { readFile, readdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import test from 'node:test';
import {
  assertStandardSourceContract, collectDiscoveryContent, collectDiscoveryContinuations,
  collectDiscoveryTargets, createSourceTestHarness, loadSourcePackage,
} from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import { buildPluginArtifact } from '../tools/mgread.mjs';
import { detailHtml, homeHtml, listingHtml, loginRequired, resourceHtml, searchHtml } from './fixtures.mjs';

const pkg = await loadSourcePackage(new URL('../package.json', import.meta.url));
const pluginId = 'org.mgread.wangyougu';
const root = { target: null, collectionId: null, cursor: null, pageSize: 20 };
const id = 'm:Dm8cEccg0';
const groupId = 'mgread.btih.v1';
const login = { username: 'user@example.invalid', password: 'test-password' };
const session = 'PHPSESSID=test_sid_1; wyg_auth=ok123';

test('exports the public account and video API and packs deterministic single-file bytes', async () => {
  assertStandardSourceContract({ plugin, pluginId, packageJson: pkg, optionalExports: ['searchSuggestions'] });
  assert.deepEqual(pkg.mgread.contentKinds, ['video']);
  assert.deepEqual(pkg.mgread.account, { version: 1, mode: 'form' });
  const first = await buildPluginArtifact();
  assert.equal(first.format, 'singleFile');
  assert.equal(first.fileName, pluginId + '-' + pkg.version + '.mgplugin.js');
  assert.deepEqual((await buildPluginArtifact()).bytes, first.bytes);
});

function submit(id, values = {}, action = 'submit') {
  return plugin.discover({ ...root, dialog: { id: 'wangyougu-' + id, action, values } }).then(result => result.dialogReply);
}

function expectState(state, status, action) {
  assert.equal(state.status, status);
  assert.deepEqual(state.components.filter(c => c.type === 'formDialog').map(c => c.id), ['wangyougu-' + action]);
}

async function setup(t, { respond, openWebView } = {}) {
  const requests = [];
  const harness = await createSourceTestHarness({
    plugin, pluginId, version: pkg.version, openWebView,
    async fetch(url, init) {
      const u = new URL(url);
      const cookie = init.headers.get('cookie');
      requests.push({ u, init, cookie });
      const override = await respond?.(u, init);
      if (override) return override;
      switch (u.pathname) {
        case '/User/verify.html':
          return new Response(Uint8Array.of(137, 80, 78, 71), {
            headers: { 'content-type': 'image/png', 'set-cookie': 'PHPSESSID=test_sid_1; path=/' },
          });
        case '/User/login.html':
          return Response.json({ status: 1 }, { headers: { 'set-cookie': 'wyg_auth=ok123; path=/' } });
      }
      if (!cookie?.includes('wyg_auth=ok')) return new Response(loginRequired);
      const pages = {
        '/': homeHtml, '/mv': listingHtml, '/tv': listingHtml, '/search': searchHtml,
        '/m_Dm8cEccg0.html': detailHtml, '/r_LZBCD9fC0.html': resourceHtml,
      };
      return pages[u.pathname] ? new Response(pages[u.pathname]) : new Response(null, { status: 404 });
    },
  });
  t.after(harness.cleanup);
  return { ...harness, requests, file: join(harness.context.dataDir, 'session.json') };
}

test('login, reactivation, account controls, local export, logout and manual import share one session', async t => {
  const windows = [];
  const { context, file, requests, logEvents } = await setup(t, {
    async openWebView(opts) {
      windows.push(opts);
      return opts.title.includes('验证码') ? { verify: 'abcde' } : null;
    },
  });
  expectState(await plugin.account.getState(), 'signedOut', 'login');
  const landing = await plugin.discover(root);
  assert.deepEqual(landing.document.components.slice(1).map(c => c.id), ['wangyougu-login', 'wangyougu-cookie-import']);
  assert.equal(landing.document.components[2].fields[0].kind, 'password');
  await assert.rejects(plugin.search({ query: '裂岩', ...root }), { code: 'interaction_required' });
  await assert.rejects(plugin.getDetail({ id }), { code: 'interaction_required' });
  assert.equal(requests.length, 0);

  const done = await submit('login', login);
  assert.equal(done.state, 'done');
  assert.equal(done.accountChanged, true);
  assert.match(windows[0].html, /data:image\/png;base64,/);
  assert.doesNotMatch(windows[0].html, /test-password|test_sid|example\.invalid/);
  assert.equal(requests[1].cookie, 'PHPSESSID=test_sid_1');
  assert.equal(requests[1].init.method, 'POST');
  assert.deepEqual(Object.fromEntries(new URLSearchParams(requests[1].init.body)), { ...login, verify: 'abcde', isremember: '1' });
  assert.equal(requests[2].cookie, session);
  assert.deepEqual(JSON.parse(await readFile(file)), { version: 1, cookies: { PHPSESSID: 'test_sid_1', wyg_auth: 'ok123' } });

  plugin.activate(context);
  const state = await plugin.account.getState();
  expectState(state, 'signedIn', 'logout');
  const page = await plugin.account.getPage({ ...root, target: state.entries[0].target });
  assert.deepEqual(page.document.components.map(c => c.id), ['wangyougu-cookie-import', 'wangyougu-cookie-export']);
  assert.equal(page.document.components[1].direct, undefined);
  assert.equal(windows.length, 1);
  const exported = await submit('cookie-export');
  assert.ok(exported.message);
  assert.match(windows[1].html, /PHPSESSID=test_sid_1/);
  assert.doesNotMatch(JSON.stringify({ state, page, done, exported, logEvents }), /test_sid|ok123|test-password/);
  assert.equal((await submit('logout')).accountChanged, true);
  assert.deepEqual(await readdir(context.dataDir), []);
  plugin.activate(context);
  expectState(await plugin.account.getState(), 'signedOut', 'login');
  assert.equal((await submit('cookie-export')).state, 'error');
  assert.equal((await submit('cookie-import', { cookie: 'Cookie: ' + session })).accountChanged, true);
  expectState(await plugin.account.getState(), 'signedIn', 'logout');
  for (const { u, init } of requests) {
    assert.equal(u.origin, 'https://wangyougu.net');
    assert.equal(init.sensitive, true);
    assert.equal(init.redirect, 'manual');
    assert.doesNotMatch(u.href, /test_sid|ok123|test-password/);
  }
});

test('filters, site pagination, search, detail and grouped BT releases keep stable IDs', async t => {
  const { requests, resourceRequests } = await setup(t);
  await submit('cookie-import', { cookie: session });
  const landing = await plugin.discover(root);
  const targets = collectDiscoveryTargets(landing);
  assert.ok(targets.includes('f:tv:12:update:'));
  assert.equal(collectDiscoveryContent(landing)[0].id, id);
  const [next] = collectDiscoveryContinuations(landing);
  const more = await plugin.discover({ ...root, ...next });
  assert.equal(more.kind, 'append');
  assert.equal(requests.at(-1).u.searchParams.get('p'), '2');
  assert.equal(more.continuation, null);
  await assert.rejects(plugin.discover({ ...root, ...next, target: 'f:tv:12:update:' }));
  const tv = await plugin.discover({ ...root, target: 'f:tv:12:score:' });
  assert.match(tv.document.components[3].title, /剧集.*科幻.*豆瓣评分/);
  assert.equal(requests.at(-1).u.search, '?type=12&order=score');
  const all = await plugin.discover({ ...root, target: 'f:all:12:update:10' });
  assert.equal(all.document.components[2].id, 'filter-quality');
  assert.equal(collectDiscoveryContent(all)[0].id, 'm:Home123');
  assert.equal(requests.at(-1).u.search, '?type=12&quality=10');

  const search = await plugin.search({ query: '裂岩', ...root });
  assert.equal(search.items[0].id, id);
  assert.ok(search.nextCursor);
  assert.equal(requests.at(-1).u.searchParams.get('q'), '裂岩');
  const [detail, chapters] = await Promise.all([plugin.getDetail({ id }), plugin.getChapters({ id, groupId })]);
  assert.equal(detail.title, '裂岩 Split Rock (2026)');
  assert.equal(detail.author, '张三');
  assert.equal(detail.coverOrientation, 'portrait');
  assert.equal(chapters.items[0].id, 'btih:0123456789abcdef0123456789abcdef01234567');
  assert.equal(chapters.groups[0].id, groupId);
  assert.deepEqual(chapters.groups[0].episodes, chapters.items);
  assert.equal(requests.filter(r => r.u.pathname.startsWith('/m_')).length, 1);
  assert.match((await plugin.getDetail({ id })).description, /科幻电影简介/);
  const covers = new Set(resourceRequests.map(r => r.projectedUrl));
  for (const item of [...collectDiscoveryContent(landing), ...collectDiscoveryContent(tv),
    ...collectDiscoveryContent(more), search.items[0], detail]) {
    assert.ok(covers.has(item.coverUrl), 'expected a proxied cover for ' + item.id);
  }
  for (const request of resourceRequests) {
    assert.equal(request.kind, 'image');
    assert.deepEqual(request.headers, { referer: 'https://wangyougu.net/' });
    assert.match(request.url, /^https:\/\/wangyougu\.net\/Uploads\/Picture\//);
  }
  await assert.rejects(plugin.getChapters({ id, groupId: 'unknown' }));
  await assert.rejects(plugin.getContent({ id, chapterId: chapters.items[0].id }), { code: 'source_media_resolution_failed' });
  await submit('logout');
  await assert.rejects(plugin.getChapters({ id }), { code: 'interaction_required' });
});

test('a cursor reuses one page within a session and rejects unsafe cover descriptors', async t => {
  const { requests, resourceRequests } = await setup(t, {
    respond(u) {
      if (u.pathname !== '/search') return;
      const card = (key, url) => '<div class="minfo clearfix"><h4 class="nomt"><a href="/m_' + key +
        '.html">影片</a></h4><img src="' + url + '"></div>';
      return new Response(card('a', '//other.invalid/Uploads/Picture/a.jpg') + card('b', '/User/verify.html') +
        card('c', '/Uploads/Picture/c.jpg?token=private'));
    },
  });
  await submit('cookie-import', { cookie: session });
  const query = { query: '影片', pageSize: 2 };
  const first = await plugin.search(query);
  assert.deepEqual(first.items.map(item => item.coverUrl), [null, null]);
  const second = await plugin.search({ ...query, cursor: first.nextCursor });
  assert.equal(second.items[0].id, 'm:c');
  assert.equal(second.nextCursor, null);
  assert.equal(requests.filter(r => r.u.pathname === '/search').length, 1);
  assert.equal(resourceRequests.at(-1).url, 'https://wangyougu.net/Uploads/Picture/c.jpg');
});

test('cancelled login, ambiguous pages and invalid imports never replace an existing account', async t => {
  const { requests, file } = await setup(t, {
    openWebView: async () => null,
    respond(u, init) {
      if (init.headers.get('cookie') === 'bad=1') return new Response('<html>验证中</html>');
    },
  });
  assert.equal((await submit('login', {}, 'cancel')).state, 'done');
  assert.equal(requests.length, 0);
  assert.equal((await submit('login', login)).state, 'stay');
  assert.equal(requests.length, 1);
  const original = { version: 1, cookies: { wyg_auth: 'ok123' } };
  await submit('cookie-import', { cookie: JSON.stringify(original.cookies) });
  const count = requests.length;
  for (const cookie of ['a=x; a=y', 'a=1\r\nb=2', '{"a":"1; b=2"}',
    '[{"name":"a","value":"v","domain":"other.invalid"}]', '[{"name":"a","value":"v"},{"name":"a","value":"w"}]']) {
    assert.equal((await submit('cookie-import', { cookie })).state, 'error');
  }
  assert.equal(requests.length, count);
  for (const cookie of ['bad=1', 'expired=1']) assert.equal((await submit('cookie-import', { cookie })).state, 'error');
  assert.deepEqual(JSON.parse(await readFile(file)), original);
  expectState(await plugin.account.getState(), 'signedIn', 'logout');
});

test('a failed login cannot expose echoed credentials or replace the current account', async t => {
  const { file } = await setup(t, {
    openWebView: async () => ({ verify: 'abcde' }),
    respond(u) {
      if (u.pathname === '/User/login.html') return Response.json({ status: '0', info: login.password });
    },
  });
  await submit('cookie-import', { cookie: session });
  const before = await readFile(file, 'utf8');
  const rejected = await submit('login', login);
  assert.equal(rejected.state, 'error');
  assert.doesNotMatch(JSON.stringify(rejected), /test-password/);
  assert.equal(await readFile(file, 'utf8'), before);
});

test('cookie export treats user-provided values as plain text', async t => {
  let html;
  await setup(t, { openWebView: async options => { html = options.html; return null; } });
  const inserted = '</textarea><script>untrusted()</script>';
  const cookie = JSON.stringify([
    { name: 'wyg_auth', value: 'ok123', domain: '.wangyougu.net' },
    { name: 'data', value: inserted },
  ]);
  assert.equal((await submit('cookie-import', { cookie })).state, 'done');
  assert.equal((await submit('cookie-export')).state, 'done');
  assert.ok(!html.includes(inserted));
  assert.ok(html.includes('&lt;/textarea&gt;&lt;script&gt;'));
});

test('v1 session survives transient failures and rotation, but a login redirect signs out across restart', async t => {
  const replies = [
    new Response('暂时不可用', { status: 503 }),
    new Response('正在验证', { headers: { 'set-cookie': 'wyg_auth=anonymous; Path=/' } }),
    new Response(listingHtml, { headers: { 'set-cookie': 'wyg_auth=ok456; Path=/' } }),
    new Response(null, { status: 302, headers: { location: '/User/login.html' } }),
  ];
  const { file, context } = await setup(t, { respond: () => replies.shift() });
  await writeFile(file, JSON.stringify({ version: 1, cookies: { wyg_auth: 'ok123' } }));
  for (let i = 0; i < 2; i++) {
    expectState(await plugin.account.getState(), 'unknown', 'logout');
    assert.equal(JSON.parse(await readFile(file)).cookies.wyg_auth, 'ok123');
  }
  expectState(await plugin.account.getState(), 'signedIn', 'logout');
  assert.equal(JSON.parse(await readFile(file)).cookies.wyg_auth, 'ok456');
  expectState(await plugin.account.getState(), 'signedOut', 'login');
  plugin.activate(context);
  expectState(await plugin.account.getState(), 'signedOut', 'login');
});

test('late cookie rotations and login failures cannot restore or clear another session', async t => {
  let pending;
  let started;
  const { context, file } = await setup(t, {
    respond(u) {
      if (u.pathname === '/search') {
        started.resolve();
        return pending.promise;
      }
    },
  });
  await submit('cookie-import', { cookie: session });
  for (const logout of [false, true]) {
    pending = Promise.withResolvers();
    started = Promise.withResolvers();
    const late = plugin.search({ ...root, query: '裂岩' });
    await started.promise;
    if (logout) {
      await submit('logout');
      pending.resolve(new Response(searchHtml, { headers: { 'set-cookie': 'wyg_auth=stale' } }));
    } else {
      await submit('cookie-import', { cookie: 'wyg_auth=ok456' });
      pending.resolve(new Response(loginRequired));
    }
    await assert.rejects(late);
    if (!logout) assert.equal(JSON.parse(await readFile(file)).cookies.wyg_auth, 'ok456');
  }
  plugin.activate(context);
  expectState(await plugin.account.getState(), 'signedOut', 'login');
});

test('multiple release tables, retries, base32 normalization and duplicate hashes', async t => {
  const first = detailHtml.match(/<table[\s\S]*?<\/table>/)[0];
  const pages = [first, first.replace('LZBCD9fC0', 'two'), first.replace('LZBCD9fC0', 'three'), first];
  let failed = false;
  const { requests } = await setup(t, {
    respond(u) {
      if (u.pathname.startsWith('/m_')) return new Response(detailHtml.replace(first, pages.join('')));
      if (u.pathname === '/r_two.html') {
        if (!failed) {
          failed = true;
          return new Response(null, { status: 503 });
        }
        return new Response('<a href="magnet:?xt=urn:btih:' + 'A'.repeat(32) + '&amp;tr=tracker">磁力</a>');
      }
      if (u.pathname === '/r_three.html') return new Response(resourceHtml);
    },
  });
  await submit('cookie-import', { cookie: session });
  await assert.rejects(plugin.getChapters({ id }));
  const catalog = await plugin.getChapters({ id });
  assert.deepEqual(catalog.items.map(r => r.id), ['btih:0123456789abcdef0123456789abcdef01234567', 'btih:' + '0'.repeat(40)]);
  assert.deepEqual(catalog.items.map(r => r.order), [0, 1]);
  assert.doesNotMatch(JSON.stringify(catalog), /tracker|magnet:|wyg_auth/);
  assert.equal(requests.filter(r => r.u.pathname === '/r_LZBCD9fC0.html').length, 2);
});
