// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8328.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/book\/\d+\/$/,
    chapter: /^\/book_\d+\/\d+\.html$/,
    images: /^www\.xianqihaotianmi\.org$/,
    search: query => ({ path: '/s.php?keyword=' + encodeURIComponent(query) + '&t=1' }),
    chapters: '#chapterlist p a',
    text: '#chaptercontent',
    catalog: 'a[href$="/all.html"]',
    cover: '.synopsisArea_detail img',
    author: 'p.author', intro: 'p.review', omit: '#content_tip',
  });
