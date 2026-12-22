/** Deterministic scheduling probes. No browser, cookies or external network. */
import assert from 'node:assert/strict';
import { AsyncLocalStorage } from 'node:async_hooks';
import { setImmediate as tick } from 'node:timers/promises';
import test from 'node:test';
import { bindBrowserPriority } from '../dist/browser-work.js';
import { createPluginWebViewApi } from '../dist/plugin-webview-page.js';
import { requestPluginBrowserSession } from '../dist/plugin-browser-session.js';

const scope = (signal = new AbortController().signal) => ({
  signal, deadlineUnixMs: String(Date.now() + 4000),
});
function setup(reply = () => ({})) {
  const scopes = new AsyncLocalStorage();
  const calls = [], logs = [];
  const provider = { async request(r) { calls.push(r); return reply(r); } };
  const create = (pluginId = 'org.test.a') => createPluginWebViewApi({
    pluginId, pluginName: 'Fixture', provider,
    log: (_, message) => logs.push(message),
    withScope: fn => fn(scopes.getStore() ?? scope()),
  });
  const session = (transport = 'html') => requestPluginBrowserSession(provider, 'org.test.a', {
    presentation: 'hidden', interaction: 'silent', transport, version: 1, sessionKey: 'test',
    method: 'GET', headers: {}, url: 'https://fixture.invalid/', timeoutMs: 1500, maxResponseBytes: 1024, body: null,
  }, new AbortController().signal, String(Date.now() + 2000));
  return { api: create(), create, provider, scopes, session, calls, logs };
}

test('whole callback stays exclusive across contexts and legacy commands, other sources run', async () => {
  const hold = Promise.withResolvers();
  const entered = Promise.withResolvers();
  const events = [];
  let url;
  const { api, create, session, calls } = setup(r => {
    if (r.operation === 'page.navigate') url = r.url;
    if (r.operation === 'page.getUrl') return { url };
    if (r.operation === 'request') return { version: 1, status: 200, finalUrl: r.url, headers: {}, body: r.transport };
    return {};
  });
  const read = (context, id) => context.withPage(async page => {
    events.push('start-' + id);
    await page.navigate('https://fixture.invalid/' + id);
    if (id === 1) { entered.resolve(); await hold.promise; }
    events.push(await page.getUrl());
  });
  const first = read(api, 1);
  await entered.promise;
  const second = read(create(), 2);
  const other = create('org.test.b').withPage(async () => 42);
  const legacy = session();
  assert.equal(await other, 42);
  assert.equal((await session('http')).body, 'http');
  assert.deepEqual(events, ['start-1']);
  assert.ok(!calls.some(r => r.transport === 'html'));
  hold.resolve();
  await Promise.all([first, second, legacy]);
  assert.deepEqual(events, ['start-1','https://fixture.invalid/1','start-2','https://fixture.invalid/2']);
  const reservations = calls.filter(r => r.operation === 'page.open').map(r => r.reservation);
  assert.equal(new Set(reservations).size, 3);
  assert.deepEqual(calls.filter(r => r.operation === 'page.release').map(r => r.reservation).sort(), reservations.sort());
});

test('nested entry, legacy handles and leaked scoped pages cannot wait on their own owner', async () => {
  const { api, create, session } = setup();
  const old = await api.open();
  let leaked;
  await api.withPage({ timeoutMs: 500 }, async page => {
    leaked = page;
    await assert.rejects(api.withPage(() => 0), { code: 'invalid_request' });
    await assert.rejects(create().withPage(() => 0), { code: 'invalid_request' });
    await assert.rejects(api.open(), { code: 'invalid_request' });
    await assert.rejects(page.close(), { code: 'invalid_request' });
    await assert.rejects(old.getUrl(), { code: 'invalid_request' });
    await assert.rejects(session(), { code: 'invalid_request' });
    await page.navigate('https://fixture.invalid/after');
  });
  await assert.rejects(leaked.getUrl(), { code: 'cancelled' });
  await assert.rejects(api.withPage({ timeoutMs: 500 }, () => ({
    then(resolve, reject) { api.withPage(() => 1).then(resolve, reject); },
  })), { code: 'invalid_request' });
  await assert.rejects(api.withPage(() => { throw new Error('expected'); }), /expected/);
  assert.equal(await api.withPage(() => 42), 42);
});

