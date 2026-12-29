import assert from 'node:assert/strict';
import test from 'node:test';
import {
  collectDiscoveryContent, collectDiscoveryContinuations, collectDiscoveryTargets, createSourceTestHarness,
} from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import metadata from '../package.json' with { type: 'json' };

async function fixture(t, handler) {
  const host = await createSourceTestHarness({
    plugin, pluginId: metadata.mgread.id, version: metadata.version,
    fetch: async (input, { headers }) => {
      const url = new URL(input);
      assert.equal(url.protocol, 'https:');
      assert.equal(headers.has('cookie'), false);
      assert.equal(headers.get('referer'), 'https://www.ximalaya.com/');
      const data = handler(url.pathname, Object.fromEntries(url.searchParams));
      if (data instanceof Response) return data;
      return Response.json(url.hostname === 'mobile.ximalaya.com' ? { ret: 0, ...data } : { ret: 200, data });
    },
  });
  t.after(host.cleanup);
  return host.resourceRequests;
}

const opening = { target: null, collectionId: null, cursor: null, pageSize: 3 };
const album = { albumId: 31, title: '山间故事', nickname: '阿远', serialState: 2, tracks: 0, isPaid: false };
const first = { id: 'album:31', chapterId: 'album:31:track:1' };
const track = (trackId, extra) => ({
  albumId: 31, trackId, title: '故事 ' + trackId, isPublic: true, isPaid: false, isSample: false, ...extra,
});
const paged = (params, totalCount, make = track) => {
  const pageId = Number(params.pageId), pageSize = Number(params.pageSize);
  const start = (pageId - 1) * pageSize;
  const list = Array.from({ length: Math.min(pageSize, totalCount - start) }, (_, i) => make(start + i + 1));
  return { data: { pageId, pageSize, totalCount, list } };
};

test('发现页来自真实分类与全站榜，免费推荐不改变完整榜单顺序', async t => {
  const resources = await fixture(t, path => {
    if (path.endsWith('/allCategory')) return { categories: [
      { id: 9, title: '历史', parentId: 0 }, { id: 5, title: '隐藏', isDisplay: false }, { id: 19, title: '子类', parentId: 9 },
    ] };
    if (path.endsWith('/rankTabs')) return { tabLists: [{ id: 1, tabWraps: [{ rankingId: 61, name: '热播' }] }] };
    assert.ok(path.endsWith('/element'));
    return { rankList: [{ rankId: 61, contentType: 2, title: '热播榜', albums: [
      { id: 1, albumTitle: '付费专辑', isPaid: true },
      { id: 31, albumTitle: '山间故事', cover: 'storages/img/one.jpg', isPaid: false },
    ] }] };
  });
  const root = await plugin.discover(opening);
  const signIn = root.document.components[0];
  assert.equal(signIn.title,'登录喜马拉雅');
  assert.deepEqual(signIn.children.map(c=>c.label),['短信登录','Cookie 登录']);
  assert.deepEqual(collectDiscoveryTargets(root), ['rank:61', 'category:9:1']);
  assert.deepEqual(collectDiscoveryContent(root).map(i => i.id), ['album:31']);
  assert.equal(resources[0].url, 'https://imagev2.xmcdn.com/storages/img/one.jpg');
  const rank = await plugin.discover({ ...opening, target: 'rank:61', pageSize: 1 });
  assert.equal(collectDiscoveryContent(rank)[0].access, 'paid');
  const more = await plugin.discover({ ...collectDiscoveryContinuations(rank)[0], pageSize: 4 });
  assert.equal(more.items[0].rank, 2);
  assert.equal(more.continuation, null);
});

test('分类换排序和页长时保留剩余条目，防止游标串用', async t => {
  const resources = await fixture(t, (path, params) => {
    assert.ok(path.endsWith('/albums'));
    assert.equal(params.sort, '3');
    const pageNum = Number(params.pageNum);
    const albums = Array.from({ length: pageNum === 1 ? 20 : 2 }, (_, i) => ({
      albumId: (pageNum - 1) * 20 + i + 1, albumTitle: '故事', albumUserNickName: '阿远', isDeleted: pageNum === 1 && i === 1,
      albumCoverPath: 'http://fdfs.xmcdn.com/storages/one/cover.jpeg',
    }));
    return { pageNum, pageSize: 20, albums, total: 22 };
  });
  const page = await plugin.discover({ ...opening, target: 'category:9:3' });
  assert.deepEqual(collectDiscoveryContent(page).map(i => i.id), ['album:1', 'album:3']);
  assert.equal(resources[0].url, 'https://fdfs.xmcdn.com/storages/one/cover.jpeg');
  const next = collectDiscoveryContinuations(page)[0];
  await assert.rejects(plugin.discover({ ...next, target: 'category:9:1', pageSize: 10 }));
  await assert.rejects(plugin.discover({ ...next, cursor: 'category:9:2:3', pageSize: 10 }));
  const rest = await plugin.discover({ ...next, pageSize: 20 });
  assert.equal(rest.items.length, 17);
  const last = await plugin.discover({ ...collectDiscoveryContinuations(rest)[0], pageSize: 20 });
  assert.deepEqual(last.items.map(i => i.content.id), ['album:21', 'album:22']);
  assert.equal(last.continuation, null);
});

