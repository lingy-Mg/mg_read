// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8481.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/book\/\d+\/$/,
    chapter: /^\/reader\/\d+\/\d+\.html$/,
    images: /^www\.(?:kaixinwx|kxdu)\.net$/,
    search: (query, page) => ({ path: '/search/' + encodeURIComponent(query) + '/' + page + '.html' }),
    chapters: 'a[name=chapters] + ul a',
    text: '#content',
    nextSearch: ({ $ }) => $('a:contains("下一页")').length > 0,
  });
