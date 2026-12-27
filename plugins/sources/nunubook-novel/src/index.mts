// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8219.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/[a-z]+\/[\w-]+\/$/,
    chapter: /^\/[a-z]+\/[\w-]+\/\d+\.html$/,
    images: /^www\.nunubook\.com$/,
    search: query => ({ path: '/e/search/index.php', body: 'tbname=bookname&show=title&tempid=1&keyboard=' + encodeURIComponent(query) }),

    text: '#text',
    links: 'a:has(img), .s-nv-list a',
    async list({ $, url }, reader) {
      const id = $('#bookDetails').attr('data-bookid');
      if (!id || !/^\d+$/.test(id)) throw Error('Missing book number');
      type Result = { totalPage: number, list: { title: string, pic: string }[] };
      const fetch = (n: number) => reader.json<Result>('/e/extend/bookpage/pages.php?id=' + id + '&pageNum=' + n + '&dz=asc');
      const first = await fetch(0);
      const entries = [...first.list];
      for (let start = 1; start < first.totalPage; start += 3) {
        const chunk = await Promise.all(Array.from({ length: Math.min(3, first.totalPage - start) }, (_, j) => fetch(start + j)));
        for (const part of chunk) entries.push(...part.list);
      }
      return entries.map(row => ({ path: new URL(row.pic, url).pathname, title: row.title }));
    },
  });
