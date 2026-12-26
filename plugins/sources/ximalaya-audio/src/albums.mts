/** 网站搜索、分类、排行榜和移动端详情使用同一专辑、单集身份。 */
import { blocked, count, cover, date, mobile, nativeId, request, row, rows, text, web, type Row } from './api.mjs';

export function albumId(id: string) {
  const value = /^album:([1-9]\d{0,18})$/u.exec(id)?.[1];
  if (!value) throw new Error('专辑 ID 无效');
  return value;
}

export function trackId(album: string, track: string) {
  return 'album:' + album + ':track:' + track;
}

export function trackPage(id: string) {
  return web + 'sound/' + id;
}

function summary(item: Row, id: string) {
  const title = text(item.albumTitle) ?? text(item.title);
  if (!title) throw new Error('专辑缺少标题');
  const paid = item.isPaid ?? item.is_paid;
  const state = item.serialState ?? item.is_finished ?? item.isFinished;
  const category = text(item.category_title ?? item.categoryTitle);
  const tags = text(item.tags ?? item.tagStr)?.split(/[,，]/u).map(t => t.trim()).filter(Boolean) ?? [];
  const latest = text(item.lastUptrackTitle ?? item.lastUpdateTrack);
  const lastId = nativeId(item.lastUptrackId);
  const url = web + 'album/' + id;
  return {
    id: 'album:' + id, title, url, contentKind: 'audio', coverOrientation: 'square',
    author: text(item.nickname ?? item.anchorName ?? item.albumUserNickName),
    coverUrl: cover(item.coverLarge ?? item.coverMiddle ?? item.cover_path ?? item.albumCoverPath ?? item.cover),
    description: text(item.intro) ?? text(item.shortIntro) ?? text(item.description),
    language: null, status: state === 2 ? 'completed' : state === 1 ? 'ongoing' : 'unknown',
    access: paid === false ? 'free' : paid === true ? 'paid' : 'unknown',
    chapterCount: count(item.tracks ?? item.albumTrackCount ?? item.trackCount), wordCount: null,
    publishedAt: date(item.createdAt ?? item.created_at),
    updatedAt: date(item.lastUptrackAt ?? item.updatedAt ?? item.updated_at),
    latestChapter: latest ? {
      id: lastId ? trackId(id, lastId) : null, title: latest,
      url: lastId ? trackPage(lastId) : null, updatedAt: date(item.lastUptrackAt),
    } : null,
    categories: category ? [category] : [], tags: [...new Set(tags)].slice(0, 64), attributes: [],
  };
}

export function albums(items: Row[]) {
  const seen = new Set<string>();
  return items.flatMap((item, index) => {
    const id = nativeId(item.albumId ?? item.id);
    if (!id || seen.has(id) || item.isDeleted || item.isNoCopyright || !(text(item.title) ?? text(item.albumTitle))) return [];
    seen.add(id);
    return [{ content: summary(item, id), index }];
  });
}

export async function albumInfo(id: string) {
  const item = await request(mobile + 'v1/album/info', { albumId: id, device: 'android' });
  if (nativeId(item.albumId) !== id) throw new Error('专辑信息不匹配');
  if (item.isNoCopyright === true || item.isDeleted === true) blocked('该专辑已下架或暂无版权。');
  return item;
}

export async function getDetail({ id }: { id: string }) {
  const key = albumId(id);
  const album = summary(await albumInfo(key), key);
  return { ...album, aliases: [], catalogUrl: album.url };
}

// 游标保留上游原始偏移，宿主改变 pageSize 或过滤下架专辑时仍从正确位置继续。
export function offset(cursor: string | null, target: string) {
  if (cursor === null) return 0;
  const value = cursor.startsWith(target + ':') ? nativeId(cursor.slice(target.length + 1)) : null;
  if (value === null || !Number.isSafeInteger(Number(value))) throw new Error('分页游标无效');
  return Number(value);
}

export type Page = { cursor: string | null; pageSize: number };
export const pageLength = 20;

export async function search({ query, cursor, pageSize }: Page & { query: string }) {
  const kw = query.trim();
  const empty = { items: [], nextCursor: null, totalCount: 0 };
  if (!kw) return empty;
  const link = /^https?:\/\/(?:www\.|m\.)?ximalaya\.com\/album\/([1-9]\d{0,18})\/?(?:[?#].*)?$/iu.exec(kw);
  if (link?.[1]) {
    if (cursor !== null) return empty;
    const id = link[1];
    return { items: [summary(await albumInfo(id), id)], nextCursor: null, totalCount: 1 };
  }

  const start = offset(cursor, 'search');
  const page = Math.floor(start / pageLength) + 1;
  const data = await request(web + 'revision/search', {
    kw, core: 'album', page, rows: pageLength, device: 'iPhone', condition: 'relation', spellchecker: true,
  });
  const result = row(row(data.result).response);
  if (result.start !== (page - 1) * pageLength || (result.pageSize !== undefined && result.pageSize !== pageLength)) {
    throw new Error('搜索页码不匹配');
  }
  const totalCount = count(result.numFound);
  const docs = rows(result.docs);
  const from = start % pageLength;
  const batch = docs.slice(from, from + pageSize);
  const more = docs.length > 0 && totalCount !== null && page * pageLength < totalCount;
  const next = from + batch.length < docs.length ? start + batch.length : more ? page * pageLength : null;
  return { items: albums(batch).map(item => item.content), nextCursor: next === null ? null : 'search:' + next, totalCount };
}

export async function searchSuggestions({ cursor, pageSize }: Page) {
  if (cursor !== null) return { items: [], nextCursor: null };
  const { hots } = await request(web + 'revision/search/hotWord', {});
  const terms = Array.isArray(hots) ? hots.map(text).filter(t => t !== null) : [];
  return { items: [...new Set(terms)].slice(0, pageSize).map(query => ({ query, metric: null })), nextCursor: null };
}
