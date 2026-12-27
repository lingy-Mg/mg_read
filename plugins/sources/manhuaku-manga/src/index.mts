// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8344.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    sniffImages: true,
    book: /^\/comic\/\d+\.html$/,
    chapter: /^\/chapter\/\d+-\d+\.html$/,
    images: /^image\d*\.manhuaku\.com\.cn$/,
    search: (query, page) => ({ path: '/search?query=' + encodeURIComponent(query) + '&page=' + page }),
    nextSearch: ({ $ }) => $('a:contains("下一页")').length > 0,
    intro: '.profile-desc', author: '.profile-meta p:contains("作者")',
    async list({ $, url }, reader) {
      // The profile only shows the newest dozen. Each reader drawer has the full list.
      const link = $('.chapters a').first().attr('href');
      if (!link) throw Error('Missing reader link');
      const { $: drawer } = await reader.read(new URL(link, url).href);
      return drawer('.drawer-list a').toArray().map(a => ({
        path: drawer(a).attr('href')!, title: drawer(a).text(),
      }));
    },
    pages: 'img.chapter-image',
  });
