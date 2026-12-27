import assert from 'node:assert/strict';
import test from 'node:test';
import { readFile } from 'node:fs/promises';
import { createSourceTestHarness, assertStandardSourceContract } from '../../packages/mg_read_source_testkit/index.js';

export function verifyReader(testUrl, fixture) {
  const at = relative => new URL('../' + relative, testUrl);
  test('public contract and deterministic single-file artifact', async () => {
    const plugin = await import(at('dist/index.mjs'));
    const packageJson = JSON.parse(await readFile(at('package.json'), 'utf8'));
    assertStandardSourceContract({ plugin, packageJson, pluginId: packageJson.mgread.id, optionalExports: ['searchSuggestions'] });
    const { buildPluginArtifact } = await import(at('tools/mgread.mjs'));
    const a = await buildPluginArtifact(), b = await buildPluginArtifact();
    assert.equal(a.fileName, packageJson.mgread.id + '-' + packageJson.version + '.mgplugin.js');
    assert.ok(a.bytes.equals(b.bytes));
  });

  test('catalog, chapter ownership and public content', async t => {
    const plugin = await import(at('dist/index.mjs'));
    const { mgread, version } = JSON.parse(await readFile(at('package.json'), 'utf8'));
    const calls = [];
    const host = await createSourceTestHarness({
      plugin, version, pluginId: mgread.id,
      async fetch(input) {
        const url = new URL(input instanceof Request ? input.url : input);
        const key = url.pathname + url.search;
        calls.push(key);
        const value = fixture.routes[key];
        if (!value) throw Error('Unexpected request ' + key);
        const response = new Response(typeof value === 'string' ? value : JSON.stringify(value));
        Object.defineProperty(response, 'url', { value: url.href });
        return response;
      },
    });
    t.after(host.cleanup);
    const id = 'work:' + Buffer.from(fixture.work).toString('base64url');
    const detail = await plugin.getDetail({ id });
    assert.equal(detail.id, id);
    assert.equal(detail.title, '样书');
    const catalog = await plugin.getChapters({ id });
    assert.deepEqual(catalog.items.map(row => row.title), fixture.titles ?? ['上篇']);
    assert.equal(new Set(catalog.items.map(x => x.id)).size, catalog.items.length);
    const chapterId = catalog.items[0].id;
    const result = await plugin.getContent({ id, chapterId });
    assert.equal(result.chapterId, chapterId);
    assert.equal(result.contentKind, mgread.contentKinds[0]);
    if (result.contentKind === 'novel') {
      assert.equal(result.text, fixture.text ?? '甲段\n乙段');
      assert.deepEqual(result.pages, []);
    } else {
      assert.equal(result.text, null);
      assert.deepEqual(result.pages.map(x => x.index), [0, 1]);
      assert.equal(new Set(result.pages.map(x => x.id)).size, 2);
      assert.equal(host.resourceRequests.length, 2);
      assert.ok(host.resourceRequests[0].url.includes('1.'));
      assert.ok(host.resourceRequests[1].url.includes('2.'));
    }
    const count = calls.length;
    await assert.rejects(plugin.getDetail({ id: 'work:' + Buffer.from('//untrusted.invalid/').toString('base64url') }));
    await assert.rejects(plugin.getContent({ id, chapterId: 'chapter:YmFk' }));
    if (fixture.locked) await assert.rejects(plugin.getContent({ id, chapterId: catalog.items[1].id }));
    assert.equal(calls.length, count);
  });
}
