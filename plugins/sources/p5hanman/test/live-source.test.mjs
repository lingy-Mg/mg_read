/** Bounded network smoke; response HTML and image bytes are never written to fixtures. */
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import * as plugin from '../dist/index.mjs';

test('live source completes search discovery detail catalog pages and Referer image fetch', { timeout: 120_000 }, async (t) => {
  const cacheDir = await mkdtemp(join(tmpdir(), 'p5hanman-live-'));
  t.after(() => rm(cacheDir, { recursive: true, force: true }));
  const proxied = [];
  await plugin.activate({
    dataDir: cacheDir,
    cacheDir,
    app: {},
    plugin: {},
    log: { debug() {}, info() {}, warn() {}, error() {} },
    resource: {
      proxy(request) {
        proxied.push(request);
        return `http://127.0.0.1/resource/${proxied.length}`;
      },
    },
    http: { fetch },
  });

  const search = await plugin.search({ query: '秘密教学', cursor: null, pageSize: 20 });
  assert.ok(search.items.length > 0);
  const discovery = await plugin.discover({
    target: 'category:latest',
    cursor: null,
    collectionId: null,
    pageSize: 30,
  });
  assert.equal(discovery.kind, 'document');
  const item = discovery.document.components[0].children[0].items[0]?.content;
  assert.ok(item);
  const detail = await plugin.getDetail({ id: item.id });
  assert.equal(detail.id, item.id);
  const chapters = await plugin.getChapters({ id: item.id });
  assert.ok(chapters.items.length > 0);
  const content = await plugin.getContent({ id: item.id, chapterId: chapters.items[0].id });
  assert.equal(content.text, null);
  assert.ok(content.pages.length > 0);
  assert.ok(content.pages.every((page) => page.resourcePolicy === 'sessionOnly'));
  const pageRequest = proxied.find((request) => request.purpose === 'page');
  assert.equal(pageRequest?.kind, 'image');
  const coverRequest = proxied.find((request) => request.purpose === 'cover');
  assert.equal(coverRequest?.kind, 'image');
  const cover = await fetch(coverRequest.url, { headers: coverRequest.headers });
  assert.equal(cover.ok, true);
  assert.match(cover.headers.get('content-type') ?? '', /^image\//u);
  const coverReader = cover.body.getReader(); try { assert.ok((await coverReader.read()).value?.byteLength > 0); } finally { await coverReader.cancel(); }
  const image = await fetch(pageRequest.url, { headers: pageRequest.headers });
  assert.equal(image.ok, true);
  assert.match(image.headers.get('content-type') ?? '', /^image\//u);
  const imageReader = image.body.getReader(); try { assert.ok((await imageReader.read()).value?.byteLength > 0); } finally { await imageReader.cancel(); }
});
