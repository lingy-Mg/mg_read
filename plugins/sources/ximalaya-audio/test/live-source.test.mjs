/** 固定专辑只用于补测实际站点的排序、权限和 Range。发现到搜索的验收交给公开 CLI。 */
import assert from 'node:assert/strict';
import test from 'node:test';
import { createSourceTestHarness, probeReachableResource } from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import metadata from '../package.json' with { type: 'json' };

async function host(t) {
  const harness = await createSourceTestHarness({
    plugin, pluginId: metadata.mgread.id, version: metadata.version,
    fetch: (url, init) => fetch(url, { ...init, signal: AbortSignal.timeout(15000) }),
  });
  t.after(harness.cleanup);
  return harness.resourceRequests;
}

async function checkRange(request) {
  const result = await probeReachableResource({
    requests: [request], expectedKind: 'audio', expectedContentType: /^audio\//u,
    fetch: (url, init) => fetch(url, {
      ...init, headers: { ...request.headers, Range: 'bytes=0-2047' }, signal: AbortSignal.timeout(15000),
    }),
    validatePrefix: bytes => {
      const prefix = Buffer.from(bytes);
      return prefix.toString('ascii', 0, 3) === 'ID3' || prefix.toString('ascii', 4, 8) === 'ftyp' ||
        (prefix[0] === 0xff && (prefix[1] & 0xe0) === 0xe0);
    },
  });
  assert.equal(result.attempts[0].status, 206);
  assert.ok(result.bytesRead > 0 && result.bytesRead <= 2048);
}

test('故事FM 跨页目录按录入次序排列，公开单集可分段读取', { timeout: 60000 }, async t => {
  const resources = await host(t);
  const query = '故事FM';
  const found = await plugin.search({ query, cursor: null, pageSize: 20 });
  const match = found.items.find(item => item.id === 'album:7878702');
  assert.ok(match?.coverUrl && found.nextCursor);
  const next = await plugin.search({ query, cursor: found.nextCursor, pageSize: 20 });
  assert.ok(next.items.length > 0 && next.items[0].id !== found.items[0].id);
  const id = match.id;
  const detail = await plugin.getDetail({ id });
  const { items, groups } = await plugin.getChapters({ id });
  assert.equal(items.length, detail.chapterCount);
  assert.ok(items.length > 200);
  assert.equal(new Set(items.map(i => i.id)).size, items.length);
  assert.equal(items.at(-1).id, detail.latestChapter.id);
  assert.deepEqual(items, groups[0].episodes);
  const chapterId = items.find(i => !i.isLocked).id;
  const content = await plugin.getContent({ id, chapterId });
  assert.equal(content.chapterId, chapterId);
  assert.equal(content.media.url, resources.at(-1).projectedUrl);
  await checkRange(resources.at(-1));
  t.diagnostic('完整目录 ' + items.length + ' 集，首个公开单集支持 Range。');
});

test('文城的公开整集可读，受限单集不登记音频', { timeout: 45000 }, async t => {
  const resources = await host(t);
  const { items: [album] } = await plugin.search({
    query: 'https://www.ximalaya.com/album/53467133', cursor: null, pageSize: 1,
  });
  const id = album.id;
  const { items } = await plugin.getChapters({ id });
  const free = items.find(i => !i.isLocked), locked = items.find(i => i.isLocked);
  assert.ok(free && locked);
  const size = resources.length;
  await assert.rejects(plugin.getContent({ id, chapterId: locked.id }), { code: 'source_access_blocked' });
  assert.equal(resources.length, size);
  await plugin.getContent({ id, chapterId: free.id });
  await checkRange(resources.at(-1));
  t.diagnostic('目录 ' + items.length + ' 集，其中 ' + items.filter(i => i.isLocked).length + ' 集锁定。');
});
