/** Verify direct Fetch with real loopback HTTP, without an external proxy or site. */
import assert from 'node:assert/strict';
import {createServer} from 'node:http';
import {gzipSync,deflateSync,brotliCompressSync,zstdCompressSync,createGzip,constants} from 'node:zlib';
import test from 'node:test';
import {createSourceTestHarness} from '../index.js';

async function directFixture(t, handler) {
  const server = createServer(handler);
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  const harness = await createSourceTestHarness({plugin: {activate() {}}, pluginId: 'org.test.direct', version: '1.0.0'});
  t.after(harness.cleanup);
  const origin = 'http://127.0.0.1:' + server.address().port;
  const direct = (path = '/', init = {}) => harness.context.http.fetch(origin + path, {...init, proxyMode: 'direct'});
  return {direct, origin};
}

test('HEAD and bodyless statuses keep their metadata without opening a decoder', async t => {
  const {direct} = await directFixture(t, (req, res) => {
    res.writeHead(Number(req.url.slice(1)), {'content-encoding': 'gzip', 'x-method': req.method});
    res.end();
  });
  for (const status of [200, 204, 205, 304]) {
    const method = status === 200 ? 'HEAD' : 'GET';
    const response = await direct('/' + status, {method});
    assert.equal(response.status, status);
    assert.equal(response.headers.get('x-method'), method);
    assert.equal(response.body, null);
    assert.equal(await response.text(), '');
  }
});

test('redirects preserve HEAD and malformed response metadata rejects just the request', async t => {
  const {direct} = await directFixture(t, (req, res) => {
    if (req.url === '/invalid') res.writeHead(302, {location: 'http://['});
    else if (req.url === '/bad-status') res.writeHead(600);
    else if (req.url === '/redirect') res.writeHead(303, {location: '/target'});
    else res.writeHead(200, {'x-method': req.method});
    res.end('body');
  });
  await assert.rejects(direct('/invalid'), TypeError);
  await assert.rejects(direct('/bad-status'), RangeError);
  await assert.rejects(direct('/redirect', {redirect: 'error'}), TypeError);
  const manual = await direct('/redirect', {redirect: 'manual'});
  assert.equal(manual.status, 303);
  assert.equal(await manual.text(), 'body');
  const response = await direct('/redirect', {method: 'HEAD'});
  assert.equal(response.headers.get('x-method'), 'HEAD');
  assert.equal(response.body, null);
  const submitted = await direct('/redirect', {method: 'POST', body: 'data'});
  assert.equal(submitted.headers.get('x-method'), 'GET');
  assert.equal(await submitted.text(), 'body');
});

test('redirects retain origin-specific headers only within the original origin', async t => {
  const echo = (req, res) => res.end(JSON.stringify([req.headers.authorization, req.headers.cookie, req.headers.accept]));
  const {origin} = await directFixture(t, echo);
  const {direct} = await directFixture(t, (req, res) => {
    if (req.url === '/echo') return echo(req, res);
    const location = req.url === '/same' ? '/echo' : origin + '/echo';
    res.writeHead(302, {location});
    res.end();
  });
  const headers = {authorization: 'fixture', cookie: 'test=1', accept: 'application/json'};
  assert.deepEqual(await (await direct('/same', {headers})).json(), ['fixture', 'test=1', 'application/json']);
  assert.deepEqual(await (await direct('/different', {headers})).json(), [null, null, 'application/json']);
});

for (const [encoding,encode] of Object.entries({gzip:gzipSync,deflate:deflateSync,br:brotliCompressSync,zstd:zstdCompressSync})) {
  test(`direct HTTP decodes ${encoding} pages like the real Fetch host`,async t=>{
    const body='<h1>真实目录页</h1><a href="/next">下一页</a>';
    const {direct} = await directFixture(t, (_req, res) => {
      res.writeHead(200, {'Content-Type': 'text/html; charset=utf-8', 'Content-Encoding': encoding});
      res.end(encode(Buffer.from(body)));
    });
    const r = await direct();
    assert.equal(r.status,200);assert.equal(await r.text(),body);
  });
}

test('cancelling a decoded direct response closes its upstream HTTP connection',async t=>{
  let seenClose;const closed=new Promise(resolve=>seenClose=resolve);
  const {direct} = await directFixture(t, (req, res) => {
    req.on('close', seenClose);
    res.writeHead(200, {'Content-Encoding': 'gzip'});
    const gz = createGzip();
    gz.pipe(res);
    gz.write('a bounded prefix');
    gz.flush(constants.Z_SYNC_FLUSH);
    req.on('close', () => gz.destroy());
  });
  const response = await direct();
  const reader=response.body.getReader();assert.ok((await reader.read()).value.length>0);await reader.cancel();
  await Promise.race([closed,new Promise((_,reject)=>setTimeout(()=>reject(new Error('upstream remained open')),1000))]);
});
