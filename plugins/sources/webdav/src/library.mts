/** 文件库投影。图片按所在目录合并，其他文件分别保留独立的书架身份。 */
import { basename, checkPath, Dav, DavError, digest, DirectoryUnavailable, parent, type Entry } from './dav.mjs';
import { contentLimits } from './content-limits.js';

const images = new Map([['jpg', 'image/jpeg'], ['jpeg', 'image/jpeg'], ['png', 'image/png'], ['webp', 'image/webp'], ['gif', 'image/gif']]);
const audio = new Map([['mp3', 'audio/mpeg'], ['m4a', 'audio/mp4'], ['m4b', 'audio/mp4'], ['flac', 'audio/flac'],
  ['aac', 'audio/aac'], ['wav', 'audio/wav'], ['ogg', 'audio/ogg'], ['opus', 'audio/ogg'], ['wma', 'audio/x-ms-wma']]);
const video = new Map([['mp4', 'video/mp4'], ['m4v', 'video/mp4'], ['mov', 'video/quicktime'], ['mkv', 'video/x-matroska'],
  ['webm', 'video/webm'], ['avi', 'video/x-msvideo'], ['ts', 'video/mp2t'], ['flv', 'video/x-flv'], ['wmv', 'video/x-ms-wmv']]);
const texts = new Set(['txt', 'text', 'md', 'markdown']);
const extension = (name: string) => /\.([a-z0-9]+)$/iu.exec(name)?.[1]?.toLowerCase() ?? '';
const stem = (name: string) => name.replace(/\.[^.]+$/u, '').trim() || name;
export const imageType = (name: string) => images.get(extension(name));
export const mediaType = (name: string) => audio.get(extension(name)) ?? video.get(extension(name));
export type Kind = 'novel' | 'manga' | 'audio' | 'video';
export type Item = {
  id: string; kind: Kind; path: string; title: string; updatedAt: string | null;
  cover: Entry | null; pages: Entry[];
};

export function token(...values: string[]) {
  return Buffer.from(JSON.stringify(values)).toString('base64url');
}

export function unpack(value: string, type: string, scope: string, count: number): string[] {
  try {
    const data: unknown = JSON.parse(Buffer.from(value, 'base64url').toString('utf8'));
    if (Array.isArray(data) && data.length === count + 2 && data[0] === type && data[1] === scope &&
        data.every(part => typeof part === 'string') && token(...data) === value) return data.slice(2);
  } catch { /* 旧连接和损坏的标识均不可在当前连接上使用。 */ }
  throw new DavError('此条目不属于当前连接，请重新打开 WebDAV 目录。');
}

export async function directory(dav: Dav, path: string) {
  const entries = await dav.list(path);
  const folders = entries.filter(entry => entry.directory);
  const files = entries.filter(entry => !entry.directory);
  const pictures = files.filter(entry => imageType(entry.name));
  const byName = new Map(pictures.map(entry => [stem(entry.name).toLowerCase(), entry]));
  const folderCover = byName.get('cover') ?? byName.get('folder');
  const items: Item[] = [];
  const used = new Set<Entry>();
  for (const file of files) {
    const ext = extension(file.name);
    const kind = texts.has(ext) ? 'novel' : audio.has(ext) ? 'audio' : video.has(ext) ? 'video' : null;
    if (!kind) continue;
    const title = stem(file.name);
    const cover = byName.get(title.toLowerCase()) ?? folderCover ?? null;
    if (cover) used.add(cover);
    items.push({ id: token('item', dav.scope, kind, file.path), kind, path: file.path, title, cover, pages: [], updatedAt: file.updatedAt });
  }
  const pages = pictures.filter(entry => !used.has(entry));
  if (pages.length) {
    const title = basename(path) || decodeURIComponent(new URL(dav.settings.url).pathname.split('/').at(-2) || '') || '根目录图片';
    items.unshift({
      id: token('item', dav.scope, 'manga', path), kind: 'manga', path, title,
      updatedAt: pages.reduce<string | null>((latest, entry) => entry.updatedAt && (!latest || entry.updatedAt > latest) ? entry.updatedAt : latest, null),
      cover: folderCover ?? pages[0]!, pages,
    });
  }
  return { folders, items };
}

export async function resolveItem(dav: Dav, id: string) {
  const [kind, path] = unpack(id, 'item', dav.scope, 2);
  checkPath(path);
  const { items } = await directory(dav, kind === 'manga' ? path : parent(path));
  const item = items.find(item => item.id === id);
  if (!item) throw new DavError('文件已移动或删除，请刷新目录。');
  return item;
}