test('榜单缺失时保留可用分类，不将访问限制解析成空搜索结果', async t => {
  await fixture(t, path => path.endsWith('/allCategory')
    ? { categories: [{ id: 9, title: '历史' }] } : new Response(null, { status: 403 }));
  const home = await plugin.discover(opening);
  assert.deepEqual(collectDiscoveryTargets(home), ['category:9:1']);
  await assert.rejects(plugin.search({ ...opening, query: '历史' }), { code: 'source_access_blocked' });
});

test('搜索遇到上游短页时根据总数请求下一页，末页停止', async t => {
  await fixture(t, (_, params) => {
    const next = params.page === '2';
    const docs = [{ id: next ? 41 : 31, title: '故事' }];
    return { result: { response: { start: next ? 20 : 0, pageSize: 20, numFound: 21, docs } } };
  });
  const query = { query: '故事', pageSize: 20, cursor: null };
  const page = await plugin.search(query);
  const more = await plugin.search({ ...query, cursor: page.nextCursor });
  assert.equal(more.items[0].id, 'album:41');
  assert.equal(more.nextCursor, null);
});

test('热词去重，搜索结果、粘贴的链接和详情指向同一专辑', async t => {
  const resources = await fixture(t, (path, params) => {
    if (path.endsWith('/hotWord')) return { hots: ['历史', '历史', null, '故事'] };
    if (path.endsWith('/info')) {
      assert.equal(params.albumId, '31');
      return { ...album, coverLarge: 'https://imagev2.xmcdn.com.example/group1/a.jpg', lastUptrackId: 1, lastUptrackTitle: '故事' };
    }
    assert.equal(params.kw, '山间&故事');
    assert.equal(params.core, 'album');
    return { result: { response: { start: 0, numFound: 2, docs: [
      { id: 31, title: '山间故事', tracks: 0, cover_path: '//imagev2.xmcdn.com/group1/a.jpg!op_type=3' },
      { id: 29, title: '专辑二', is_paid: true },
    ] } } };
  });
  const suggestions = await plugin.searchSuggestions(opening);
  assert.deepEqual(suggestions.items.map(i => i.query), ['历史', '故事']);
  const query = '山间&故事';
  const search = await plugin.search({ query, cursor: null, pageSize: 1 });
  assert.equal(search.items[0].id, first.id);
  assert.equal(search.items[0].chapterCount, 0);
  assert.equal(search.items[0].coverUrl, resources[0].projectedUrl);
  const last = await plugin.search({ query, cursor: search.nextCursor, pageSize: 20 });
  assert.equal(last.items[0].id, 'album:29');
  assert.equal(last.nextCursor, null);
  const linked = await plugin.search({ query: 'https://www.ximalaya.com/album/31?from=share', cursor: null, pageSize: 5 });
  const detail = await plugin.getDetail({ id: linked.items[0].id });
  assert.equal(detail.author, '阿远');
  assert.equal(detail.status, 'completed');
  assert.equal(detail.latestChapter.id, first.chapterId);
  assert.equal(detail.coverUrl, null);
  assert.equal(resources.length, 1);
});

test('倒序专辑按正序取齐，逐集判断试听、付费和开放收听权限', async t => {
  const resources = await fixture(t, (path, params) => {
    if (path.endsWith('/info')) return { ...album, isRecordDesc: true };
    assert.equal(params.isAsc, 'false');
    return paged(params, 405, i => track(i, [
      {}, { isPaid: true, isFree: false }, { isPaid: true, isFree: true, isAuthorized: true },
      { isSample: true }, { isPublic: false }, { isPaid: true, isFree: true, isAuthorized: false },
    ][i - 1]));
  });
  const { items, groups } = await plugin.getChapters({ id: first.id });
  assert.equal(items.length, 405);
  assert.deepEqual(items.slice(0, 6).map(i => i.isLocked), [false, true, false, true, true, true]);
  assert.equal(items.at(-1).order, 404);
  assert.equal(items.at(-1).id, 'album:31:track:405');
  assert.deepEqual(groups[0].episodes, items);
  assert.equal(resources.length, 0);
});

test('大目录按需加载完整分组，后续分组不混入首组', async t => {
  const pages = [];
  await fixture(t, (path, params) => {
    if (path.endsWith('/info')) return { ...album, tracks: 5003 };
    pages.push(Number(params.pageId));
    return paged(params, 5003);
  });
  const request = { id: first.id, supportsDeferredGroups: true };
  const initial = await plugin.getChapters(request);
  assert.equal(initial.items.length, 1000);
  assert.equal(initial.groups.length, 6);
  assert.ok(initial.groups.slice(1).every(g => g.deferred && !g.episodes.length));
  assert.ok(pages.every(p => p <= 5));
  pages.length = 0;
  const last = await plugin.getChapters({ ...request, groupId: initial.groups.at(-1).id });
  assert.deepEqual(pages, [26]);
  assert.deepEqual(last.items.map(i => i.id), [5001, 5002, 5003].map(i => 'album:31:track:' + i));
  assert.equal(last.groups[0].order, 0);
  assert.equal(last.items[0].order, 0);
  await assert.rejects(plugin.getChapters({ ...request, groupId: 'album:2:from:1' }));
});

