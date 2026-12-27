// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8141.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/shu\/\d+\/$/,
    chapter: /^\/read\/\d+\/\d+\.html$/,
    images: /^(?:img\.alshuan\.com|www\.geged\.org)$/,
    search: query => ({ path: '/search/', body: 'searchkey=' + encodeURIComponent(query) }),
    chapters: '#ul_all_chapters a',
    text: '#article',
    cover: '.novel_info_main img',
  });
