// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8043.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/\d+_\d+\/$/,
    chapter: /^\/\d+_\d+\/\d+\.html$/,
    images: /^img\.xsbook\.org$/,
    search: async (query, _, home) => {
      const { $ } = await home();
      const path = $('form#search').attr('action');
      if (!path || !/^\/search\d*\.html$/.test(path)) throw Error('Missing search form');
      return { path: path + '?searchkey=' + encodeURIComponent(query) };
    },
    chapters: '#list dl a',
    text: '#chaptercontent',
  });
