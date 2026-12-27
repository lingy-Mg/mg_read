// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8248.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/id\d+\/$/,
    chapter: /^\/id\d+\/\d+\.html$/,
    images: /^www\.zhuishu\.com$/,
    search: query => ({ path: '/search.php?q=' + encodeURIComponent(query) }),
    chapters: '.book_list2 a',
    text: 'article.font_max',
  });