test('source network tasks share the normal lease and do not retain it on cancellation', async () => {
  const started = Promise.withResolvers(), resume = Promise.withResolvers();
  const { api, create, session, scopes, calls } = setup(r => ({ network: r.network, html: 'next' }));
  const owner = new AbortController();
  let page;
  const reading = scopes.run(scope(owner.signal), () => api.withPage({ network: 'source' }, async current => {
    page = current;
    await assert.rejects(create().withPage(() => 0), { code: 'invalid_request' });
    await assert.rejects(api.open(), { code: 'invalid_request' });
    await assert.rejects(session(), { code: 'invalid_request' });
    started.resolve();
    await resume.promise;
  }));
  await started.promise;
  const queued = create().withPage(next => next.getHtml());
  assert.equal(await create('org.test.other').withPage(() => 'other'), 'other');
  assert.equal(calls.filter(r => r.pluginId === 'org.test.a').length, 1);
  owner.abort();
  await assert.rejects(reading, { code: 'cancelled' });
  assert.equal(await queued, 'next');
  await assert.rejects(page.navigate('https://fixture.invalid/stale'), { code: 'cancelled' });
  assert.ok(!calls.some(r => r.operation === 'page.navigate'));
  resume.resolve();
});

test('deadline includes waiting, queued abort unlinks immediately and no abandoned job reaches host', async () => {
  const { api, scopes, calls } = setup();
  const hold = Promise.withResolvers();
  const page = await api.open();
  const first = api.withPage(() => hold.promise);
  await tick();
  const cancel = new AbortController();
  const aborted = scopes.run(scope(cancel.signal), () => api.withPage(() => assert.fail('queued callback ran')));
  cancel.abort();
  await assert.rejects(aborted, { code: 'cancelled' });
  await assert.rejects(page.getUrl({ timeoutMs: 15 }), { code: 'timeout' });
  hold.resolve();
  await first;
  assert.ok(!calls.some(r => r.operation === 'page.getUrl'));
  assert.equal(calls.filter(r => r.operation === 'page.open').length, 2);
});

test('hung callback and provider cannot retain a lease, late continuations cannot navigate', async () => {
  const stuck = Promise.withResolvers(), late = Promise.withResolvers();
  const { api, calls } = setup(r => r.operation === 'page.html' ? stuck.promise : {});
  let continuation;
  await assert.rejects(api.withPage({ timeoutMs: 30 }, page => {
    continuation = late.promise.then(() => page.navigate('https://fixture.invalid/late'));
    return stuck.promise;
  }), { code: 'timeout' });
  late.resolve();
  await assert.rejects(continuation, { code: 'cancelled' });
  await assert.rejects(api.withPage({ timeoutMs: 40 }, page => page.getHtml()), { code: 'timeout' });
  assert.ok(calls.find(r => r.operation === 'page.html').signal.aborted);
  assert.equal(await api.withPage(() => 'next'), 'next');
  assert.ok(!calls.some(r => r.operation === 'page.navigate'));
  stuck.resolve({ html: 'late' });
});

test('returning without awaiting page commands cancels both lanes and drops queued work', async () => {
  const stuck = Promise.withResolvers();
  const { api, calls } = setup(r => ['page.html', 'page.hide'].includes(r.operation) ? stuck.promise : {});
  await api.withPage(async page => {
    void page.getHtml();
    void page.hide();
    void page.navigate('https://fixture.invalid/late');
    await tick();
  });
  assert.equal(await api.withPage(() => 42), 42);
  assert.equal(calls.find(r => r.operation === 'page.html').signal.aborted, true);
  assert.equal(calls.find(r => r.operation === 'page.hide').signal.aborted, true);
  assert.ok(!calls.some(r => r.operation === 'page.navigate'));
  stuck.resolve({});
  await tick();
});

