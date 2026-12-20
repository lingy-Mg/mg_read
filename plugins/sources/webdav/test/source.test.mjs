import assert from 'node:assert/strict';
import { mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import test from 'node:test';
import {
  assertStandardSourceContract, collectDiscoveryContent, collectDiscoveryContinuations,
  createSourceTestHarness, loadSourcePackage, probeResourceGroups, runReadingSourceFlow,
} from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import { buildPluginArtifact } from '../tools/mgread.mjs';
import { fixture } from './server.mjs';

const pluginId = 'org.mgread.webdav';
const packageJson = await loadSourcePackage(new URL('../package.json', import.meta.url));
const discover = (target = null, pageSize = 20) => plugin.discover({ target, pageSize, collectionId: null, cursor: null });
const search = (query, pageSize = 20, cursor = null) => plugin.search({ query, pageSize, cursor });
const links = result => result.document.components.flatMap(component =>
  component.categories ?? component.children?.flatMap(child => child.categories ?? []) ?? []);
const link = (result, name) => links(result).find(link => link.title === name).target;

async function prepare(t, options = {}) {
  const server = await fixture(t, options);
  const harness = await createSourceTestHarness({ plugin, pluginId, version: packageJson.version });
  const file = join(harness.context.dataDir, 'webdav.json');
  if (!options.empty) {
    await mkdir(harness.context.dataDir, { recursive: true });
    await writeFile(file, JSON.stringify(server.settings));
  }
  t.after(async () => { await plugin.activate(harness.context); await harness.cleanup(); });
  return { ...harness, ...server, file, key: join(harness.context.dataDir, 'webdav.key') };
}

test('ships a reproducible single-file source with the four supported kinds', async () => {
  assertStandardSourceContract({ plugin, packageJson, pluginId, optionalExports: ['getResource', 'searchSuggestions'] });
  assert.deepEqual(packageJson.mgread.contentKinds, ['novel', 'manga', 'audio', 'video']);
  const first = await buildPluginArtifact();
  assert.deepEqual(first.bytes, (await buildPluginArtifact()).bytes);
  assert.equal(first.fileName, pluginId + '-' + packageJson.version + '.mgplugin.js');
});

test('saves only verified credentials by default, restores after restart, and clears both local files', async t => {
  const { context, file, key, settings, requests, auth, logEvents } = await prepare(t, { empty: true });
  let url;
  const webview = { async open() { return { async navigate(address) { url = address; }, async show() {} }; } };
  await plugin.activate({ ...context, webview });
  const start = await discover();
  assert.equal((await search('test')).items.length, 0);
  assert.equal(requests.length, 0);
  await discover(link(start, '连接 WebDAV'));
  assert.equal(new URL(url).hostname, '127.0.0.1');
  assert.match(await (await fetch(url)).text(), /type="password"/u);
  const submit = (options = {}, origin = new URL(url).origin) => fetch(url, {
    method: 'POST', headers: { origin }, body: new URLSearchParams({ ...settings, action: 'connect', ...options }),
  });
  assert.equal((await submit({}, 'https://elsewhere.invalid')).status, 403);
  assert.match(await (await submit()).text(), /HTTPS/u);
  assert.equal(requests.length, 0);
  assert.match(await (await submit({ http: 'on', password: 'wrong' })).text(), /访问被拒绝/u);
  await assert.rejects(readFile(file), { code: 'ENOENT' });
  assert.match(await (await submit({ http: 'on' })).text(), /连接成功/u);
  const record = await readFile(file, 'utf8');
  assert.equal(JSON.parse(record).version, 2);
  assert.equal((await readFile(key)).length, 32);
  assert.ok(!record.includes(settings.password) && !record.includes(auth) && !record.includes(settings.username));
  await plugin.activate({ ...context, webview });
  const root = await discover();
  assert.equal(collectDiscoveryContent(root).length, 3);
  await discover(link(await discover(link(root, '连接设置')), '编辑或断开连接'));
  const html = await (await fetch(url)).text();
  assert.match(html, /留空会沿用/u);
  assert.ok(!html.includes('special-'));
  const output = JSON.stringify([start, root, html, logEvents]);
  assert.ok(!output.includes(settings.password) && !output.includes(auth));
  assert.match(await (await submit({ action: 'clear' })).text(), /已清除本机连接/u);
  await assert.rejects(readFile(file), { code: 'ENOENT' });
  await assert.rejects(readFile(key), { code: 'ENOENT' });
  assert.deepEqual(await readdir(context.dataDir), []);
  assert.equal(collectDiscoveryContent(await discover()).length, 0);
  await plugin.activate(context);
  assert.equal(collectDiscoveryContent(await discover()).length, 0);
});

test('reuses a blank password only for the same account and root, and retains the old login on failure', async t => {
  const { context, file, settings, requests, auth, changePassword } = await prepare(t);
  const other = await fixture(t);
  let url;
  const webview = { async open() { return { async navigate(address) { url = address; }, async show() {} }; } };
  await plugin.activate({ ...context, webview });
  const edit = () => discover('configure');
  const submit = async options => (await fetch(url, {
    method: 'POST', headers: { origin: new URL(url).origin },
    body: new URLSearchParams({ ...settings, action: 'connect', http: 'on', password: '', ...options }),
  })).text();
  await edit();
  assert.match(await submit({ url: other.settings.url }), /重新输入密码/u);
  assert.match(await submit({ url: settings.url + '/changed' }), /重新输入密码/u);
  assert.match(await submit({ username: 'different' }), /重新输入密码/u);
  assert.equal(other.requests.length + requests.length, 0);
  const saved = await readFile(file);
  assert.match(await submit({ password: 'wrong' }), /访问被拒绝/u);
  assert.deepEqual(await readFile(file), saved);
  assert.equal(collectDiscoveryContent(await discover()).length, 3);
  assert.match(await submit({ url: settings.url + '/' }), /连接成功/u);
  assert.equal(requests.at(-1).headers.authorization, auth);
  await edit();
  const fresh = '新 密码+123&:';
  changePassword(fresh);
  assert.match(await submit({ password: fresh }), /连接成功/u);
  await plugin.activate(context);
  assert.equal(collectDiscoveryContent(await discover()).length, 3);
  assert.notEqual(requests.at(-1).headers.authorization, auth);
});

test('migrates 1.0.0 automatically, preserves private covers across restart and excludes credentials from request logs', async t => {
  const { context, file, settings, auth, resourceRequests } = await prepare(t);
  const logs = [];
  const http = { fetch(url, init) {
    logs.push(JSON.stringify({ url, init }));
    return context.http.fetch(url, init);
  } };
  await plugin.activate({ ...context, http });
  const items = collectDiscoveryContent(await discover());
  assert.equal(items.length, 3);
  const record = await readFile(file, 'utf8');
  assert.equal(JSON.parse(record).version, 2);
  assert.ok(!record.includes(settings.password));
  const cover = resourceRequests.find(entry => entry.kind === 'image');
  await plugin.activate({ ...context, http });
  assert.equal((await plugin.getResource(cover)).mimeType, 'image/png');
  assert.deepEqual(collectDiscoveryContent(await discover()).map(item => item.id), items.map(item => item.id));
  assert.ok(logs.length >= 3);
  assert.ok(logs.every(line => !line.includes(auth) && !line.includes(settings.password) && !line.toLowerCase().includes('authorization')));
});

test('refuses damaged saved credentials without sending a request or overwriting the record', async t => {
  const { context, file, requests } = await prepare(t);
  await discover();
  const record = JSON.parse(await readFile(file, 'utf8'));
  record.tag = (record.tag[0] === 'A' ? 'B' : 'A') + record.tag.slice(1);
  await writeFile(file, JSON.stringify(record));
  await plugin.activate(context);
  const before = requests.length;
  assert.match((await discover()).document.components[0].text, /无法读取已保存/u);
  assert.equal(requests.length, before);
  assert.deepEqual(JSON.parse(await readFile(file, 'utf8')), record);
});

test('handles DAV href variants, natural ordering, folder pages, file continuations and recursive search', async t => {
  const { requests, auth } = await prepare(t);
  const root = await discover(null, 1);
  const items = [...collectDiscoveryContent(root)];
  let [more] = collectDiscoveryContinuations(root);
  while (more) {
    const page = await plugin.discover({ ...more, pageSize: 1 });
    assert.equal(page.kind, 'append');
    items.push(...collectDiscoveryContent(page));
    [more] = collectDiscoveryContinuations(page);
  }
  assert.deepEqual(items.map(item => item.title).sort(), ['书 & 画 #1', '测试音乐', '测试录像'].sort());
  assert.equal((await search('书 & 画')).items[0].id, items.find(item => item.contentKind === 'novel').id);
  const first = await search('测试', 1);
  assert.ok(first.nextCursor);
  const second = await search('测试', 1, first.nextCursor);
  assert.notEqual(second.items[0].id, first.items[0].id);
  await assert.rejects(search('其他', 1, first.nextCursor), { code: 'source_access_blocked' });
  const nested = await discover(link(await discover(link(root, '更深')), '一级'));
  const note = collectDiscoveryContent(nested)[0];
  assert.equal((await search('随笔 100%')).items[0].id, note.id);
  const catalog = await plugin.getChapters(note);
  assert.deepEqual(catalog.items.map(item => item.title), ['题记', '正文']);
  assert.equal(requests.find(r => r.method === 'GET').path, '/dav/目录/更深/一级/随笔 100%.md');
  assert.ok(requests.every(r => r.headers.authorization === auth && r.path.startsWith('/dav/目录/')));
  assert.ok(requests.filter(r => r.method === 'PROPFIND').every(r => r.headers.depth === '1' && r.body.includes('resourcetype')));
  assert.ok(requests.every(r => ['GET', 'PROPFIND'].includes(r.method)));
});

test('keeps large folder listings navigable beyond the first category group', async t => {
  const files = Object.fromEntries(Array.from({ length: 68 }, (_, i) => ['目录' + i + '/书.txt', '正文']));
  files['目录67/最后一本.txt'] = '尾页';
  const { requests } = await prepare(t, { files, anonymous: true, denied: '目录2/' });
  const first = await discover();
  const middle = await discover(link(first, '下一页文件夹'));
  const last = await discover(link(middle, '下一页文件夹'));
  assert.equal(links(middle).filter(item => item.title.startsWith('目录')).length, 30);
  assert.equal(collectDiscoveryContent(await discover(link(last, '目录67')))[0].title, '书');
  assert.equal(link(await discover(link(last, '上一页文件夹')), '目录30'), link(middle, '目录30'));
  const start = requests.length;
  const result = await search('最后一本');
  assert.deepEqual(result.items.map(item => item.title), ['最后一本']);
  assert.equal(result.nextCursor, null);
  assert.equal(requests.slice(start).filter(r => r.path === '/dav/目录/').length, 1);
  const partial = await search('书', 100);
  assert.ok(partial.items.length > 0 && partial.nextCursor);
  const next = await search('书', 100, partial.nextCursor);
  assert.ok(next.items.length > 0 && next.items.every(item => !partial.items.some(entry => entry.id === item.id)));
});

test('refreshes edited UTF-16 text and rejects an HTML response masquerading as a book', async t => {
  const files = { '开篇.txt': Buffer.from('\ufeff第一章 起点\n内容', 'utf16le'), '登录.txt': '<html>login</html>' };
  await prepare(t, { files, anonymous: true });
  const item = (await search('开篇')).items[0];
  const before = await plugin.getChapters(item);
  assert.equal(before.items[0].title, '第一章 起点');
  files['开篇.txt'] = '第一章 起点\n内容\n第二章 终点\n内容';
  const updated = await plugin.getChapters({ id: item.id, refresh: true });
  assert.equal(updated.items.length, 2);
  assert.equal(updated.items[0].id, before.items[0].id);
  await assert.rejects(plugin.getChapters((await search('登录')).items[0]), { code: 'source_access_blocked' });
});

test('reads Chinese chapters, authenticates image requests and does not mix up identities', async t => {
  const { resourceRequests, requests, logEvents, auth, settings } = await prepare(t);
  const root = await discover();
  const album = await discover(link(root, '图册 甲'));
  const novel = collectDiscoveryContent(root).find(item => item.contentKind === 'novel');
  const comic = collectDiscoveryContent(album)[0];
  const flow = await runReadingSourceFlow({
    plugin, contentId: novel.id, searchRequest: { query: novel.title, pageSize: 20, cursor: null },
  });
  assert.deepEqual(flow.contents.map(c => c.title), ['第一章 出发', '第二章 旅途', '第三章 归来']);
  assert.match(flow.contents[1].text, /处处闻啼鸟/u);
  assert.equal(requests.filter(r => r.method === 'GET').length, 1);
  assert.equal(requests.find(r => r.method === 'GET').path, '/dav/目录/书 & 画 #1.txt');
  await assert.rejects(plugin.getContent({ id: comic.id, chapterId: flow.contents[0].chapterId }), { code: 'source_access_blocked' });
  const images = await runReadingSourceFlow({
    plugin, contentId: comic.id, searchRequest: { query: comic.title, pageSize: 20, cursor: null },
  });
  const pages = images.contents[0].pages;
  assert.deepEqual(pages.map(page => page.index), [0, 1, 2]);
  const descriptors = pages.map(page => resourceRequests.find(entry => entry.projectedUrl === page.url));
  assert.deepEqual(descriptors.map(entry => entry.url.split('/').at(-1)), ['1.png', '2.png', '10.png']);
  const before = requests.length;
  await assert.rejects(plugin.getResource({ ...descriptors[0], url: descriptors[1].url }), { code: 'source_access_blocked' });
  assert.equal(requests.length, before);
  const groups = await probeResourceGroups({
    plugin, requests: resourceRequests, contents: images.contents, detail: images.detail, searchItems: images.searchItems,
    discoverySurfaces: [{ name: 'root', items: [novel] }, { name: 'album', items: [comic] }], contentKind: 'manga',
  });
  assert.equal(groups.cover.status, 'passed');
  assert.equal(groups.comicImages.status, 'passed');
  const output = JSON.stringify([images, flow, resourceRequests, logEvents]);
  assert.ok(!output.includes(settings.password) && !output.includes(auth));
});

for (const anonymous of [true, false]) {
  test('media groups, seek and authenticated header isolation, anonymous=' + anonymous, async t => {
    const { resourceRequests, requests, settings, auth, context } = await prepare(t, { anonymous });
    const items = collectDiscoveryContent(await discover());
    for (const kind of ['audio', 'video']) {
      const item = items.find(entry => entry.contentKind === kind);
      const flow = await runReadingSourceFlow({
        plugin, contentId: item.id, searchRequest: { query: item.title, pageSize: 20, cursor: null },
      });
      const media = flow.contents[0].media;
      assert.equal(media.resourceType, kind);
      assert.equal(media.resourcePolicy, 'sessionOnly');
      assert.deepEqual(media.headers, {});
      const entry = resourceRequests.find(entry => entry.projectedUrl === media.url);
      assert.deepEqual(entry.headers, {});
      assert.equal(requests.filter(r => r.method === 'GET' && r.path.endsWith(kind === 'audio' ? '.wav' : '.mp4')).length, 0);
      if (!anonymous) {
        assert.ok(!JSON.stringify([entry, media]).includes(settings.password) && !JSON.stringify(entry).includes(auth));
        assert.equal((await fetch(entry.url + 'x')).status, 404);
      }
      const content = await fetch(entry.url, { headers: { Range: 'bytes=0-11' } });
      assert.equal(content.status, 206);
      assert.equal(content.headers.get('content-range'), 'bytes 0-11/16');
      assert.match(await content.text(), kind === 'audio' ? /WAVE/u : /ftyp/u);
      assert.equal(requests.at(-1).headers.authorization, anonymous ? undefined : auth);
      assert.equal(requests.at(-1).headers.range, 'bytes=0-11');
      const invalid = await fetch(entry.url, { headers: { Range: 'bytes=80-90' } });
      assert.equal(invalid.status, 416);
      assert.equal(invalid.headers.get('content-range'), 'bytes */16');
    }
    const saved = resourceRequests.find(entry => entry.kind === 'audio');
    await plugin.activate(context);
    if (!anonymous) await assert.rejects(fetch(saved.url));
  });
}

test('rejects redirects, login pages, unreadable root folders, files and stale connection IDs', async t => {
  const { context, file, origin, requests, settings } = await prepare(t, { anonymous: true });
  const [oldItem] = collectDiscoveryContent(await discover());
  for (const path of ['/redirect/', '/html/', '/dtd/', '/blocked/', '/file/']) {
    await writeFile(file, JSON.stringify({ ...settings, url: origin + path }));
    await plugin.activate(context);
    const result = await discover();
    assert.equal(result.document.components[0].type, 'text');
    assert.ok(links(result).some(link => link.title === '连接 WebDAV'));
    await assert.rejects(plugin.getDetail(oldItem), { code: 'source_access_blocked' });
  }
  assert.ok(!requests.some(request => request.path === '/sensitive/'));
});
