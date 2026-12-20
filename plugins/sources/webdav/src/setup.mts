/**
 * 连接表单只由当前数据源的 WebView 打开。一次性本机地址不携带账号；
 * 密码只随表单 POST，既不通过搜索记录，也不通过 WebView 脚本返回。
 */
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { createServer, type IncomingMessage, type ServerResponse } from 'node:http';
import { join } from 'node:path';
import type { MgReadPluginContext } from '@mgread/source-api';
import { Dav, DavError, normalize, type Settings } from './dav.mjs';

function escape(value: string) {
  return value.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}

function html(response: ServerResponse, body: string) {
  response.writeHead(200, {
    'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store',
    'Referrer-Policy': 'same-origin', 'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'; style-src 'unsafe-inline'",
  });
  response.end('<!doctype html><html lang="zh-CN"><meta charset="utf-8">' +
    '<meta name="viewport" content="width=device-width, initial-scale=1"><title>WebDAV 连接</title>' +
    '<style>html{color-scheme:light dark;font:16px/1.55 system-ui;accent-color:#13776c}body{max-width:28rem;margin:5vh auto;padding:0 1.25rem}' +
    'h1{font-size:1.45rem}p{font-size:.9rem;opacity:.85}label{display:block;margin:.9rem 0}' +
    'input:not([type=checkbox]),button{box-sizing:border-box;width:100%;padding:.7rem;margin-top:.25rem;font:inherit;border-radius:.55rem;border:1px solid #8888}' +
    'button{border:0;background:#106c61;color:white;cursor:pointer}button[value=clear]{background:transparent;color:inherit;border:1px solid #8888}' +
    'strong{color:light-dark(#af3029,#ff9993)}</style><main>' + body + '</main></html>');
}

function form(settings: Settings | undefined, message = '') {
  return '<h1>连接 WebDAV</h1><p>填写要浏览的目录地址。仅列出目录和读取文件，匿名访问可留空账号和密码。</p>' +
    (message ? '<strong role="alert">' + escape(message) + '</strong>' : '') +
    '<form method="post" autocomplete="off"><label>WebDAV 目录地址<input type="url" name="url" required placeholder="https://nas.example.com/dav/书库/" value="' +
    escape(settings?.url ?? '') + '"></label><label>用户名<input name="username" autocapitalize="none" value="' +
    escape(settings?.username ?? '') + '"></label><label>密码或应用专用密码<input type="password" name="password" autocomplete="new-password"></label>' +
    '<label><input type="checkbox" name="remember"> 在此设备记住连接</label>' +
    '<p>勾选后，连接信息和密码会明文保存在本机数据源目录中。建议使用只读账号和应用专用密码。</p>' +
    '<label><input type="checkbox" name="http"> 允许在可信网络中使用 HTTP 明文传输账号和密码</label>' +
    '<button name="action" value="connect">测试并连接</button>' +
    (settings ? '<button formnovalidate name="action" value="clear">断开并清除本机连接</button>' : '') + '</form>';
}

async function readForm(request: IncomingMessage) {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of request) {
    size += chunk.length;
    if (size > 64 * 1024) throw new DavError('表单过长。');
    chunks.push(chunk);
  }
  return new URLSearchParams(Buffer.concat(chunks).toString('utf8'));
}

export class Connection {
  private readonly file: string;
  private current?: Promise<Dav | undefined>;
  private closeForm: (() => void) | undefined;

  constructor(private readonly ctx: MgReadPluginContext, private readonly onChange: () => void) {
    this.file = join(ctx.dataDir, 'webdav.json');
  }

  get() {
    return this.current ??= readFile(this.file, 'utf8')
      .then(value => new Dav(this.ctx, normalize(JSON.parse(value))))
      .catch((error: NodeJS.ErrnoException) => {
        if (error.code !== 'ENOENT') this.ctx.log.warn('webdav_settings_unreadable');
        return undefined;
      });
  }

  private async replace(dav: Dav | undefined, remember: boolean) {
    if (dav && remember) {
      await mkdir(this.ctx.dataDir, { recursive: true, mode: 0o700 });
      const temp = this.file + '.' + randomBytes(12).toString('hex');
      try {
        await writeFile(temp, JSON.stringify(dav.settings), { flag: 'wx', mode: 0o600 });
        await rename(temp, this.file);
      } finally {
        await rm(temp, { force: true });
      }
    } else {
      await rm(this.file, { force: true });
    }
    (await this.get())?.disconnect();
    this.onChange();
    this.current = Promise.resolve(dav);
  }

  close() {
    this.closeForm?.();
  }

  async configure() {
    const saved = (await this.get())?.settings;
    this.close();
    const path = '/' + randomBytes(24).toString('base64url');
    let host = '', busy = false, closed = false;
    const server = createServer({ requestTimeout: 15000 }, async (request, response) => {
      if (closed || request.headers.host !== host || request.url !== path) return response.writeHead(404).end();
      if (request.method === 'GET') return html(response, form(saved));
      if (request.method !== 'POST' || request.headers.origin !== 'http://' + host ||
          !/^application\/x-www-form-urlencoded\b/iu.test(request.headers['content-type'] ?? '')) return response.writeHead(403).end();
      if (busy) return response.writeHead(409).end();
      busy = true;
      let candidate = saved;
      try {
        const fields = await readForm(request);
        const clear = fields.get('action') === 'clear';
        let next: Dav | undefined;
        if (!clear) {
          candidate = normalize({
            url: fields.get('url')?.trim() ?? '', username: fields.get('username') ?? '', password: fields.get('password') ?? '',
          });
          if (candidate.username && candidate.url.startsWith('http:') && !fields.has('http')) {
            throw new DavError('请改用 HTTPS，或确认允许在可信网络中使用 HTTP。');
          }
          next = new Dav(this.ctx, candidate);
          await next.list('');
        }
        if (closed) return response.writeHead(410).end();
        await this.replace(next, fields.has('remember'));
        html(response, '<h1>' + (clear ? '已清除本机连接' : '连接成功') + '</h1><p>请关闭此窗口，返回发现页后点击「打开书库」。</p>');
        close();
      } catch (error) {
        html(response, form(candidate, error instanceof DavError ? error.message : '未能保存连接，请重试。'));
      } finally {
        busy = false;
      }
    });
    const close = () => {
      if (closed) return;
      closed = true;
      if (this.closeForm === close) this.closeForm = undefined;
      clearTimeout(timer);
      server.close();
    };
    // 用户关闭窗口时无宿主回调，失效后不继续接收请求。
    const timer = setTimeout(close, 5 * 60_000).unref();
    this.closeForm = close;
    try {
      server.listen(0, '127.0.0.1').unref();
      await once(server, 'listening');
      const address = server.address();
      if (!address || typeof address === 'string') throw new DavError('无法打开本机连接窗口。');
      host = '127.0.0.1:' + address.port;
      const page = await this.ctx.webview.open({ visible: true });
      await page.navigate('http://' + host + path);
      await page.show();
    } catch (error) {
      close();
      throw error;
    }
  }
}
