// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8255.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverParent: 'li[data-no]',
    book: /^\/book\/\d+$/,
    chapter: /^\/book\/\d+\/\d+$/,
    images: /^img\.kepub\.net$/,
    search: (query, page) => ({
      path: '/search/all?keyword=' + encodeURIComponent(query) + '&type=all&page=' + page + '&limit=20&lang=zh-CN',
    }),
    chapters: 'ul.chapter-list a',
    text: '#content',
    home: '/?lang=zh-CN',
    results: ({ html }) => {
      const list: { bookNo: number, bookName: string, authorName: string, coverImg: string }[] = JSON.parse(html).data.books.list;
      return list.map(x => ({ path: '/book/' + x.bookNo, title: x.bookName, author: x.authorName, cover: x.coverImg }));
    },
    nextSearch: ({ html }) => JSON.parse(html).data.books.list.length === 20,
  });
