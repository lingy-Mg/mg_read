// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8384.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/book\/\d+\/$/,
    chapter: /^\/read\/\d+\/$/,
    images: /^img\.songzimanhua\.com$/,
    search: query => ({ path: '/search/?q=' + encodeURIComponent(query) }),
    links: 'a.hero-poster, a.comic-card, a:has(img[alt])',
    chapters: '#all-chapters a', reverse: true,
    pages: 'img.reader-page-image',
  });
