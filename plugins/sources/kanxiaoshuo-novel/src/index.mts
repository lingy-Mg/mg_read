// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8348.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/novel\/[\w-]+$/,
    chapter: /^\/novel\/[\w-]+\/chapter\/\d+$/,
    images: /^(?:(?:www\.)?kanxiaoshuo\.org)$/,
    search: (query, page) => ({ path: '/search?keywords=' + encodeURIComponent(query) + '&page=' + page }),
    chapters: '#chapter-ul a',
    text: 'article.reading-container,article#reading-container',
    aliases: ['https://kanxiaoshuo.org'],
    details: ({ $ }) => {
      const cover = $('img.w-40').attr('src');
      return cover?.startsWith('/static/') ? { cover } : {};
    },
    normalize: path => path.replace(/\/$/, ''),
    catalog: 'a[href$="/chapters"]', title: 'h1.text-2xl',
    nextSearch: ({ $ }) => $('a:contains("下一页")').length > 0,
  });
