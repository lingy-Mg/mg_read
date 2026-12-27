// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8050.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    skipListCovers: true,
    book: /^\/novel\/[\w-]+$/,
    chapter: /^\/novel\/[\w-]+\/\d+$/,
    images: /^b\.swiftpipe\.net$/,
    search: query => ({ path: '/search/index?keyword=' + encodeURIComponent(query) }),
    chapters: '.chapter_list a',
    text: '.chapter_content_box',
    omit: 'a, .chapter_end, .chapter_tool, .catalog_box',
  });
