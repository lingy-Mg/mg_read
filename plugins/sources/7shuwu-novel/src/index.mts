// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8485.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/book\/\d+\/$/,
    chapter: /^\/\d+\/\d+\/\d+\.html$/,
    images: /^www\.7shuwu\.org$/,
    search: query => ({ path: '/s.html', body: 's=' + encodeURIComponent(query) + '&type=articlename' }),
    chapters: 'ul.chapters a',
    text: '#content',
    catalog: '.infolink a:contains("章节目录")', title: '.cataloginfo h3', author: '.infotype p',
  });
