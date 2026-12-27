// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8287.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    cardTitle: node => (node.find('img').attr('alt') || node.text()).replace(/^《(.+?)》.*$/, '$1'),
    book: /^\/book_\d+\/$/,
    chapter: /^\/book_\d+\/\d+\.html$/,
    images: /^www\.jingdianbook\.com$/,
    search: (query, page) => ({
      path: '/search/title-' + Array.from(query, c => 'o_o' + c.codePointAt(0)!.toString(16)).join('') + '-p' + page + '.html',
    }),
    chapters: '#book-index dt a',
    text: '#content',
    cover: '#coverphoto img',
    details: ({ $ }) => ({ title: $('#pagename h2').text().replace(/小说$/, '') }),
  });
