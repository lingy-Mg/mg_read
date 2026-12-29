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

function documentFor(location, state) {
  const poster = image(cover);
  const headings = {
    'main h1': { innerText: '地球 Earth (2023)', getClientRects: visible },
    'main .movie-summary .summary, main .movie-summary': { innerText: '五集纪录片' }
  };
  function card(pathname, title, src, site = origin) {
    return { origin: site, pathname, title, classList: { contains: () => false }, getClientRects: visible,
      closest: () => null, querySelector: key => key === 'img' && src ? image(src) : null, getAttribute: () => null };
  }
  function magnet(value) {
    return {
      getClientRects: visible, title: '全五集',
      href: 'magnet:?xt=urn:btih:' + value + '&tr=http://untrusted.invalid&dn=ignored',
      closest: () => ({ querySelector: () => null, cells: ['全五集', '', '7.05GB', '2年前', '8', '0', '2.1w'].map(innerText => ({ innerText })) })
    };
  }
  const page = Number(location.searchParams.get('page') || 1);
  const next = new URL(location);
  next.searchParams.set('page', '2');
  return {
    body: { innerText: state.message || '' },
    title: state.title || '',
    querySelector: key => headings[key] || null,
    querySelectorAll(key) {
      if (key.includes('#challenge')) return state.challenge ? [{ getClientRects: visible }] : [];
      if (key.includes('password')) return [{ getClientRects: state.form ? visible : () => [] }];
      if (key.includes('main h1')) return [headings['main h1']];
      if (key.includes('.content-rt')) return [{ innerText: '地区：英国', getClientRects: visible }];
      if (key.includes('.rating-main')) return [['豆瓣', '8.4', '6782人评分'], ['IMDb', '8.0', '5.4万人评分']].map(([label, score, votes]) => ({
        closest: () => ({ querySelector: () => ({ innerText: label }) }),
        getClientRects: visible, querySelector: s => ({ innerText: s === '.rating-score' ? score : votes })
      }));
      if (key.includes('magnet:')) {
        if (state.resources) return state.resources.map((name, index) => {
          const row = { 'p a.svg-tf': name, '.size': '5.4GB', '.bottom .end': '昨天', '.seeds-num': '2916',
            '.peers-num': '719', '.completed-num': '2.1w' };
          return { ...magnet(index ? 'cd'.repeat(20) : hash), title: '', innerText: '磁力链接',
            closest: () => ({ querySelector: selector => {
              const value = row[selector.split(',')[0]];
              return value ? { innerText: value } : null;
            } }) };
        });
        if (state.mobile) return [{ ...magnet(hash), title: '', innerText: '手机资源',
          closest: () => ({ querySelector: key => key.includes('.size') ? {innerText:'7.2 GB'} : null }) }];
        return [magnet(hash.toUpperCase()), magnet(hash), magnet('invalid')];
      }
      if (key.includes('main img')) return [poster];
      if (key === 'a[href]' && state.fields) return [
        ...(state.banner ? [{ ...card('/mv/wide', '焦点影片', ''), classList: { contains: key => key === 'carousel-link' } }] : []), {
        ...card('/tv/Kp9P', '', cover), innerText: '片名和全部简介',
        querySelector: selector => selector === 'img' ? poster :
          state.fields[selector.split(',')[0]] ? { innerText: state.fields[selector.split(',')[0]] } : null
      }];
      if (key === 'a[href]') return state.empty ? [] : state.mobile ? [
        { ...card('/tv/Kp9P/', '', cover), innerText: '手机剧集' }, card('/tv/Kp9P', '重复标题', ''),
        { ...card('/mv/hidden', '隐藏', ''), getClientRects: () => [] }
      ] : [
        card('/tv/Kp9P', '地球', cover), card('/tv/Kp9P', '地球', cover),
        card('/tv/fake', '错误站点', cover, 'https://untrusted.invalid'),
        card('/mv/abcd', '电影', 'https://untrusted.invalid/x.webp'),
        ...(page === 1 ? [{ getClientRects: visible, rel: 'next', href: next.href }] : [])
      ];
      return [];
    }
  };
}

