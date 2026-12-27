// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8349.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/info\/\d+\.html$/,
    chapter: /^\/book\/\d+\/\d+\.html$/,
    images: /^www\.51ss\.com$/,
    search: (query, page) => ({ path: '/search/articlename/' + encodeURIComponent(query) + '/' + page + '.html' }),
    chapters: 'dl.index dd a',
    text: '#acontent',
    catalog: 'a.btnlink[href*="/book/"]',
    title: 'span[style*="font-size:20px"]',
    cover: 'img[src*="/files/article/image/"]',
    nextSearch: ({ $ }) => $('a:contains("下一页")').length > 0,
  });
