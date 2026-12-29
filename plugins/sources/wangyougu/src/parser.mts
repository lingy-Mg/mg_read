import type { MgReadPluginContext } from '@mgread/source-api';
import { decodeHtml, origin, stripTags, text } from './utils.mts';

function coverUrl(ctx: MgReadPluginContext, value: string) {
  if (!value || /bs-docs-masthead-pattern\.png/i.test(value)) return null;
  let url;
  try {
    url = new URL(decodeHtml(value), origin);
  } catch {
    return null;
  }
  if (url.origin !== origin || url.protocol !== 'https:' || url.username || url.password ||
      !/^\/Uploads\/Picture\/[\w./-]+\.(?:jpe?g|png|webp|gif)$/iu.test(url.pathname)) return null;
  // Cover descriptors are readable by the host. Keep only the public image path.
  url.search = url.hash = '';
  return ctx.resource.proxy({ kind: 'image', url: url.href, headers: { Referer: origin + '/' } });
}

type Metadata = { author?: string | null; description?: string | null; categories?: string[] };

export function summary(ctx: MgReadPluginContext, id: string, title: string, image: string, extra: Metadata = {}) {
  return {
    id,
    title,
    contentKind: 'video',
    coverOrientation: 'portrait',
    author: extra.author || null,
    url: `${origin}/m_${id.slice(2)}.html`,
    coverUrl: coverUrl(ctx, image),
    description: extra.description || null,
    language: 'zh-CN',
    status: 'unknown',
    access: 'unknown',
    wordCount: null,
    chapterCount: null,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: extra.categories || [],
    tags: [],
    attributes: [],
  };
}

function extractAttr(tag: string, name: string) {
  const re = new RegExp(`\\b${name}=["']([^"']*)["']`, 'iu');
  return re.exec(tag)?.[1] || '';
}

function extractImgSrc(block: string) {
  const imgs = block.match(/<img\b[^>]*>/giu) || [];
  for (const img of imgs) {
    const orig = extractAttr(img, 'data-original') || extractAttr(img, 'data-src');
    if (orig && !/bs-docs-masthead-pattern\.png/i.test(orig)) return orig;
    const src = extractAttr(img, 'src');
    if (src && !/bs-docs-masthead-pattern\.png/i.test(src)) return src;
  }
  return '';
}

export function parseListingCards(ctx: MgReadPluginContext, html: string, categoryTitle: string | null = null) {
  const blocks = html.split(/<div\s+class="mone\s+prel">/iu).slice(1);
  const seen = new Map<string, ReturnType<typeof summary>>();
  for (const rawBlock of blocks) {
    const block = rawBlock.split(/<div\s+class="pagelist/iu, 1)[0];
    const linkMatch = /<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*>/iu.exec(block);
    if (!linkMatch) continue;
    const id = 'm:' + linkMatch[1];
    const h5Match = /<h5\b[^>]*>[\s\S]*?<a\b[^>]*>([\s\S]*?)<\/a>/iu.exec(block);
    const titleAttr = decodeHtml(extractAttr(linkMatch[0], 'title')).replace(/\s*\(\d{4}\)\s*$/u, '');
    const title = stripTags(h5Match?.[1] || '') || text(titleAttr);
    if (!title || seen.has(id)) continue;
    const actorMatch = /<p>\s*主演：([\s\S]*?)<\/p>/iu.exec(block);
    const author = actorMatch ? stripTags(actorMatch[1]) : null;
    seen.set(id, summary(ctx, id, title, extractImgSrc(block), {
      author: author || null,
      categories: categoryTitle ? [categoryTitle] : [],
    }));
  }
  return [...seen.values()];
}

export function parseHomeTableRows(ctx: MgReadPluginContext, html: string, categoryTitle: string | null = null) {
  const table = /<table\b[^>]*class="[^"]*\bdata\b[^"]*"[^>]*>[\s\S]*?<\/table>/iu.exec(html)?.[0] || '';
  const seen = new Map<string, ReturnType<typeof summary>>();
  const trRe = /<tr\b[^>]*>([\s\S]*?)<\/tr>/giu;
  let tr;
  while ((tr = trRe.exec(table)) !== null) {
    const rowHtml = tr[1];
    const link = /<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*>([\s\S]*?)<\/a>/iu.exec(rowHtml);
    if (!link) continue;
    const id = 'm:' + link[1];
    const titleAttr = decodeHtml(extractAttr(link[0], 'title')).replace(/\s*\(\d{4}\)\s*$/u, '');
    const title = stripTags(link[2]) || text(titleAttr);
    if (!title || seen.has(id)) continue;
    seen.set(id, summary(ctx, id, title, extractImgSrc(rowHtml), {
      categories: categoryTitle ? [categoryTitle] : [],
    }));
  }
  return [...seen.values()];
}

export function parseSearchCards(ctx: MgReadPluginContext, html: string) {
  const blocks = html.split(/<div\s+class="minfo\s+clearfix">/iu).slice(1);
  const seen = new Map<string, ReturnType<typeof summary>>();
  for (const rawBlock of blocks) {
    const block = rawBlock.split(/<div\s+class="pagelist/iu, 1)[0];
    const h4Match = /<h4\b[^>]*class="[^"]*\bnomt\b[^"]*"[^>]*>[\s\S]*?<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*>([\s\S]*?)<\/a>/iu.exec(block);
    const fallbackLink = h4Match || /<a\b[^>]*href="\/m_([a-zA-Z0-9]+)\.html"[^>]*title="([^"]*)"/iu.exec(block);
    if (!fallbackLink) continue;
    const id = 'm:' + fallbackLink[1];
    const title = stripTags(fallbackLink[2] || '').replace(/\s*\(\d{4}\)\s*$/u, '');
    if (!title || seen.has(id)) continue;
    seen.set(id, summary(ctx, id, title, extractImgSrc(block)));
  }
  return [...seen.values()];
}

