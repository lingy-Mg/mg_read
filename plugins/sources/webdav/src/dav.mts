/**
 * 只读 WebDAV。内部路径逐段解码，发出请求时从配置的根地址重建，
 * 绝不直接请求 multistatus 中的 href 或使用其中的凭据。
 */
import { createHash, randomBytes } from 'node:crypto';
import type { MgReadPluginContext } from '@mgread/source-api';
import { SaxesParser } from 'saxes';
import { contentLimits } from './content-limits.js';

export type Settings = { url: string; username: string; password: string };
export type Entry = { path: string; name: string; directory: boolean; updatedAt: string | null };

export class DavError extends Error {}
export class DirectoryUnavailable extends DavError {}
export const digest = (value: string) => createHash('sha256').update(value).digest('base64url');
export const parent = (path: string) => path.slice(0, Math.max(0, path.lastIndexOf('/')));
export const basename = (path: string) => path.slice(path.lastIndexOf('/') + 1);
const collator = new Intl.Collator('zh-CN', { numeric: true, sensitivity: 'base' });
const properties = '<?xml version="1.0" encoding="utf-8"?><propfind xmlns="DAV:"><prop><resourcetype/><getlastmodified/></prop></propfind>';

// 宿主调试日志会序列化请求参数。Bun 默认会把 Headers 的值一起输出，
// 只允许非敏感字段进入 JSON，HTTP 传输仍使用原始 Headers。
class DavHeaders extends Headers {
  toJSON() {
    return { depth: this.get('depth'), 'content-type': this.get('content-type') };
  }
}

function validSegment(value: string) {
  return value !== '' && value !== '.' && value !== '..' && !/[/\\\x00-\x1f\x7f]/u.test(value);
}

export function checkPath(path: unknown): asserts path is string {
  if (typeof path !== 'string' || (path !== '' && !path.split('/').every(validSegment))) {
    throw new DavError('文件路径无效，请重新打开目录。');
  }
}

function segments(url: URL) {
  const parts = url.pathname.split('/').slice(1).map(decodeURIComponent);
  if (parts.at(-1) === '') parts.pop();
  if (!parts.every(validSegment)) throw new DavError('WebDAV 路径无效。');
  return parts;
}

export function normalize(input: Settings): Settings {
  const { url, username, password } = input;
  if (typeof url !== 'string' || typeof username !== 'string' || typeof password !== 'string' ||
      !/^https?:\/\//iu.test(url) || /[?#\\\x00-\x1f]/u.test(url) || !URL.canParse(url)) {
    throw new DavError('请填写完整的 HTTP 或 HTTPS 目录地址，不含查询或片段。');
  }
  const root = new URL(url);
  if (root.username || root.password || /[:\r\n]/u.test(username) || (!username && password)) {
    throw new DavError('请将账号和密码填在各自的输入框内，用户名不能含冒号。');
  }
  try {
    root.pathname = '/' + segments(root).map(part => encodeURIComponent(part) + '/').join('');
  } catch {
    throw new DavError('请检查目录地址中的特殊字符和百分号编码。');
  }
  return { url: root.href, username, password };
}

