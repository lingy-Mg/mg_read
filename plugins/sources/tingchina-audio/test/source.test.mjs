import assert from 'node:assert/strict';
import test from 'node:test';
import * as plugin from '../dist/index.mjs';

function response(value) { return Response.json(value); }

test('i275 supports search, detail, chapters and audio proxy', async () => {
  const resources = [];
  await plugin.activate({ cacheDir: 'fixture-cache', log: { info() {}, warn() {} }, errors: { raise({ message }) { throw new Error(message); } }, resource: { proxy(value) { resources.push(value); return `http://127.0.0.1/resource/${resources.length}`; } }, http: { async fetch(input) {
    const url = String(input);
    if (url.includes('/tingyou-app/search')) return response({ data: { items: [{ id: 'book-a', book_id: 'book-a', album_id: 157, title: 'Sample Audio', author: 'Author', teller: 'Narrator', source: 'local', user_count: 3, play_count: 9, count: 2, cover_url: 'https://file.tingyou8.vip/pic/cover.jpg', extracted: true }] } });
    if (url.includes('/api/albums/157/tracks')) return response({ total: 2, data: [{ id: 76924, title: '第1集', track_no: 1, audio_url: 'https://www.i275.com/api/audio/76924', album_name: 'Sample Audio', cover_url: 'https://file.tingyou8.vip/pic/cover.jpg' }, { id: 76925, title: '第2集', track_no: 2, price: 2, audio_url: 'https://www.i275.com/api/audio/76925', album_name: 'Sample Audio', cover_url: 'https://file.tingyou8.vip/pic/cover.jpg' }] });
    if (url.includes('/tingyou-app/rank')) return response({ data: { items: [{ id: 'book-a', album_id: 157, title: 'Sample Audio', count: 2, cover_url: 'https://file.tingyou8.vip/pic/cover.jpg' }] } });
    throw new Error(`unexpected ${url}`);
  } } });
  const search = await plugin.search({ query: 'sample', cursor: null, pageSize: 5 });
  assert.equal(search.items[0].id, 'audio:157');
  const detail = await plugin.getDetail({ id: search.items[0].id });
  assert.equal(detail.title, 'Sample Audio');
  assert.equal(detail.author, 'Narrator');
  assert.ok(detail.attributes.some((item) => item.key === 'teller' && item.value === 'Narrator'));
  assert.ok(detail.attributes.some((item) => item.key === 'source' && item.value === 'local'));
  const chapters = await plugin.getChapters({ id: detail.id });
  assert.equal(chapters.items.length, 2);
  const content = await plugin.getContent({ id: detail.id, chapterId: chapters.items[0].id });
  assert.equal(content.media.resourceType, 'audio');
  assert.equal(resources.find((value) => value.kind === 'audio').url, 'https://www.i275.com/api/audio/76924');
  assert.equal(chapters.items[1].isLocked, true);
  await assert.rejects(plugin.getContent({ id: detail.id, chapterId: chapters.items[1].id }), /目录未提供可播放的音频地址/u);
  await assert.rejects(plugin.getContent({ id: detail.id, chapterId: 'audio:157:99999' }), /目录未提供可播放的音频地址/u);
  assert.equal(resources.filter((value) => value.kind === 'audio').length, 1);
});

test('i275 discovery exposes ranking sections and categories', async () => {
  const calls = [];
  await plugin.activate({ cacheDir: 'fixture-cache', log: { info() {}, warn() {} }, resource: { proxy: (value) => value.url }, http: { async fetch(input) {
    const url = String(input);
    if (url.includes('/tingyou-app/rank')) { calls.push(url); return response({ data: { items: [{ id: 'book-a', album_id: 157, title: 'Sample Audio', count: 2 }] } }); }
    throw new Error(`unexpected ${url}`);
  } } });
  const root = await plugin.discover({ target: null, cursor: null, collectionId: null, pageSize: 5 });
  assert.equal(root.document.components[0].title, '热门提取');
  assert.equal(root.document.components.at(-1).children[0].categories.length, 2);
  const category = await plugin.discover({ target: 'category:extract', cursor: null, collectionId: null, pageSize: 1 });
  assert.equal(category.document.components[0].children[0].items[0].content.id, 'audio:157');
  assert.equal(category.document.components[0].children[0].continuation, null);
  assert.equal(calls.length, 2);
});