export function parseNextPage(html: string, currentPage: number) {
  const pagelist = /<div\s+class="pagelist\b[\s\S]*?<\/div>/iu.exec(html)?.[0] || '';
  if (!pagelist) return null;
  const nextAnchor = /<a\b[^>]*class="[^"]*\bnext\b[^"]*"[^>]*>/iu.exec(pagelist)?.[0];
  if (!nextAnchor) return null;
  const href = decodeHtml(extractAttr(nextAnchor, 'href'));
  if (!href) return null;
  try {
    const u = new URL(href, origin);
    if (u.origin !== origin) return null;
    const next = Number(u.searchParams.get('p'));
    return Number.isSafeInteger(next) && next === currentPage + 1 ? next : null;
  } catch {
    return null;
  }
}

function base32ToHex(base32: string) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits = 0;
  let value = 0;
  const bytes = [];
  for (const ch of base32.toUpperCase()) {
    const idx = alphabet.indexOf(ch);
    if (idx < 0) return null;
    value = (value << 5) | idx;
    bits += 5;
    if (bits >= 8) {
      bytes.push((value >>> (bits - 8)) & 0xff);
      bits -= 8;
    }
  }
  if (bytes.length !== 20) return null;
  return bytes.map(b => b.toString(16).padStart(2, '0')).join('');
}

export function extractBtihFromMagnet(magnetHref: string) {
  try {
    const u = new URL(decodeHtml(magnetHref));
    if (u.protocol !== 'magnet:') return null;
    for (const xt of u.searchParams.getAll('xt')) {
      const m40 = /^urn:btih:([a-f0-9]{40})$/i.exec(xt);
      if (m40) return m40[1].toLowerCase();
      const m32 = /^urn:btih:([a-z2-7]{32})$/i.exec(xt);
      if (m32) return base32ToHex(m32[1]);
    }
  } catch {
    // Ignore malformed magnet URI.
  }
  return null;
}

export function parseDetailPage(html: string) {
  const h1Raw = /<h1\b[^>]*>([\s\S]*?)<\/h1>/iu.exec(html)?.[1] || '';
  const title = stripTags(h1Raw.replace(/<small\b[\s\S]*?<\/small>/giu, ''));

  const minfoBlock = /<div\s+class="minfo\b[\s\S]*?(?=<div\s+class="related\b|<\/main>|$)/iu.exec(html)?.[0] || html;
  const cover = extractImgSrc(minfoBlock);

  const metaLines = [];
  const categories = [];
  let author = null;
  const liRe = /<li\b[^>]*class="[^"]*\bclearfix\b[^"]*"[^>]*>([\s\S]*?)<\/li>/giu;
  let li;
  while ((li = liRe.exec(minfoBlock)) !== null) {
    const line = stripTags(li[1]);
    if (!line) continue;
    if (/^(?:类型|地区|导演|编剧|主演|imdb|豆瓣)[:：]/iu.test(line)) {
      metaLines.push(line);
      if (/^导演[:：]/iu.test(line)) author = line.replace(/^导演[:：]\s*/u, '') || null;
      if (/^类型[:：]/iu.test(line)) {
        for (const tag of line.replace(/^类型[:：]\s*/u, '').split(/[\s/、,]+/u)) {
          if (tag && categories.length < 6) categories.push(tag);
        }
      }
    }
  }

  const allres = /<div\s+class="related\s+allres"[\s\S]*?(?=<div\s+class="related\s+(?!allres)|<\/main>|$)/iu.exec(html)?.[0] || '';
  const paths = new Set<string>();
  const rows = [];
  const trRe = /<tr\b[^>]*>([\s\S]*?)<\/tr>/giu;
  let tr;
  while ((tr = trRe.exec(allres)) !== null) {
    const rowHtml = tr[1];
    const link = /<a\b[^>]*href="(\/r_[a-zA-Z0-9]+\.html)"[^>]*>([\s\S]*?)<\/a>/iu.exec(rowHtml);
    if (!link) continue;
    const name = stripTags(link[2]);
    if (!name || paths.has(link[1])) continue;
    paths.add(link[1]);
    const tds = [...rowHtml.matchAll(/<td\b[^>]*>([\s\S]*?)<\/td>/giu)].map(m => stripTags(m[1]));
    const size = tds[1] || '';
    const date = tds[2] || '';
    rows.push({ resourcePath: link[1], name, size, date });
  }

  return { title, cover, author, categories, description: metaLines.join('\n'), rows };
}

export function parseResourcePage(html: string) {
  const magnetMatch = /href="(magnet:\?[^"]+)"/iu.exec(html);
  const hash = magnetMatch ? extractBtihFromMagnet(magnetMatch[1]) : null;
  const introRaw = /<section\b[^>]*id="contents"[^>]*>([\s\S]*?)<\/section>/iu.exec(html)?.[1] || '';
  const intro = stripTags(introRaw);
  return { hash, intro };
}
