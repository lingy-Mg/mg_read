// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8139.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/html\/\d+\/\d+\/$/,
    chapter: /^\/html\/\d+\/\d+\/\d+\.html$/,
    images: /^www\.quduwx\.net$/,
    search: query => ({ path: '/modules/article/search.php?q=' + encodeURIComponent(query) }),
    chapters: 'ul.chapters a',
    text: '#acontent',
    normalize: path => path.replace(/^\/book\/info\/(\d+\/\d+)\.html$/, '/html/$1/'),
    details: ({ $, url }) => {
      const parts = $('h1').text().match(/《(.+?)》\s*作者[：:]\s*(\S+)/);
      const key = url.pathname.match(/^\/html\/(\d+)\/(\d+)\//);
      return { title: parts?.[1] ?? '', author: parts?.[2], cover: key ? '/files/article/image/' + key[1] + '/' + key[2] + '/' + key[2] + 's.jpg' : undefined };
    },
  });