function childName(base: URL, root: string[], href: string) {
  if (!href || /[?#\\\x00-\x1f]/u.test(href) || /(^|\/)(?:\.|%2e){2}(?:\/|$)/iu.test(href)) return;
  try {
    const url = new URL(href, base);
    if (url.origin !== base.origin || url.username || url.password) return;
    const path = segments(url);
    if (root.some((part, i) => part !== path[i])) return;
    if (path.length === root.length) return '';
    if (path.length === root.length + 1) return path.at(-1);
  } catch {
    return;
  }
}

function statusOk(status: string) {
  return /^HTTP\/[\d.]+\s+2\d\d(?:\s|$)/iu.test(status);
}

// 只读取 DAV: 下成功的 propstat。一个 response 可同时带有 200 和 404 属性组。
function parseDirectory(xml: string, base: URL, path: string): Entry[] {
  const parser = new SaxesParser({ xmlns: true });
  const root = segments(base);
  const entries = new Map<string, Entry>();
  const tags: string[] = [];
  let href = '', status = '', text = '', propStatus = '', modified = '', date = '';
  let folder = false, collection = false, success = false, hasProps = false, hasType = false, typed = false;
  parser.on('doctype', () => { throw new DavError('不支持含 DTD 的 WebDAV 目录。'); });
  parser.on('opentag', tag => {
    const key = tag.uri === 'DAV:' || tag.uri === '' ? tag.local : '-';
    tags.push(key);
    text = '';
    if (tags.length === 1 && key !== 'multistatus') throw new DavError('返回内容不是 WebDAV 目录。');
    if (tags.length === 2 && key === 'response') {
      href = status = date = '';
      folder = success = hasProps = typed = false;
    } else if (tags.length === 3 && key === 'propstat') {
      propStatus = modified = '';
      collection = hasType = false;
      hasProps = true;
    } else if (tags.length === 5 && tags.slice(2).join('/') === 'propstat/prop/resourcetype') {
      hasType = true;
    } else if (tags.length === 6 && tags.slice(2).join('/') === 'propstat/prop/resourcetype/collection') {
      collection = true;
    }
  });
  parser.on('text', value => { text += value; });
  parser.on('cdata', value => { text += value; });
  parser.on('closetag', () => {
    const key = tags.pop();
    if (tags[1] === 'response') {
      if (tags.length === 2 && key === 'href') href = text.trim();
      if (tags.length === 2 && key === 'status') status = text.trim();
      if (tags.length === 3 && tags[2] === 'propstat' && key === 'status') propStatus = text.trim();
      if (tags.length === 4 && tags[3] === 'prop' && key === 'getlastmodified') modified = text.trim();
      if (tags.length === 2 && key === 'propstat' && statusOk(propStatus)) {
        success = true;
        folder ||= collection;
        typed ||= hasType;
        if (modified) date = modified;
      }
    }
    if (tags.length !== 1 || key !== 'response') return;
    const name = childName(base, root, href);
    const readable = (!status || statusOk(status)) && (hasProps ? success : !!status);
    if (name === '') {
      if (!readable) throw new DirectoryUnavailable('无法读取此目录，请检查访问权限。');
      if (typed && !folder) throw new DirectoryUnavailable('请使用 WebDAV 目录地址，不能选择单个文件。');
      return;
    }
    if (!readable || !name?.trim()) return;
    const time = Date.parse(date);
    entries.set(name, {
      name, path: path ? path + '/' + name : name, directory: folder || href.endsWith('/'),
      updatedAt: Number.isFinite(time) ? new Date(time).toISOString() : null,
    });
  });
  try {
    parser.write(xml.trim()).close();
  } catch (error) {
    if (error instanceof DavError) throw error;
    throw new DavError('服务器返回的 WebDAV 目录格式有误。');
  }
  return [...entries.values()].sort((a, b) => collator.compare(a.name, b.name) || (a.name < b.name ? -1 : 1));
}

async function readBytes(response: Response, limit: number) {
  if (!response.body) throw new DavError('服务器返回了空文件。');
  const reader = response.body.getReader();
  const parts: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) return Buffer.concat(parts, size);
      size += value.length;
      if (size > limit) throw new DavError('文件或目录超过读取上限，请拆分后重试。');
      parts.push(value);
    }
  } finally {
    await reader.cancel().catch(() => {});
  }
}

export class Dav {
  readonly scope: string;
  private readonly lifetime = new AbortController();
  constructor(readonly ctx: MgReadPluginContext, readonly settings: Settings, readonly imageKey: Buffer = randomBytes(32)) {
    // 同路径不同账号/服务互不复用书架身份，更新授权码不改变身份。
    this.scope = digest(JSON.stringify([settings.url, settings.username]));
  }

  disconnect() {
    this.lifetime.abort();
  }

  url(path: string, directory = false) {
    if (this.lifetime.signal.aborted) throw new DavError('WebDAV 连接已切换，请刷新目录。');
    checkPath(path);
    return this.settings.url + path.split('/').map(encodeURIComponent).join('/') + (directory && path ? '/' : '');
  }

  headers() {
    const { username, password } = this.settings;
    const headers = new DavHeaders();
    if (username) headers.set('Authorization', 'Basic ' + Buffer.from(username + ':' + password).toString('base64'));
    return headers;
  }

  async list(path: string) {
    const url = new URL(this.url(path, true));
    const bytes = await this.read(url, 'PROPFIND', contentLimits.sourceHtmlBytes);
    return parseDirectory(bytes.toString('utf8'), url, path);
  }

  file(path: string, limit: number) {
    return this.read(new URL(this.url(path)), 'GET', limit);
  }

  private async read(url: URL, method: 'PROPFIND' | 'GET', limit: number) {
    const headers = this.headers();
    if (method === 'PROPFIND') {
      headers.set('Depth', '1');
      headers.set('Content-Type', 'application/xml; charset=utf-8');
    }
    try {
      const result = await this.ctx.http.fetch(url, {
        method, headers, redirect: 'manual', proxyMode: 'direct',
        signal: AbortSignal.any([this.lifetime.signal, AbortSignal.timeout(contentLimits.novelAttemptSeconds * 1000)]),
        ...(method === 'PROPFIND' ? { body: properties } : {}),
      });
      if (result.status !== (method === 'PROPFIND' ? 207 : 200) ||
          (method === 'GET' && /^text\/html\b/iu.test(result.headers.get('content-type') ?? ''))) {
        await result.body?.cancel();
        if (result.status === 401) throw new DavError('访问被拒绝，请检查账号和应用密码。');
        if (result.status === 403) throw new DirectoryUnavailable('访问被拒绝，请检查目录读取权限。');
        if (result.status === 404) throw new DirectoryUnavailable('找不到目录或文件，请检查地址或刷新目录。');
        if (result.status >= 300 && result.status < 400) throw new DavError('地址发生跳转，请直接填写最终的 WebDAV 地址。');
        throw new DavError('请确认地址指向 WebDAV 服务，且文件可读（HTTP ' + result.status + '）。');
      }
      return await readBytes(result, limit);
    } catch (error) {
      if (error instanceof DavError) throw error;
      throw new DavError('无法连接 WebDAV，请检查服务地址、网络和证书。');
    }
  }
}
