/** 新版官网访客链路的有界检查。只断言公开结构和样本状态。 */
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  assertInlineJsonSize, collectDiscoveryContent, collectDiscoveryContinuations, collectDiscoveryTargets,
  createSourceTestHarness, probeResourceGroups,
} from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import { discoveryPayloadMaximumBytes } from '../dist/source-discovery-budget.js';

const request = (target, rest = {}) => ({ target, cursor: null, collectionId: null, pageSize: 8, ...rest });

test('live discovery, search, full catalog, sample chapters, and covers', { timeout: 120000 }, async (t) => {
  const harness = await createSourceTestHarness({
    plugin, pluginId: 'org.mgread.aisishuwu', version: '0.2.23', fetch, prefix: 'mgread-aisishuwu-live-',
    resourceProxy: (_request, index) => `http://127.0.0.1:1234/v1/source-resource/${String(index).padStart(360, 'x')}`,
  });
  t.after(harness.cleanup);

  const surfaces = [];
  function record(name, result) {
    assertInlineJsonSize(result, { maximumBytes: discoveryPayloadMaximumBytes, stage: name });
    const items = collectDiscoveryContent(result);
    assert.ok(items.length > 0, name);
    surfaces.push({ name, items });
    return items;
  }

  const root = await plugin.discover(request(null));
  const home = record('discover.root', root);
  const targets = collectDiscoveryTargets(root);
  const category = targets.find((target) => target.startsWith('category:'));
  const ranking = targets.find((target) => target.startsWith('ranking:'));
  assert.ok(category && ranking && targets.includes('library:original') && targets.includes('library:latest'));
  const results = new Map();
  for (let offset = 0; offset < targets.length; offset += 4) {
    await Promise.all(targets.slice(offset, offset + 4).map(async (target) => {
      await t.test(`discover.target.${target}`, async () => {
        const result = await plugin.discover(request(target));
        results.set(target, { result, items: record(`discover.target.${target}`, result) });
      });
    }));
  }
  const categoryList = results.get(category).result;
  const filters = categoryList.document.components.find((component) => component.type === 'filters');
  const order = filters.groups.find((group) => group.id === 'order');
  assert.equal(filters.groups.find((group) => group.id === 'category').selectedOptionId, category.split(':')[1]);
  for (const option of order.options.filter((option) => option.id !== order.selectedOptionId)) {
    record(`discover.sort.${option.id}`, await plugin.discover(request(option.target)));
  }
  for (const target of [category, ranking, 'library:original', 'library:latest']) {
    const { result, items } = results.get(target);
    const [continuation] = collectDiscoveryContinuations(result);
    if (continuation === undefined) continue;
    const append = await plugin.discover(request(continuation.target, continuation));
    const seen = new Set(items.map((book) => book.id));
    assert.equal(append.kind, 'append');
    assert.equal(append.collectionId, continuation.collectionId);
    assert.ok(record(`discover.append.${target}`, append).every((book) => !seen.has(book.id)));
  }

  const book = [...results.get(category).items, ...home].find((item) => item.chapterCount > 10 && item.access === 'free');
  assert.ok(book);
  const { items: searchItems } = await plugin.search({ query: book.title, cursor: null, pageSize: 8 });
  assert.ok(searchItems.some((item) => item.id === book.id));
  const [detail, { items: catalog }, suggestions] = await Promise.all([
    plugin.getDetail({ id: book.id }),
    plugin.getChapters({ id: book.id }),
    plugin.searchSuggestions({ cursor: null, pageSize: 8 }),
  ]);
  assert.equal(detail.id, book.id);
  assert.equal(detail.contentKind, 'novel');
  assert.equal(detail.chapterCount, catalog.length);
  assert.ok(catalog.length > 0);
  assert.equal(new Set(catalog.map((chapter) => chapter.id)).size, catalog.length);
  assert.ok(catalog.every((chapter, index) => chapter.id && chapter.title && chapter.order === index));
  t.diagnostic(`targets=${targets.length} catalog=${catalog.length} suggestions=${suggestions.items.length}`);

  const readable = catalog.filter((chapter) => chapter.isLocked !== true);
  assert.ok(readable.length >= 3);
  const contents = [];
  for (const [position, chapter] of [
    ['first', readable[0]], ['middle', readable[Math.floor(readable.length / 2)]], ['last', readable.at(-1)],
  ]) {
    await t.test(`content.${position}`, async (sample) => {
      let content;
      try {
        content = await plugin.getContent({ id: book.id, chapterId: chapter.id });
      } catch (error) {
        if (error?.code !== 'source_access_blocked' || !error.message.includes('官网的访问确认')) throw error;
        assert.ok(error.detail.endsWith(chapter.url));
        sample.skip('官网要求阅读确认');
        return;
      }
      assert.equal(content.chapterId, chapter.id);
      assert.equal(content.contentKind, 'novel');
      assert.ok(content.text?.trim());
      contents.push(content);
      sample.diagnostic(`textUnits=${content.text.length}`);
    });
  }

  const resources = await probeResourceGroups({
    requests: harness.resourceRequests, detail, discoverySurfaces: surfaces,
    searchItems, contents, fetch, plugin,
  });
  for (const surface of resources.cover.surfaces) {
    t.diagnostic(`${surface.name} cover=${surface.status}`);
    if (surface.status !== 'notRegistered') assert.equal(surface.status, 'passed', surface.name);
  }
});