// 使用目录路径和最后访问的子项定位。单次只遍历有限目录，后续游标可继续向下或返回上层，
// 无需 Depth: infinity，也不把整棵远端文件树存入游标或本机索引。
export async function find(dav: Dav, query: string, cursor: string | null, pageSize: number) {
  const needle = query.trim().normalize('NFKC').toLowerCase();
  const scope = digest(dav.scope + '\0' + needle);
  const items: Item[] = [];
  let [path = '', after = ''] = cursor === null ? [] : unpack(cursor, 'search', scope, 2);
  checkPath(path);
  // 只在单次搜索内保留未访问的兄弟目录，避免每访问一个子目录就重新请求父目录。
  const pending = new Map<string, string[]>();
  // 发现页只展示首次搜索响应。没有匹配时继续找下一批，避免固定目录数截断成空页。
  // 对很慢或循环的目录仍限制单次遍历时间，全局搜索可用返回的游标继续。
  const stopAt = Date.now() + 8_000;
  let scanned = 0;
  while (true) {
    let folders = pending.get(path);
    if (!folders) {
      if (Date.now() >= stopAt || (scanned >= 24 && items.length > 0)) {
        return { items, nextCursor: token('search', scope, path, after) };
      }
      scanned++;
      const listing = await directory(dav, path).catch(error => {
        if (!path || !(error instanceof DirectoryUnavailable)) throw error;
        return { items: [], folders: [] };
      });
      const returning = after.startsWith('dir:');
      const start = !after ? 0 : returning
        ? listing.folders.findIndex(entry => entry.name === after.slice(4)) + 1
        : listing.items.findIndex(item => item.id === after) + 1;
      if (after && !start) throw new DavError('搜索期间目录发生变化，请重新搜索。');
      if (!returning) {
        for (const item of listing.items.slice(start)) {
          if (!(item.title + '\n' + basename(item.path)).normalize('NFKC').toLowerCase().includes(needle)) continue;
          items.push(item);
          if (items.length === pageSize) {
            const done = !path && item === listing.items.at(-1) && !listing.folders.length;
            return { items, nextCursor: done ? null : token('search', scope, path, item.id) };
          }
        }
      }
      folders = listing.folders.slice(returning ? start : 0).map(entry => entry.path).reverse();
      pending.set(path, folders);
    }
    const child = folders.pop();
    if (child) {
      path = child;
      after = '';
      continue;
    }
    pending.delete(path);
    if (!path) return { items, nextCursor: null };
    after = 'dir:' + basename(path);
    path = parent(path);
  }
}

type Part = { id: string; title: string; text: string | null };
function single(item: Item): Part {
  return { id: digest(item.id + '/file'), title: item.title, text: null };
}

function decodeText(bytes: Buffer) {
  if (bytes[0] === 0xff && bytes[1] === 0xfe) return new TextDecoder('utf-16le').decode(bytes);
  if (bytes[0] === 0xfe && bytes[1] === 0xff) return new TextDecoder('utf-16be').decode(bytes);
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  } catch {
    return new TextDecoder('gb18030').decode(bytes);
  }
}

async function book(dav: Dav, item: Item) {
  const bytes = await dav.file(item.path, contentLimits.cacheEntryBytes);
  const source = decodeText(bytes).replace(/\r\n?/gu, '\n');
  if (!source.trim() || source.includes('\0') || /^\s*<(?:!doctype html|html)\b/iu.test(source)) {
    throw new DavError('文件为空或不是可阅读的文本。');
  }
  const parts: Part[] = [];
  const headings = /^[ \t　]*(?:第[零〇一二两三四五六七八九十百千万\d]+[章回节卷篇部集]|chapter[ \t]+\d+\b|#{1,6}[ \t]+)[^\n]{0,160}$/gimu;
  let start = 0, title = item.title;
  function append(end: number) {
    let offset = start;
    // 超大单章按 UTF-8 预算分段，尽量保留完整段落和 Unicode 字符。
    while (end > offset) {
      let stop = end;
      if (end - offset > contentLimits.novelBytes / 3 && Buffer.byteLength(source.slice(offset, end)) > contentLimits.novelBytes) {
        stop = offset + Math.floor(contentLimits.novelBytes / 3);
        const newline = source.lastIndexOf('\n', stop);
        if (newline > offset + (stop - offset) / 2) stop = newline + 1;
        if (/[\ud800-\udbff]/u.test(source[stop - 1]!)) stop--;
      }
      const text = source.slice(offset, stop).trim();
      if (text) parts.push({ id: digest(item.id + '/text/' + offset), title: offset === start ? title : title + '（续）', text });
      offset = stop;
    }
  }
  for (const match of source.matchAll(headings)) {
    append(match.index);
    start = match.index;
    title = match[0].trim().replace(/^#+\s+/u, '') || item.title;
  }
  append(source.length);
  return parts;
}

// 目录和连续阅读只保留最近一次打开的文本。切换连接、显式刷新、修改时间变化或失败时丢弃。
export class Books {
  private last: { key: string; until: number; value: Promise<Part[]> } | undefined;
  clear() { this.last = undefined; }

  async parts(dav: Dav, item: Item, refresh = false): Promise<Part[]> {
    if (item.kind !== 'novel') return [single(item)];
    const key = item.id + '/' + item.updatedAt;
    if (!refresh && this.last?.key === key && this.last.until > Date.now()) return this.last.value;
    const value = book(dav, item);
    this.last = { key, until: Date.now() + 120_000, value };
    try {
      return await value;
    } catch (error) {
      if (this.last?.value === value) this.clear();
      throw error;
    }
  }
}
