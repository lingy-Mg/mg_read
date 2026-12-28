// Offline, synthetic site projection. The WebView owns all account state.
import assert from 'node:assert/strict';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
import { createSourceTestHarness } from '../../../packages/mg_read_source_testkit/index.js';
import * as plugin from '../hgeme.mgplugin.js';

const origin = 'https://www.hgeme.com';
const hash = 'ab'.repeat(20);
const cover = 'https://img.1234cdn.com/img/tv/Kp9P/256.webp';
const root = { target: null, cursor: null, collectionId: null, pageSize: 10 };
const image = value => ({ getAttribute: name => name === 'data-src' ? value : null });
const visible = () => [1];

function documentFor(location) {
  const poster = image(cover);
  const headings = {
    'main h1': { innerText: '地球 Earth (2023)', getClientRects: visible },
    'main .movie-summary .summary, main .movie-summary': { innerText: '五集纪录片' }
  };
  function card(pathname, title, src, site = origin) {
    return { origin: site, pathname, title, classList: { contains: () => false },
      closest: () => null, querySelector: () => image(src) };
  }
  function magnet(value) {
    return {
      getClientRects: visible, title: '全五集',
      href: 'magnet:?xt=urn:btih:' + value + '&tr=http://untrusted.invalid&dn=ignored',
      closest: () => ({ cells: ['全五集', '', '7.05GB', '2年前', '8'].map(innerText => ({ innerText })) })
    };
  }
  const page = Number(location.searchParams.get('page') || 1);
  const next = new URL(location);
  next.searchParams.set('page', '2');
  return {
    querySelector: key => headings[key] || null,
    querySelectorAll(key) {
      if (key.includes('tr a')) return [magnet(hash.toUpperCase()), magnet(hash), magnet('invalid')];
      if (key === 'main img') return [poster];
      if (key.includes('card-cover')) return [
        card('/tv/Kp9P', '地球', cover), card('/tv/Kp9P', '地球', cover),
        card('/tv/fake', '错误站点', cover, 'https://untrusted.invalid'),
        card('/mv/abcd', '电影', 'https://untrusted.invalid/x.webp')
      ];
      if (key === 'a[href]' && page === 1) return [{ getClientRects: visible, innerText: '下一页', href: next.href }];
      return [];
    }
  };
}

async function setup(t) {
  const host = await createSourceTestHarness({ plugin, pluginId: 'org.mgread.hgeme', version: '1.0.3' });
  t.after(() => host.cleanup());
  const state = { logins: 0, reads: 0, signedIn: true };
  await plugin.activate({ ...host.context, webview: {
    async withPage(options, action) {
      let location;
      return action({
        async navigate(url) {
          if (options.visible) {
            assert.equal(url, origin + '/user/login');
            state.logins++;
          } else state.reads++;
          location = new URL(state.signedIn ? url : origin + '/user/login');
          if (state.redirected) throw new Error('navigation interrupted');
        },
        async getUrl() { return location.href; },
        async executeJavaScript(script) {
          const document = documentFor(location);
          const result = await runInNewContext('(async () => {' + script + '})()', { location, URL, document });
          assert.notEqual(result, undefined);
          return structuredClone(result);
        }
      });
    }
  } });
  return state;
}

test('login stays on the website and requires an explicit foreground action', async t => {
  const state = await setup(t);
  state.signedIn = false;
  const [button] = (await plugin.discover(root)).document.components;
  assert.equal(button.type, 'formDialog');
  assert.deepEqual(button.fields, []);
  assert.equal(state.logins, 0);
  state.redirected = true;
  assert.equal((await plugin.discover(root)).document.components[0].id, button.id);
  state.signedIn = true;
  assert.match((await plugin.discover(root)).document.components[0].description, /访问网站未完成/);
  state.signedIn = false;
  state.redirected = false;
  await plugin.discover({ ...root, dialog: { id: button.id, action: 'submit', values: {} } });
  assert.equal(state.logins, 1);
  await assert.rejects(plugin.search({ query: '地球', pageSize: 10, cursor: null }), { code: 'interaction_required' });
});

test('real card shapes, image origin, server pagination and bounded search', async t => {
  const state = await setup(t);
  const [categories, home] = (await plugin.discover(root)).document.components;
  assert.equal(home.children[0].items.length, 2);
  assert.equal(home.children[0].items[0].content.coverOrientation, 'portrait');
  assert.equal(home.children[0].items[1].content.coverUrl, null);
  for (const { target } of categories.categories) {
    const doc = await plugin.discover({ ...root, target });
    const collection = doc.document.components[0].children[0];
    const append = await plugin.discover({ ...root, collectionId: collection.id, ...collection.continuation });
    assert.equal(append.kind, 'append');
    assert.equal(append.continuation, null);
  }
  const request = { query: '地球', cursor: null, pageSize: 1 };
  const page = await plugin.search(request);
  assert.equal(page.items[0].id, 'tv:Kp9P');
  const reads = state.reads;
  const second = await plugin.search({ ...request, cursor: page.nextCursor });
  assert.equal(second.items[0].id, 'mv:abcd');
  assert.equal(state.reads, reads);
  await assert.rejects(plugin.search({ ...request, query: '其他', cursor: page.nextCursor }));
});

test('one web read yields releases, no internal episodes, trackers or playable URLs', async t => {
  const state = await setup(t);
  const request = { id: 'tv:Kp9P' };
  const [detail, catalog] = await Promise.all([plugin.getDetail(request), plugin.getChapters(request)]);
  assert.equal(state.reads, 1);
  assert.equal(detail.description, '五集纪录片');
  assert.ok(detail.coverUrl);
  assert.equal(detail.chapterCount, null);
  assert.equal(catalog.groups[0].id, 'mgread.btih.v1');
  assert.deepEqual(catalog.groups[0].episodes, catalog.items);
  assert.equal(catalog.items.length, 1);
  assert.equal(catalog.items[0].id, 'btih:' + hash);
  assert.equal(catalog.items[0].title, '7.05GB · 做种 8 · 全五集');
  assert.doesNotMatch(JSON.stringify(catalog), /magnet:|untrusted|\.torrent/);
  await assert.rejects(plugin.getContent({ ...request, chapterId: 'btih:' + hash }), { code: 'source_media_resolution_failed' });
  await plugin.getChapters({ ...request, refresh: true });
  assert.equal(state.reads, 2);
  await assert.rejects(plugin.getChapters({ id: 'tv:../user/login' }));
  assert.equal(state.reads, 2);
});
