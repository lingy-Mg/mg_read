/** 新版官网访客链路的有界检查。只断言公开结构和样本状态。 */
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  assertInlineJsonSize, collectDiscoveryContent, collectDiscoveryContinuations, collectDiscoveryTargets,
  createSourceTestHarness, probeResourceGroups, runReadingSourceFlow,
} from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import { discoveryPayloadMaximumBytes } from '../dist/source-discovery-budget.js';

const request = (target, rest = {}) => ({ target, cursor: null, collectionId: null, pageSize: 8, ...rest });

test('live discovery, search, full catalog, sample chapters, and covers', { timeout: 60000 }, async (t) => {
  const harness = await createSourceTestHarness({
    plugin, pluginId: 'org.mgread.aisishuwu', version: '0.2.21', fetch, prefix: 'mgread-aisishuwu-live-',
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
  assert.ok(category && ranking);
  const results = await Promise.all([category, ranking, 'library:original', 'library:latest'].map(async (target) => {
    assert.ok(targets.includes(target));
    const result = await plugin.discover(request(target));
    const items = record(`discover.target.${target}`, result);
    return { result, items };
  }));
  const categoryList = results[0].result;
  const filters = categoryList.document.components.find((component) => component.type === 'filters');
  const order = filters.groups.find((group) => group.id === 'order');
  assert.equal(filters.groups.find((group) => group.id === 'category').selectedOptionId, category.split(':')[1]);
  const sorted = await plugin.discover(request(order.options.find((option) => option.id === 'word').target));
  record('discover.target.sorted', sorted);
  const [continuation] = collectDiscoveryContinuations(categoryList);
  assert.ok(continuation);
  const append = await plugin.discover(request(continuation.target, continuation));
  const seen = new Set(results[0].items.map((book) => book.id));
  assert.ok(record('discover.append.category', append).every((book) => !seen.has(book.id)));

  const book = [...results[0].items, ...home].find((item) => item.chapterCount > 10 && item.access === 'free');
  assert.ok(book);
  const flow = await runReadingSourceFlow({
    plugin, contentId: book.id, searchRequest: { query: book.title, cursor: null, pageSize: 8 },
    suggestionsRequest: { cursor: null, pageSize: 8 },
  });
  assert.equal(flow.detail.chapterCount, flow.chapters.items.length);
  assert.equal(flow.contents.length, 3);
  t.diagnostic(`catalog=${flow.chapters.items.length} textSamples=${flow.contents.length} textUnits=${flow.summary.contentUnits}`);

  const resources = await probeResourceGroups({
    requests: harness.resourceRequests, detail: flow.detail, discoverySurfaces: surfaces,
    searchItems: flow.searchItems, contents: flow.contents, fetch, plugin,
  });
  for (const surface of resources.cover.surfaces) {
    assert.equal(surface.status, 'passed', surface.name);
    t.diagnostic(`${surface.name} cover=${surface.status}`);
  }
});
