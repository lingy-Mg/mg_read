// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/5607.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/[a-z][a-z0-9-]*\/$/,
    chapter: /^\/[a-z][a-z0-9-]*\/\d+\/$/,
    images: /^www\.22mt\.net$/,
    search: query => ({ path: '/search.php?q=' + encodeURIComponent(query) }),
    chapters: '.book_list2 a',
    text: 'article.font_max',
    links: '.hot a, .book_list a, .item a, dl a, .toplist a, a.img, .bookbox a, .book-info a, .bookinfo a, .book_list2 a',
  });
