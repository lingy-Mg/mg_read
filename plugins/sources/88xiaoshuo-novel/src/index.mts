// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8245.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/book\/\d+\/index\.html$/,
    chapter: /^\/Partlist\/\d+\/\d+\.shtml$/,
    images: /^img\.88xiaoshuo\.net$/,
    search: query => ({ path: '/search.html?searchkey=' + encodeURIComponent(query) }),
    chapters: 'ul.read li a',
    text: '.content',
    normalize: path => path.replace(/^\/Partlist\/(\d+)\/$/, '/book/$1/index.html'),
    catalog: '.action a[href*="/Partlist/"]',
  });
