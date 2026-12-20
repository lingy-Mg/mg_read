/**
 * 匿名资源由 Runtime 直连。登录后的图片读取走 getResource。
 * 代理描述可逆，不能在其中登记 Authorization。私有音视频用当前会话的单文件
 * 签名地址，Range 在两条 HTTP 流之间直通，不读取媒体块或把字节送入插件控制面。
 */
import { createHmac, randomBytes } from 'node:crypto';
import { once } from 'node:events';
import { createServer, get as httpGet, type Server } from 'node:http';
import { get as httpsGet } from 'node:https';
import { pipeline } from 'node:stream';
import type { PluginImageResourceResponse, PluginResourceProxyRequest } from '@mgread/source-api';
import { contentLimits } from './content-limits.js';
import { Dav, DavError, type Entry } from './dav.mjs';
import { imageType, mediaType, type Item } from './library.mjs';

function mime(bytes: Buffer): PluginImageResourceResponse['mimeType'] {
  if (bytes.subarray(0, 3).equals(Buffer.from([255, 216, 255]))) return 'image/jpeg';
  if (bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) return 'image/png';
  if (/^GIF8[79]a/u.test(bytes.toString('ascii', 0, 6))) return 'image/gif';
  if (bytes.toString('ascii', 0, 4) === 'RIFF' && bytes.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  throw new DavError('服务器没有返回可读取的图片。');
}

export class Resources {
  private key = randomBytes(32);
  private mediaServer: Server | undefined;
  private origin: Promise<string> | undefined;
  private idle: NodeJS.Timeout | undefined;
  private streams = 0;

  close() {
    this.key = randomBytes(32);
    clearTimeout(this.idle);
    this.mediaServer?.close();
    this.mediaServer?.closeAllConnections();
    this.mediaServer = this.origin = undefined;
    this.streams = 0;
  }

  private sign(value: string, key: Buffer = this.key) {
    return createHmac('sha256', key).update(value).digest('base64url');
  }

  image(dav: Dav, entry: Entry) {
    const url = dav.url(entry.path);
    if (!dav.settings.username) return dav.ctx.resource.proxy({
      kind: 'image', url, headers: {}, proxyMode: 'direct', resourceTransform: 'sniff-image-content-type-v1',
    });
    // 书架可能在下次启动时复用已登记的封面，签名与连接一起恢复。媒体仅在本次会话内有效。
    return dav.ctx.resource.proxy({
      kind: 'image', url, headers: {}, handler: 'dav-image', params: { proof: this.sign(url, dav.imageKey) },
    });
  }

  async readImage(dav: Dav, request: PluginResourceProxyRequest): Promise<PluginImageResourceResponse> {
    const url = request.url;
    if (request.handler !== 'dav-image' || typeof url !== 'string' ||
        !url.startsWith(dav.settings.url) || !imageType(url) || request.params?.proof !== this.sign(url, dav.imageKey)) {
      throw new DavError('图片链接已失效，请刷新目录。');
    }
    const path = url.slice(dav.settings.url.length).split('/').map(decodeURIComponent).join('/');
    if (dav.url(path) !== url) throw new DavError('图片路径无效。');
    const bytes = await dav.file(path, contentLimits.imageBytes);
    return { bytes, mimeType: mime(bytes) };
  }

  async media(dav: Dav, item: Item) {
    const kind = item.kind;
    let url = dav.url(item.path);
    if (dav.settings.username) {
      this.origin ??= this.listen(dav);
      const origin = await this.origin;
      const file = Buffer.from(item.path).toString('base64url');
      url = origin + '/' + this.sign(file) + '/' + file;
      this.touch();
    }
    return {
      url: dav.ctx.resource.proxy({ kind, url, headers: {}, proxyMode: 'direct' }),
      resourceType: kind, resourcePolicy: 'sessionOnly', mimeType: mediaType(item.path) ?? null, headers: {}, expiresAt: null,
    };
  }

  private touch() {
    clearTimeout(this.idle);
    if (this.streams) return;
    this.idle = setTimeout(() => {
      // 从最后一条播放流关闭时起计时，长视频播放期间始终允许拖动进度。
      this.mediaServer?.close();
      this.mediaServer = this.origin = undefined;
    }, 30 * 60_000).unref();
  }

  private async listen(dav: Dav) {
    let host = '';
    const server = createServer((request, response) => {
      const match = /^\/([A-Za-z0-9_-]{43})\/([A-Za-z0-9_-]+)$/u.exec(request.url ?? '');
      if (server !== this.mediaServer || request.headers.host !== host || request.method !== 'GET' || !match || match[1] !== this.sign(match[2]!)) {
        return response.writeHead(404).end();
      }
      const path = Buffer.from(match[2]!, 'base64url').toString('utf8');
      const type = mediaType(path);
      if (!type) return response.writeHead(404).end();
      const url = new URL(dav.url(path));
      const headers = dav.headers();
      for (const name of ['range', 'if-range']) {
        const value = request.headers[name];
        if (typeof value === 'string') headers.set(name, value);
      }
      const get = url.protocol === 'https:' ? httpsGet : httpGet;
      // 禁止重定向、外部指定请求头或将上游鉴权挑战传回播放器。
      const upstream = get(url, { headers: Object.fromEntries(headers) }, remote => {
        const status = remote.statusCode ?? 502;
        if ((status !== 200 && status !== 206) || /^text\/html\b/iu.test(remote.headers['content-type'] ?? '')) {
          remote.destroy();
          if (status === 416 && remote.headers['content-range']) response.setHeader('Content-Range', remote.headers['content-range']);
          return response.writeHead(status === 416 || status === 404 ? status : 502).end();
        }
        for (const name of ['accept-ranges', 'content-range', 'content-length', 'last-modified', 'etag']) {
          const value = remote.headers[name];
          if (value) response.setHeader(name, value);
        }
        response.writeHead(status, { 'Content-Type': type, 'Cache-Control': 'no-store' });
        pipeline(remote, response, () => upstream.destroy());
      });
      upstream.setTimeout(60_000, () => upstream.destroy());
      upstream.on('error', () => {
        if (!response.headersSent) response.writeHead(502).end();
        else response.destroy();
      });
      this.streams++;
      this.touch();
      response.on('close', () => {
        upstream.destroy();
        if (server !== this.mediaServer) return;
        this.streams--;
        this.touch();
      });
    });
    this.mediaServer = server;
    server.listen(0, '127.0.0.1').unref();
    try {
      await once(server, 'listening');
      const address = server.address();
      if (!address || typeof address === 'string') throw new DavError('无法打开私有媒体。');
      host = '127.0.0.1:' + address.port;
      return 'http://' + host;
    } catch (error) {
      this.close();
      throw error;
    }
  }
}
