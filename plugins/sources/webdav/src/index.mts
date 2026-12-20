/**
 * WebDAV 通用数据源。激活只绑定公开上下文，首次调用才读取本地连接。
 * 切换连接同时撤销本次会话的资源和文本缓存，不修改远端文件。
 */
import type { MgReadPluginContext, PluginChaptersRequest, PluginResourceProxyRequest } from '@mgread/source-api';
import { basename, Dav, DavError, digest, parent } from './dav.mjs';
import { Books, directory, find, imageType, resolveItem, token, unpack, type Item } from './library.mjs';
import { Resources } from './resources.mjs';
import { Connection } from './setup.mjs';

type DiscoverRequest = { target: string | null; cursor: string | null; collectionId: string | null; pageSize: number };
let ctx: MgReadPluginContext;
let connection: Connection;
const books = new Books();
const resources = new Resources();

function invalidate() {
  books.clear();
  resources.close();
}

export async function activate(context: MgReadPluginContext) {
  connection?.close();
  invalidate();
  ctx = context;
  connection = new Connection(ctx, invalidate);
}

async function withLibrary<T>(action: (dav: Dav) => Promise<T>) {
  try {
    const dav = await connection.get();
    if (!dav) throw new DavError('请先在 WebDAV 发现页连接书库。');
    return await action(dav);
  } catch (error) {
    if (!(error instanceof DavError)) throw error;
    return ctx.errors.raise({ code: 'source_access_blocked', message: error.message });
  }
}

function summary(dav: Dav, item: Item) {
  const folder = item.kind === 'manga' ? item.path : parent(item.path);
  return {
    id: item.id, title: item.title, contentKind: item.kind, coverOrientation: 'portrait',
    author: null, url: null, coverUrl: item.cover ? resources.image(dav, item.cover) : null,
    description: null, language: null, status: 'unknown', access: 'unknown',
    chapterCount: item.kind === 'novel' ? null : 1, wordCount: null, publishedAt: null,
    updatedAt: item.updatedAt, latestChapter: null, categories: [], tags: [],
    attributes: [{ key: 'path', label: '所在目录', value: '/' + folder }],
  };
}

function category(title: string, target: string, icon = 'category') {
  return { id: digest(target), title, target, count: null, url: null, icon };
}

function actions(...categories: ReturnType<typeof category>[]) {
  return { type: 'categoryCollection', id: 'actions', layout: 'chips', categories };
}

function document(...components: object[]) {
  return { kind: 'document', document: { components } };
}

function message(text: string) {
  return { type: 'text', id: 'message', text };
}

const connect = category('连接 WebDAV', 'configure', 'globe');
const open = category('打开书库', 'root', 'books');

function folderTarget(dav: Dav, path: string, offset = 0) {
  return token('folder', dav.scope, path, String(offset));
}

async function browse(dav: Dav, request: DiscoverRequest) {
  const { target, cursor, collectionId, pageSize } = request;
  const [path = '', position = '0'] = !target || target === 'root' ? [] : unpack(target, 'folder', dav.scope, 2);
  const offset = Number(position);
  if (!Number.isSafeInteger(offset) || offset < 0) throw new DavError('文件夹分页已失效。');
  const { folders, items } = await directory(dav, path);
  const here = folderTarget(dav, path, offset);
  const id = 'files-' + digest(here);
  const previous = cursor ? unpack(cursor, 'more', id, 1)[0] : null;
  const start = previous ? items.findIndex(item => item.id === previous) + 1 : 0;
  if ((cursor && (!start || collectionId !== id)) || (!cursor && collectionId)) throw new DavError('目录有变动，请刷新后重试。');
  const values = items.slice(start, start + pageSize).map(item => ({
    content: summary(dav, item), rank: null, recommendation: null,
    metric: item.kind === 'manga' ? { label: '图片', value: String(item.pages.length) } :
      { label: '格式', value: basename(item.path).split('.').at(-1)!.toUpperCase() },
  }));
  const continuation = start + values.length < items.length ?
    { target: here, cursor: token('more', id, values.at(-1)!.content.id) } : null;
  if (cursor) return { kind: 'append', collectionId: id, continuation, items: values };

  const components: object[] = [];
  if (path) {
    components.push(actions(category('上级目录', folderTarget(dav, parent(path))), open));
  } else {
    components.push(actions(category('连接设置', 'manage', 'system'), category('刷新目录', 'root', 'books')));
    components.push({ type: 'searchInput', id: 'search', label: '搜索书库', placeholder: '输入文件名或图册名', submitLabel: '搜索' });
  }
  if (folders.length) {
    // 宿主单组最多 32 个分类，为翻页保留两个位置。
    const links = folders.slice(offset, offset + 30).map(folder => category(folder.name, folderTarget(dav, folder.path)));
    if (offset) links.unshift(category('上一页文件夹', folderTarget(dav, path, Math.max(0, offset - 30))));
    if (offset + 30 < folders.length) links.push(category('下一页文件夹', folderTarget(dav, path, offset + 30)));
    components.push({
      type: 'section', id: 'directories', title: path ? basename(path) : '文件夹', subtitle: null,
      children: [{ type: 'categoryCollection', id: 'folders', layout: 'list', categories: links }],
    });
  }
  if (values.length) {
    components.push({ type: 'contentCollection', id, layout: 'list', continuation, items: values });
  } else if (!folders.length) {
    components.push(message('此目录没有可读文件。支持 TXT、Markdown、图片、音频和视频。'));
  }
  return document(...components);
}

