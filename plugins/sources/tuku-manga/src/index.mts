// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/7373.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/manga-\d+\/$/,
    chapter: /^\/chapter\d+\/$/,
    images: /^(?:by|image\d+|cover\d+)\.tuku\.cc$/,
    search: query => ({ path: '/search?title=' + encodeURIComponent(query) }),
    cover: '.manga-cover img', author: '.manga-info-wrap p:contains("作者")',
    chapters: '.manga-chapter-wrap a',
    pages: '.content img[data-original]',
  });