test('目录不接受跨专辑单集、跨页重复或缺失的尾页', async t => {
  let mode;
  await fixture(t, (path, params) => {
    if (path.endsWith('/info')) return album;
    const result = paged(params, 201);
    if (params.pageId === '2') {
      if (mode === 'duplicate') result.data.list[0] = track(1);
      if (mode === 'cross') result.data.list[0].albumId = 8;
      if (mode === 'missing') result.data.list = [];
    }
    return result;
  });
  for (mode of ['duplicate', 'cross', 'missing']) await assert.rejects(plugin.getChapters({ id: first.id }));
});

test('每次播放重新核验权限、单集身份和资源域名，不向宿主暴露上游链接', async t => {
  let payload = track(1, { isFree: false, isAuthorized: false, playUrl64: 'http://aod.cos.tx.xmcdn.com/group1/one.mp3' });
  const resources = await fixture(t, path => {
    assert.equal(path, '/mobile/track/1');
    return payload;
  });
  const result = await plugin.getContent(first);
  assert.equal(result.media.url, resources[0].projectedUrl);
  assert.equal(resources[0].url, 'https://aod.cos.tx.xmcdn.com/group1/one.mp3');
  assert.equal(result.media.resourcePolicy, 'sessionOnly');
  assert.equal(result.media.resourceType, 'audio');
  assert.deepEqual(result.pages, []);
  assert.equal(result.text, null);
  payload = track(1, { isPaid: true, isFree: true, isAuthorized: true, playUrl32: 'http://mobile.ximalaya.com/mobile/redirect/free/play/1/0' });
  assert.equal((await plugin.getContent(first)).media.mimeType, null);
  payload.isAuthorized = false;
  await assert.rejects(plugin.getContent(first), { code: 'source_access_blocked' });
  payload = track(1, { isSample: true, playUrl64: resources[0].url });
  await assert.rejects(plugin.getContent(first), { code: 'source_access_blocked' });
  payload = track(2, { playUrl64: resources[0].url });
  await assert.rejects(plugin.getContent(first), /不匹配/u);
  await assert.rejects(plugin.getContent({ ...first, id: 'album:32' }), /无效/u);
  for (const url of [
    'https://aod.cos.tx.xmcdn.com.example/group1/x.mp3', 'https://localhost/group1/x.mp3',
    'https://a:b@aod.cos.tx.xmcdn.com/group1/x.mp3', 'https://mobile.ximalaya.com/mobile/redirect/free/play/2/0',
  ]) {
    payload = track(1, { playUrl64: url });
    await assert.rejects(plugin.getContent(first), { code: 'source_media_resolution_failed' });
  }
  assert.equal(resources.length, 2);
});

test('沿用原包的单集标记，拒绝试听、冲突身份和冲突授权字段', async t => {
  const url = 'https://aod.cos.tx.xmcdn.com/group1/one.mp3';
  const normal = { album_id: '31', track_id: '1', isPublic: 1, is_paid: '0', playUrl64: url };
  let payload = normal;
  const resources = await fixture(t, () => payload);
  await plugin.getContent(first);
  for (const fields of [
    { isPreview: 'true' }, { is_trial: 1 }, { is_sample: '1' }, { isTrial: 'unknown' },
    { isPaid: true }, { isAuthorized: true, is_authorized: false }, { isFree: 'maybe' },
    { is_paid: 1, is_free: false, is_authorized: false },
  ]) {
    payload = { ...normal, ...fields };
    await assert.rejects(plugin.getContent(first), { code: 'source_access_blocked' });
  }
  for (const fields of [{ trackId: 2 }, { albumId: 42 }, { track_id: [1] }]) {
    payload = { ...normal, ...fields };
    await assert.rejects(plugin.getContent(first), /不匹配/u);
  }
  payload = { ...normal, playUrl64: url.replace('one', 'one_preview_clip') };
  await assert.rejects(plugin.getContent(first), { code: 'source_media_resolution_failed' });
  assert.equal(resources.length, 1);
});

test('服务返回过期、权限不足和下架时分别提示，不登记音频', async t => {
  let ret;
  const resources = await fixture(t, () => ({ ret }));
  for (const [code, message] of [[401, /失效/u], [726, /权限/u], [924, /下架/u]]) {
    ret = code;
    await assert.rejects(plugin.getContent(first), { code: 'source_access_blocked', message });
  }
  assert.equal(resources.length, 0);
});
