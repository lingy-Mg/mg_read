import assert from'node:assert/strict';import test from'node:test';import*as plugin from'../dist/index.mjs';test('legacy bookmarks retain their original book and chapter routes',async()=>{const resources=[],list='<div class="grid"><a href="/book/39328.html"><img src="/cover.jpg" alt="凡人修仙传"><h3>凡人修仙传</h3><p class="line-clamp-2">简介</p></a></div>',detail='<h1 class="text-2xl">凡人修仙传</h1><div class="line-clamp-3">详细简介</div><a id="chapter-pos-1" href="/play/39328/23406840.html"><span class="text-sm text-gray-700">第一集</span></a>',play='<script>const player={url:"https://media.example/one.m4a"};</script>';await plugin.activate({log:{info(){},warn(){}},resource:{proxy(v){resources.push(v);return`http://127.0.0.1/resource/${resources.length}`;}},http:{async fetch(input){const url=String(input);return new Response(url.includes('/play/')?play:url.includes('/book/')?detail:list);}}});const id='audio:39328';const info=await plugin.getDetail({id});assert.equal(info.description,'详细简介');const chapters=await plugin.getChapters({id});const content=await plugin.getContent({id,chapterId:chapters.items[0].id});assert.equal(content.media.resourceType,'audio');assert.equal(resources.find(v=>v.kind==='audio').url,'https://media.example/one.m4a');});

test('legacy detail falls back to HTTP only when browser sessions are unavailable', async () => {
  await plugin.activate({
    log: { info() {}, warn() {} }, resource: { proxy: v => v.url },
    browser: { sessionV1: { async request() { throw Object.assign(new Error('unsupported'), { code: 'unsupported' }); } } },
    http: { fetch: async () => new Response('<h1 class="text-2xl">旧书</h1>') },
  });
  assert.equal((await plugin.getDetail({ id: 'audio:39328' })).title, '旧书');
});

async function setupAlbums(change = row => row) {
  const resources = [], calls = [];
  const items = Array.from({ length: 13 }, (_, i) => ({
    id: 100 + i, album_id: 20 + i, title: '专辑' + i, cover_url: 'https://file.tingyou8.vip/pic/cover.jpg',
  }));
  await plugin.activate({
    log: { info() {} }, errors: { raise(code) { throw Error(code); } },
    resource: { proxy(value) { resources.push(value); return 'http://127.0.0.1/r/' + resources.length; } },
    http: { async fetch(input) {
      const u = new URL(input);
      calls.push(u.pathname);
      assert.equal(u.hostname, 'm.i275.com');
      if (u.pathname === '/tingyou-app/rank' || u.pathname === '/tingyou-app/search') {
        return Response.json({ code: 200, data: { items: [...items, items[0], { album_id: 0, title: '未收录' }] } });
      }
      assert.equal(u.pathname, '/api/albums/20/tracks');
      const page = Number(u.searchParams.get('page'));
      const track = change({ album_id: 20, album_name: '专辑0', title: '章节' + page, id: 300 + page,
        price: page === 2 ? 1 : 0, audio_url: 'https://play.365ting.com/tingyou/stream?album=20&idx=' + page });
      return Response.json({ code: 200, total: 2, data: [track] });
    } },
  });
  return { calls, resources };
}

test('ranking and search use album IDs and keep the remaining entries on each page', async () => {
  const { calls } = await setupAlbums();
  const request = { target: null, cursor: null, collectionId: null, pageSize: 50 };
  const list = (await plugin.discover(request)).document.components[0].children[0];
  assert.equal(list.items.length, 10);
  assert.equal(list.items[0].content.id, 'album:20');
  const tail = await plugin.discover({ ...list.continuation, collectionId: list.id, pageSize: 50 });
  assert.equal(tail.items.length, 3);
  assert.equal(tail.continuation, null);
  assert.deepEqual(calls, ['/tingyou-app/rank']);
  await assert.rejects(plugin.discover({ ...request, cursor: 'home:1' }));
  await assert.rejects(plugin.discover({ ...request, target: 'home', cursor: 'other:1' }));
  const q = { query: '专辑', cursor: null, pageSize: 10 };
  const first = await plugin.search(q);
  const second = await plugin.search({ ...q, cursor: first.nextCursor });
  assert.equal(first.items[0].id, 'album:20');
  assert.deepEqual(second.items.map(x => x.id), ['album:30', 'album:31', 'album:32']);
  assert.equal(second.nextCursor, null);
});

test('cold detail, paginated tracks and locked items keep identities separate from old bookmarks', async () => {
  const { resources, calls } = await setupAlbums();
  const id = 'album:20';
  const info = await plugin.getDetail({ id });
  assert.equal(info.title, '专辑0');
  assert.equal(info.chapterCount, 2);
  const { items, groups } = await plugin.getChapters({ id });
  assert.deepEqual(items.map(t => t.id), ['album:20:301', 'album:20:302']);
  assert.deepEqual(groups[0].episodes, items);
  assert.equal(items[1].isLocked, true);
  const result = await plugin.getContent({ id, chapterId: items[0].id });
  assert.equal(result.media.resourceType, 'audio');
  assert.equal(result.media.resourcePolicy, 'sessionOnly');
  await assert.rejects(plugin.getContent({ id, chapterId: 'audio:20:301' }));
  await assert.rejects(plugin.getContent({ id, chapterId: items[1].id }), /interaction_required/);
  assert.equal(resources.length, 1);
  assert.equal(calls.length, 3);
});

test('rejects mismatched and repeated track pages', async () => {
  await setupAlbums(row => ({ ...row, album_id: 21 }));
  await assert.rejects(plugin.getChapters({ id: 'album:20' }), /catalog/);
  await setupAlbums(row => ({ ...row, id: 301 }));
  await assert.rejects(plugin.getChapters({ id: 'album:20' }), /track/);
});