async function setup(t) {
  const host = await createSourceTestHarness({ plugin, pluginId: 'org.mgread.hgeme', version: '1.0.11' });
  t.after(() => host.cleanup());
  const state = { logins: 0, reads: 0, signedIn: true, windows: 0 };
  let location;
  await plugin.activate({ ...host.context, webview: {
    async withPage(options, action) {
      if (options.visible) state.windows++;
      return action({
        async navigate(url) {
          if (options.visible) {
            assert.ok([origin + '/user/login', origin + '/'].includes(url));
            state.logins++;
          } else state.reads++;
          location = new URL(state.signedIn ? url : origin + '/user/login');
          if (state.redirected) throw new Error('navigation interrupted');
        },
        async getUrl() { return location?.href || 'about:blank'; },
        async waitForText({ text }) {
          assert.equal(text, '立即登录');
          if (!state.afterVerification) throw Object.assign(new Error('pending'), { code: 'timeout' });
          state.challenge = false;
          location = new URL(origin);
          state.message = state.afterVerification;
        },
        async executeJavaScript(script) {
          const document = documentFor(location, state);
          const getComputedStyle = () => ({visibility:'visible'});
          const result = await runInNewContext('(async () => {' + script + '})()', { location, URL, document, getComputedStyle });
          assert.notEqual(result, undefined);
          // Android rejects undefined properties, including in nested rows.
          const value = structuredClone(result);
          assert.deepEqual(value, JSON.parse(JSON.stringify(value)));
          return value;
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
  const opened = await plugin.discover({ ...root, dialog: { id: button.id, action: 'submit', values: {} } });
  assert.equal(opened.dialogReply.state, 'stay');
  assert.equal(state.logins, 1);
  await assert.rejects(plugin.search({ query: '地球', pageSize: 10, cursor: null }), { code: 'interaction_required' });
});

test('visible verification wins over login routes, stale cards, search and detail; handoff never refreshes', async t => {
  const state = await setup(t);
  state.challenge = true;
  state.signedIn = false;
  const [button] = (await plugin.discover(root)).document.components;
  assert.equal(button.label, '网页验证');
  const reply = await plugin.discover({ ...root, dialog: { id: button.id, action: 'submit', values: {} } });
  assert.equal(reply.dialogReply.state, 'stay');
  assert.equal(state.windows, 1);
  assert.equal(state.logins, 0);
  state.signedIn = true;
  await assert.rejects(plugin.search({ query: '手机', pageSize: 12, cursor: null }), { code: 'interaction_required' });
  await assert.rejects(plugin.getDetail({id:'tv:Kp9P'}), { code: 'interaction_required' });
  state.challenge = false;
  state.title = 'Just a moment...';
  assert.equal((await plugin.discover(root)).document.components[0].label, '网页验证');
  state.title = '';
  state.message = '请先登录';
  assert.equal((await plugin.discover(root)).document.components[0].label, '网页登录');
  state.message = '';
  state.form = true;
  assert.equal((await plugin.discover(root)).document.components[0].label, '网页登录');
  state.form = false;
  state.empty = true;
  state.message = '暂无数据';
  assert.equal((await plugin.discover(root)).document.components[0].type, 'formDialog');
  state.empty = false;
  state.message = '';
  assert.equal((await plugin.discover(root)).document.components[0].id, 'channels');
});

test('restricted phone landing page opens the login form, preserving it on a second tap', async t => {
  const state = await setup(t);
  state.message = '登录后访问受限内容\n您正在查看受限内容，请登录后继续。\n立即登录';
  const [button] = (await plugin.discover(root)).document.components;
  assert.equal(button.label, '网页登录');
  assert.doesNotMatch(button.description, /未完成/);
  const submit = { ...root, dialog: { id: button.id, action: 'submit', values: {} } };
  assert.equal((await plugin.discover(submit)).dialogReply.state, 'stay');
  assert.equal(state.logins, 1);
  state.form = true;
  assert.equal((await plugin.discover(submit)).dialogReply.state, 'stay');
  assert.equal(state.logins, 1);
});

test('only the restricted sign-in prompt after manual verification advances to the official form', async t => {
  const state = await setup(t);
  state.challenge = true;
  const [button] = (await plugin.discover(root)).document.components;
  const submit = { ...root, dialog: { id: button.id, action: 'submit', values: {} } };
  state.afterVerification = '登录后访问受限内容 立即登录';
  assert.equal((await plugin.discover(submit)).dialogReply.state, 'stay');
  assert.equal(state.logins, 1);
  state.challenge = true;
  state.afterVerification = '立即登录';
  await plugin.discover(submit);
  assert.equal(state.logins, 1);
});

test('phone links, duplicated text and list-style magnets keep the actual visible resources', async t => {
  const state = await setup(t);
  state.mobile = true;
  const page = await plugin.search({ query: '手机', pageSize: 10, cursor: null });
  assert.equal(page.items.length, 1);
  assert.equal(page.items[0].title, '手机剧集');
  assert.ok(page.items[0].coverUrl);
  const catalog = await plugin.getChapters({ id: page.items[0].id });
  assert.equal(catalog.items[0].title, '手机资源');
  assert.deepEqual(catalog.items[0].attributes, [{ key: 'size', label: '大小', value: '7.2 GB' }]);
});

const values = item => Object.fromEntries(item.attributes.map(({ key, value }) => [key, value]));

test('same-sized mobile releases keep distinct names, quality, times and all three public counters', async t => {
  const state = await setup(t);
  state.resources = ['Fixture.2026.1080p.WEBRip.x264-DKS.mkv', 'UIndex - Fixture [720p] x265 10bit'];
  const page = await plugin.getChapters({ id: 'tv:Kp9P' });
  assert.deepEqual(page.items.map(r => r.title), state.resources);
  assert.deepEqual(values(page.items[0]), { resolution: '1080P', size: '5.4GB', published: '昨天',
    seeds: '2916', peers: '719', completed: '2.1w' });
  assert.equal(values(page.items[1]).resolution, '720P');
  assert.equal(state.reads, 1);
  assert.doesNotMatch(JSON.stringify(page), /magnet:|untrusted|\.torrent/);
});

test('phone wall keeps the site facts and counts, then reuses named scores without opening individual films', async t => {
  const state = await setup(t);
  state.fields = { '.card-title': '测试影片', '.card-tags': '2026 / 美国 / 剧情 / 喜剧 / 爱情', '.card-score': '6.6',
    '.card-hot': '1.6万', '.card-badge.is-quality': '4K', '.card-badge.is-bt': '7', '.card-badge.is-wp': '34',
    '.card-badge.is-play': '10', '.card-status': '全12集' };
  const wall = async () => (await plugin.discover(root)).document.components[1].children[0].items[0].content;
  const card = await wall();
  assert.equal(card.title, '测试影片');
  assert.deepEqual(values(card), { videoFacts: '2026 / 美国 / 剧情 / 喜剧 / 爱情', rating: '6.6', heat: '1.6万',
    quality: '4K', episodeStatus: '全12集', magnetCount: '7', shareCount: '34', streamCount: '10' });
  assert.equal(state.reads, 1);
  const detail = await plugin.getDetail({ id: card.id });
  assert.ok(detail.attributes.some(a => a.value === 'IMDb 8.0 5.4万人评分'));
  assert.ok(detail.attributes.some(a => a.value === '地区：英国'));
  await plugin.getDetail({ id: 'mv:another' });
  const enriched = values(await wall());
  assert.equal(enriched.imdbRating, '8.0');
  assert.equal(enriched.doubanRating, '8.4');
  assert.equal(enriched.rating, undefined);
  assert.equal(state.reads, 4);
  state.challenge = true;
  await plugin.discover(root);
  state.challenge = false;
  assert.equal(values(await wall()).imdbRating, undefined);
});

test('phone search separates its heading, metadata, cast and ratings, including a missing rating', async t => {
  const state = await setup(t);
  state.fields = { '.card-title': '地球 Earth (2023)', '.int p': '剧集 / 5集 / 英国 / 纪录',
    '.int': '剧集 / 5集 / 英国 / 纪录\n评分：豆瓣 -- / IMDb 8.1 (100)\n主演：甲 / 乙' };
  const { items: [item] } = await plugin.search({ query: '地球', pageSize: 10 });
  assert.equal(item.title, '地球 Earth (2023)');
  assert.equal(item.description, '主演：甲 / 乙');
  assert.deepEqual(values(item), { videoFacts: '剧集 / 5集 / 英国 / 纪录', imdbRating: '8.1' });
});

test('carousel banners do not turn the poster wall into a mixed-orientation list', async t => {
  const state = await setup(t);
  state.banner = true;
  state.fields = { '.card-title': '测试影片', '.card-tags': '2026 / 美国 / 喜剧', '.card-score': '6.6', '.card-hot': '1.6万' };
  const [, wall, featured] = (await plugin.discover(root)).document.components;
  assert.equal(wall.children[0].layout, 'coverGrid');
  assert.deepEqual(wall.children[0].items.map(i => i.content.coverOrientation), ['portrait']);
  assert.equal(featured.children[0].items[0].content.coverOrientation, 'landscape');
  assert.equal(values(wall.children[0].items[0].content).heat, '1.6万');
  assert.equal(state.reads, 1);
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
  assert.equal(catalog.items[0].title, '全五集');
  assert.deepEqual(values(catalog.items[0]), { size: '7.05GB', published: '2年前', seeds: '8', peers: '0', completed: '2.1w' });
  assert.doesNotMatch(JSON.stringify(catalog), /magnet:|untrusted|\.torrent/);
  await assert.rejects(plugin.getContent({ ...request, chapterId: 'btih:' + hash }), { code: 'source_media_resolution_failed' });
  await plugin.getChapters({ ...request, refresh: true });
  assert.equal(state.reads, 2);
  await assert.rejects(plugin.getChapters({ id: 'tv:../user/login' }));
  assert.equal(state.reads, 2);
});