export async function discover(request: DiscoverRequest) {
  if (request.target === 'configure') {
    await connection.configure();
    return document(message('请在连接窗口中测试并保存。完成后关闭窗口，点击「打开书库」。'), actions(open, connect));
  }
  const dav = await connection.get();
  if (!dav) return document(message(connection.unreadable
    ? '无法读取已保存的连接，请重新填写或清除本机连接。'
    : '连接自己的 WebDAV 目录，阅读文本和图片，播放音频和视频。'), actions(connect));
  if (request.target === 'manage') {
    return document(message('重新连接可切换目录或账号。也可在连接窗口中断开连接并清除保存的信息。'),
      actions(category('编辑或断开连接', 'configure', 'globe'), open));
  }
  try {
    return await browse(dav, request);
  } catch (error) {
    if (!(error instanceof DavError)) throw error;
    if (request.cursor) return ctx.errors.raise({ code: 'source_access_blocked', message: error.message });
    return document(message(error.message), actions(open, connect));
  }
}

export async function search({ query, cursor, pageSize }: { query: string; cursor: string | null; pageSize: number }) {
  if (!query.trim() || !(await connection.get())) return { items: [], nextCursor: null, totalCount: 0 };
  return withLibrary(async dav => {
    const result = await find(dav, query, cursor, pageSize);
    return {
      items: result.items.map(item => summary(dav, item)), nextCursor: result.nextCursor,
      totalCount: !cursor && !result.nextCursor ? result.items.length : null,
    };
  });
}

export async function searchSuggestions() {
  return { items: [], nextCursor: null };
}

export async function getDetail({ id }: { id: string }) {
  return withLibrary(async dav => ({ ...summary(dav, await resolveItem(dav, id)), aliases: [], catalogUrl: null }));
}

export async function getChapters({ id, refresh }: PluginChaptersRequest) {
  return withLibrary(async dav => {
    const item = await resolveItem(dav, id);
    const parts = await books.parts(dav, item, refresh);
    const items = parts.map((part, order) => ({
      id: part.id, title: part.title, order, url: null, volumeTitle: null,
      wordCount: null, updatedAt: item.updatedAt, isLocked: false, attributes: [],
    }));
    const groups = item.kind === 'video' || item.kind === 'audio'
      ? [{ id: digest(id + '/' + item.kind), title: item.title, order: 0, episodes: items }] : [];
    return { items, groups };
  });
}

export async function getContent({ id, chapterId }: { id: string; chapterId: string }) {
  return withLibrary(async dav => {
    const item = await resolveItem(dav, id);
    const part = (await books.parts(dav, item)).find(entry => entry.id === chapterId);
    if (!part) throw new DavError('章节已变更，请刷新目录后重试。');
    return {
      chapterId, title: part.title, contentKind: item.kind, updatedAt: item.updatedAt, text: part.text,
      pages: item.pages.map((entry, index) => ({
        id: digest(id + '/' + entry.path), index, url: resources.image(dav, entry), mimeType: imageType(entry.name),
        resourcePolicy: 'sessionOnly', expiresAt: null, width: null, height: null,
      })),
      media: item.kind === 'audio' || item.kind === 'video' ? await resources.media(dav, item) : null,
    };
  });
}

export async function getResource(request: PluginResourceProxyRequest) {
  return withLibrary(dav => resources.readImage(dav, request));
}
