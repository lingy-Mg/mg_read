import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import * as plugin from '../dist/index.mjs';

test('fixture covers channels, search, detail, one episode and HLS proxy metadata', async () => {
  const list = await readFile(new URL('./fixtures/list.json', import.meta.url), 'utf8');
  const detail = await readFile(new URL('./fixtures/detail.json', import.meta.url), 'utf8');
  const requests = [];
  const resources = [];
  await plugin.activate({
    log: { info() {}, warn() {} },
    resource: {
      proxy(value) {
        resources.push(value);
        return 'http://127.0.0.1:9000/v1/source-resource/token123456789012';
      },
    },
    http: {
      async fetch(input) {
        const url = String(input);
        requests.push(url);
        return new Response(url.includes('/intro?') ? detail : list, {
          headers: { 'content-type': 'application/json' },
        });
      },
    },
  });

  const root = await plugin.discover({ target: null, cursor: null, collectionId: null, pageSize: 5 });
  assert.equal(root.document.components[0].title, '最新视频');
  assert.equal(root.document.components[0].children[0].items[0].content.contentKind, 'video');
  assert.equal(root.document.components[1].children[0].categories.length, 10);

  const discovery = await plugin.discover({ target: 'channel:weekly', cursor: null, collectionId: null, pageSize: 1 });
  const collection = discovery.document.components[0].children[0];
  assert.equal(collection.items[0].content.id, 'video:10000001');
  assert.equal(collection.continuation.cursor, 'channel:weekly:2');
  assert.ok(requests.some((url) => url.includes('/rank?') && url.includes('type=1')));

  const search = await plugin.search({ query: 'fixture value', cursor: null, pageSize: 1 });
  assert.equal(search.items[0].id, 'video:10000001');
  assert.equal(search.nextCursor, 'search:2');
  assert.equal(search.totalCount, 2);
  assert.ok(requests.some((url) => url.includes('keyword=fixture+value')));

  const detailResult = await plugin.getDetail({ id: search.items[0].id });
  assert.equal(detailResult.title, 'Fixture video');
  assert.deepEqual(detailResult.aliases, ['Fixture alias']);
  assert.equal(detailResult.chapterCount, 1);
  const cover = resources.find((value) => value.kind === 'image');
  assert.equal(cover.url, 'https://cdn.example.test/cover.jpg');
  assert.equal(cover.headers.Referer, 'https://www.uaa.com/video/');
  assert.match(cover.headers.Accept, /^image\//u);
  assert.match(cover.headers['User-Agent'], /^Mozilla\//u);

  const catalog = await plugin.getChapters({ id: detailResult.id });
  assert.equal(catalog.groups.length, 1);
  assert.equal(catalog.items.length, 1);
  assert.deepEqual(catalog.groups[0].episodes, catalog.items);

  const content = await plugin.getContent({ id: detailResult.id, chapterId: catalog.items[0].id });
  assert.equal(content.media.resourceType, 'hls');
  assert.equal(content.media.resourcePolicy, 'sessionOnly');
  assert.equal(content.media.url.startsWith('http://127.0.0.1:'), true);
  assert.equal(content.media.url.includes('media.example.test'), false);
  const media = resources.find((value) => value.kind === 'hls');
  assert.equal(media.url, 'https://media.example.test/fixture.m3u8');
  assert.equal(media.headers.Range, undefined);
});

test('login-only responses are reported without embedding a session in requests', async () => {
  await plugin.activate({
    log: { info() {} }, resource: { proxy(v) { return v.url; } },
    errors: { raise(error) { throw Object.assign(new Error(error.message), { code: error.code }); } },
    http: { async fetch(_url, init) {
      assert.equal(new Headers(init?.headers).has('token'), false);
      return Response.json({ result: 'fail', code: 1, msg: '请登录' });
    } },
  });
  await assert.rejects(plugin.search({ query: '测试', cursor: null, pageSize: 2 }),
    { code: 'interaction_required', message: /要求登录/ });
});