test('a full queue refuses overflow and can drain even when its owner ignores abort', async () => {
  const { api, scopes } = setup();
  const owner = new AbortController();
  const held = scopes.run(scope(owner.signal), () => api.withPage(() => new Promise(() => {})));
  await tick();
  const pending = Array.from({ length: 128 }, (_, i) => api.withPage(() => i));
  await assert.rejects(api.withPage(() => 0), { code: 'overloaded' });
  owner.abort();
  await assert.rejects(held, { code: 'cancelled' });
  assert.equal((await Promise.all(pending)).at(-1), 127);
});

test('close cancels active and queued work before reopen, invalidates old handle', async () => {
  const stuck = Promise.withResolvers();
  const { api, calls } = setup(r => r.operation === 'page.navigate' ? stuck.promise : { url: 'new' });
  const page = await api.open();
  const first = page.navigate('https://fixture.invalid/old');
  const second = page.getUrl();
  const results = Promise.allSettled([first, second]);
  await tick();
  const closing = page.close();
  const reopening = api.open();
  await closing;
  assert.deepEqual((await results).map(r => r.reason.code), ['cancelled', 'cancelled']);
  assert.equal(await (await reopening).getUrl(), 'new');
  await assert.rejects(page.getUrl(), { code: 'cancelled' });
  assert.equal(calls.filter(r => r.operation === 'page.getUrl').length, 1);
  stuck.resolve({});
});

test('legacy invocation never reads a document replaced by another navigation', async () => {
  const { api, scopes } = setup(r => ({ html: 'content' }));
  const opener = scope();
  const page = await scopes.run(opener, () => api.open());
  const a = scope(), b = scope();
  await scopes.run(a, () => page.navigate('https://fixture.invalid/one'));
  await scopes.run(b, () => page.navigate('https://fixture.invalid/two'));
  await assert.rejects(scopes.run(opener, () => page.getHtml()), { code: 'cancelled' });
  await assert.rejects(scopes.run(a, () => page.getHtml()), { code: 'cancelled' });
  assert.equal(await scopes.run(b, () => page.getHtml()), 'content');
});

test('priority promotion changes dispatch order without restarting a request', async () => {
  const hold = Promise.withResolvers(), events = [];
  const { api, scopes, calls } = setup();
  const first = api.withPage(() => hold.promise);
  const job = (id, value) => {
    const s = scope(), priority = { value };
    bindBrowserPriority(s.signal, priority);
    return { priority, result: scopes.run(s, () => api.withPage(() => events.push(id))) };
  };
  const d = job('download', 2), p = job('preload', 3), a = job('adjacent', 1);
  p.priority.value = 0;
  hold.resolve();
  await Promise.all([first, d.result, p.result, a.result]);
  assert.deepEqual(events, ['preload','adjacent','download']);
  assert.deepEqual(calls.filter(r => r.operation === 'page.open').map(r => !!r.background), [false,false,true,true]);
  const s = scope();
  bindBrowserPriority(s.signal, { value: 2 });
  await assert.rejects(scopes.run(s, () => api.open({ visible: true })), { code: 'interaction_required' });
});

test('selector waiting quotes input, validates results and keeps sensitive values out of logs', async () => {
  const { api, calls, logs } = setup(r => r.operation === 'page.html' ?
    { html: 'a'.repeat(10 * 1024 * 1024 + 1) } : { value: 'https://fixture.invalid/secret' });
  const page = await api.open();
  const selector = '[data-attr="secret"]';
  assert.equal((await page.waitForSelector(selector)).url, 'https://fixture.invalid/secret');
  assert.ok(calls.at(-1).code.includes(JSON.stringify(selector)));
  await page.inputText('secret');
  await assert.rejects(page.getHtml(), { code: 'overloaded' });
  assert.doesNotMatch(logs.join(' '), /secret/);
});
