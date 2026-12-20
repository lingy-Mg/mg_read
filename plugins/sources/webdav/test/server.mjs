/** 本机 DAV fixture 保留命名空间、混合 propstat、相对路径、鉴权和分段请求。 */
import { once } from 'node:events';
import { createServer } from 'node:http';

const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=', 'base64');
const audio = Buffer.from('RIFF....WAVEfmt ');
const video = Buffer.from('0000ftypisom0000');
const updated = 'Mon, 02 Jan 2023 03:04:05 GMT';
const defaultFiles = {
  '书 & 画 #1.txt': '第一章 出发\r\n春眠不觉晓。\r\n第二章 旅途\r\n处处闻啼鸟。\r\n第三章 归来\r\n夜来风雨声。',
  '书 & 画 #1.png': png,
  '图册 甲/10.png': png,
  '图册 甲/2.png': png,
  '图册 甲/1.png': png,
  '更深/一级/随笔 100%.md': '# 题记\n开篇\n## 正文\n章节内容',
  '测试音乐.wav': audio,
  '测试录像.mp4': video,
  '忽略.zip': '',
};

function response(href, folder, status = 200) {
  return '<D:response><D:href>' + href.replaceAll('&', '&amp;') + '</D:href><D:propstat><D:prop>' +
    '<D:resourcetype>' + (folder ? '<D:collection/>' : '') + '</D:resourcetype>' +
    '<D:getlastmodified>' + updated + '</D:getlastmodified></D:prop>' +
    '<D:status>HTTP/1.1 ' + status + ' test</D:status></D:propstat>' +
    '<D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop><D:status>HTTP/1.1 404 Unknown</D:status></D:propstat></D:response>';
}

function list(base, prefix, files) {
  const result = [response(base, true)];
  const listed = new Set();
  for (const path of Object.keys(files)) {
    if (!path.startsWith(prefix)) continue;
    const [name, part] = path.slice(prefix.length).split('/');
    if (listed.has(name)) continue;
    listed.add(name);
    const href = encodeURIComponent(name).replaceAll('%26', '&') + (part === undefined ? '' : '/');
    result.push(response(listed.size % 2 ? new URL(href, base).href : './' + href, part !== undefined));
  }
  if (!prefix) {
    for (const bad of ['../越界.txt', '/dav/other/out.txt', '%2e%2e/越界.txt', 'x%2Fy.txt', 'a%5Cb.txt', 'x%00.txt',
      'https://elsewhere.invalid/inject.txt', 'file.txt?auth=bad', '跳过/后代.txt', 'bad%.txt']) result.push(response(bad, false));
    result.push(response('拒绝.txt', false, 403));
    result.push(response('测试音乐.wav', false));
  }
  return '<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">' + result.join('') + '</D:multistatus>';
}

export async function fixture(t, { anonymous = false, files = defaultFiles, denied = '' } = {}) {
  const requests = [];
  const username = anonymous ? '' : 'reader';
  const password = anonymous ? '' : 'special-密码:&+';
  const basic = value => 'Basic ' + Buffer.from(username + ':' + value).toString('base64');
  let auth = basic(password);
  const server = createServer(async (request, res) => {
    const url = new URL(request.url, 'http://' + request.headers.host);
    const path = decodeURIComponent(url.pathname);
    const relative = path.slice('/dav/目录/'.length);
    let body = '';
    for await (const part of request) body += part;
    requests.push({ path, body, headers: request.headers, method: request.method });
    if (!anonymous && request.headers.authorization !== auth) return res.writeHead(401).end();
    if (path === '/redirect/') return res.writeHead(302, { Location: '/sensitive/' }).end();
    if (path === '/html/') return res.writeHead(207).end('<html>not DAV</html>');
    if (path === '/dtd/') return res.writeHead(207).end('<!DOCTYPE x><multistatus xmlns="DAV:"/>');
    if (path === '/blocked/' || path === '/file/') {
      return res.writeHead(207).end('<D:multistatus xmlns:D="DAV:">' +
        response(path, false, path === '/blocked/' ? 403 : 200) + '</D:multistatus>');
    }
    if (!path.startsWith('/dav/目录/')) return res.writeHead(404).end();
    if (denied && relative.startsWith(denied)) return res.writeHead(403).end();
    if (request.method === 'PROPFIND') return res.writeHead(207, { 'Content-Type': 'application/xml' }).end(list(url.href, relative, files));
    if (request.method !== 'GET' || !Object.hasOwn(files, relative)) return res.writeHead(404).end();
    const data = Buffer.from(files[relative]);
    res.setHeader('Content-Type', relative.endsWith('.png') ? 'image/png' : 'application/octet-stream');
    const range = /^bytes=(\d+)-(\d+)$/u.exec(request.headers.range ?? '');
    if (range) {
      const start = Number(range[1]), end = Number(range[2]);
      if (end >= data.length) return res.writeHead(416, { 'Content-Range': 'bytes */' + data.length }).end();
      res.writeHead(206, { 'Content-Range': 'bytes ' + start + '-' + end + '/' + data.length, 'Accept-Ranges': 'bytes' });
      return res.end(data.subarray(start, end + 1));
    }
    res.end(data);
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => { server.close(); server.closeAllConnections(); });
  const origin = 'http://127.0.0.1:' + server.address().port;
  return {
    origin, requests, auth, settings: { url: origin + '/dav/目录', username, password },
    changePassword(value) { auth = basic(value); },
  };
}
