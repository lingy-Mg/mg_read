// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8222.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';
import { gbkQuery } from '../../../serial-reader/gbk.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    links: 'a[href*="/ebook/"]:has(img), .name a',
    cardTitle: node => node.find('img').attr('alt') || node.text(),
    book: /^\/ebook\/\d+\.html$/,
    chapter: /^\/chapter\/\d+_\d+\.html$/,
    images: /^www\.jimixs2\.com$/,
    search: query => ({ path: '/search.php?keyword=' + gbkQuery(query) }),
    chapters: '#ml .list-item a',
    // The suffix in /chapter/20882_2.html is a chapter number, not a page.
    nextText: () => undefined,
    text: '.content',
    cover: 'img[src*="/cover/"]',
  });
