// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8504.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/\d+_\d+\/$/,
    chapter: /^\/\d+_\d+\/\d+\.html$/,
    images: /^(?:wap|www)\.yingsx\.com$/,
    search: query => ({ path: '/s.php', body: 'type=articlename&s=' + encodeURIComponent(query) }),
    chapters: 'ul.lb li a',
    text: '#nr',
    catalog: 'a[href$="_1/"]:contains("更多章节")',
  });
