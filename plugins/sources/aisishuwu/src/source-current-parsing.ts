/** 新版官网 API 投影。公开书号用于作品身份，内部 book_id 仅用于官网请求。 */
import { load } from 'cheerio/slim';
import type { ChapterSummary, ContentSummary } from './mgread-api.js';
import { parseSourceDate } from './source-parsing.js';

export type ApiRecord = Readonly<Record<string, unknown>>;

export interface SiteCategory {
  readonly id: string;
  readonly title: string;
  readonly siteId: number;
}

export function apiRecord(value: unknown): ApiRecord | undefined {
  return value !== null && typeof value === 'object' && !Array.isArray(value) ? value as ApiRecord : undefined;
}

export function requiredRecord(value: unknown, field: string): ApiRecord {
  const result = apiRecord(value);
  if (result === undefined) throw new Error(`爱丽丝返回的${field}格式无效。`);
  return result;
}

export function requiredRows(value: unknown, field: string): readonly ApiRecord[] {
  if (!Array.isArray(value)) throw new Error(`爱丽丝返回的${field}格式无效。`);
  return value.map((row) => requiredRecord(row, field));
}

export function count(value: unknown): number | null {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : null;
}

export function positiveId(value: unknown): number | null {
  const result = count(value);
  return result === 0 ? null : result;
}

export function text(value: unknown): string | null {
  return typeof value === 'string' ? value.trim() || null : null;
}

export function categories(value: unknown): readonly SiteCategory[] {
  return requiredRows(value, '分类').flatMap((row) => {
    const siteId = positiveId(row.id);
    const title = text(row.name);
    if (siteId === null || title === null || row.is_active === false) return [];
    const previousId = /^legacy-(\d+)$/u.exec(text(row.slug) ?? '')?.[1];
    return [{ id: previousId ?? `v2-${siteId}`, title, siteId }];
  });
}

export function bookSummary(row: ApiRecord, origin: URL, siteCategories: readonly SiteCategory[]): ContentSummary {
  const bookNo = positiveId(row.book_no);
  const title = text(row.title);
  if (bookNo === null || title === null) throw new Error('爱丽丝未返回有效的公开书号或书名。');
  const category = text(apiRecord(row.category)?.name) ?? siteCategories.find((entry) => entry.siteId === row.category_id)?.title;
  const tags = Array.isArray(row.tags) ? row.tags.flatMap((tag) => text(apiRecord(tag)?.name ?? tag) ?? []) : [];
  const chapterCount = count(row.chapter_count);
  const freeChapterCount = count(row.free_chapter_count);
  const viewCount = count(row.view_count);
  const favoriteCount = count(row.favorite_count);
  return {
    id: `novel:book:${bookNo}`,
    title,
    contentKind: 'novel',
    coverOrientation: 'portrait',
    author: text(row.original_author) ?? text(row.author_name) ?? text(apiRecord(row.author)?.pen_name),
    url: new URL(`/books/${bookNo}`, origin).href,
    coverUrl: coverUrl(row.cover_url, origin),
    description: text(row.synopsis) ?? text(apiRecord(row.content)?.synopsis),
    language: null,
    status: row.is_finished === true ? 'completed' : row.is_finished === false ? 'ongoing' : 'unknown',
    access: row.has_paid_chapters === true
      ? freeChapterCount === null ? 'unknown' : freeChapterCount > 0 ? 'mixed' : 'paid'
      : row.is_vip_exclusive === true ? 'paid' : row.is_free === true || row.has_paid_chapters === false ? 'free' : 'unknown',
    wordCount: count(row.word_count),
    chapterCount,
    publishedAt: null,
    updatedAt: sourceDate(row.last_chapter_at ?? row.updated_at),
    latestChapter: null,
    categories: category === undefined ? [] : [category],
    tags: [...new Set(tags)],
    attributes: [
      ...(viewCount === null ? [] : [{ key: 'heat', label: '阅读', value: String(viewCount) }]),
      ...(favoriteCount === null ? [] : [{ key: 'favorites', label: '收藏', value: String(favoriteCount) }]),
    ],
  };
}

function coverUrl(value: unknown, origin: URL): string | null {
  const raw = text(value);
  if (raw === null) return null;
  try {
    const url = new URL(raw, origin);
    if (url.username || url.password) return null;
    return url.origin === origin.origin || url.origin === 'https://img.321cdn.com' ? url.href : null;
  } catch {
    return null;
  }
}

export function chapters(value: unknown, origin: URL): readonly ChapterSummary[] {
  const seen = new Set<number>();
  return requiredRows(value, '目录').map((row, index) => {
    const chapterNo = positiveId(row.chapter_no);
    const title = text(row.display_title) ?? text(row.title);
    if (chapterNo === null || title === null || seen.has(chapterNo)) throw new Error('爱丽丝返回了无效或重复的章节。');
    seen.add(chapterNo);
    return {
      id: `chapter:read:${chapterNo}`,
      title,
      order: index,
      url: new URL(`/read/${chapterNo}`, origin).href,
      volumeTitle: text(apiRecord(row.volume)?.title),
      wordCount: count(row.word_count),
      updatedAt: sourceDate(row.published_at),
      isLocked: row.is_free === true || row.is_unlocked === true ? false : row.is_free === false ? true : null,
      attributes: [],
    };
  });
}

export function sourceDate(value: unknown): string | null {
  const input = text(value);
  if (input === null) return null;
  if (!/(?:Z|[+-]\d{2}:\d{2})$/u.test(input)) return parseSourceDate(input);
  const parsed = new Date(input);
  return Number.isNaN(parsed.valueOf()) ? null : parsed.toISOString();
}

export function chapterText(value: unknown): string | null {
  const body = text(value);
  if (body === null || !/^\s*</u.test(body)) return body;
  const $ = load(body, {}, false);
  $('script, style, iframe, noscript').remove();
  $('br').replaceWith('\n');
  $('p, div, li, blockquote, h1, h2, h3').append('\n\n');
  return text($.root().text().replace(/\r/gu, '').replace(/\n[\t ]+/gu, '\n').replace(/\n{3,}/gu, '\n\n'));
}

export function popularQueries(html: string): readonly string[] {
  const $ = load(html);
  const group = $('.filter-line').filter((_, element) => $(element).find('.filter-label').text().trim() === '热门搜索');
  return [...new Set(group.find('button.filter-option').toArray().flatMap((button) => text($(button).text()) ?? []))];
}
