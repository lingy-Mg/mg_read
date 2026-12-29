import assert from 'node:assert/strict';
import test from 'node:test';
import { createSourceTestHarness, loadSourcePackage, probeReachableResource } from '@mgread/source-testkit';
import * as plugin from '../dist/index.mjs';
import { parseListingCards } from '../src/parser.mts';
import { accountProbe, readHtml, siteFetch } from '../src/session.mts';
import { listingHtml } from './fixtures.mjs';

const pkg = await loadSourcePackage(new URL('../package.json', import.meta.url));

test('the home and account probe pages reject anonymous access without a login attempt', async t => {
  const harness = await createSourceTestHarness({ plugin, pluginId: pkg.mgread.id, version: pkg.version });
  t.after(harness.cleanup);
  for (const path of ['/', accountProbe]) {
    const response = await siteFetch(harness.context, path, {});
    assert.ok(await readHtml(response) === null, 'expected a login prompt on ' + path);
  }
});

test('the sample cover is a public JPEG that requires no session', async t => {
  const harness = await createSourceTestHarness({ plugin, pluginId: pkg.mgread.id, version: pkg.version });
  t.after(harness.cleanup);
  parseListingCards(harness.context, listingHtml);
  await probeReachableResource({
    requests: harness.resourceRequests,
    expectedContentType: /^image\/jpeg/i,
    validatePrefix: bytes => bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff,
    fetch: (url, init) => fetch(url, {
      ...init, headers: { ...init.headers, Range: 'bytes=0-31' }, redirect: 'error', signal: AbortSignal.timeout(15000),
    }),
  });
});
