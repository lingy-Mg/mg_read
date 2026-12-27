// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8351.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/book\/\d+\/$/,
    chapter: /^\/book\/\d+\/\d+\.html$/,
    images: /^img\.99xs\.vip$/,
    search: query => ({ path: '/search/?searchkey=' + encodeURIComponent(query) }),
    chapters: '#list .book-info-main a',
    text: '#content',
    title: '.book-info h1, .info h1, .book-info-main h1, h1:not(:contains("笔趣阁"))',
  });
