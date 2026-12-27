// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8378.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/\d+_\d+\/$/,
    chapter: /^\/\d+_\d+\/\d+\.html$/,
    images: /^www\.xvipxs\.net$/,
    search: query => ({ path: '/search.php', body: 'searchkey=' + encodeURIComponent(query) }),
    chapters: '#list dd a',
    text: '#content',
    cover: '#fmimg img', author: '#info p', intro: '#intro',
  });
