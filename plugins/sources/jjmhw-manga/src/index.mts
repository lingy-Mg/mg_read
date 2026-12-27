// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/6923.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    sniffImages: true,
    book: /^\/book\/\d+$/,
    chapter: /^\/chapter\/\d+$/,
    images: /^www\.jjmhw\d*\.com$/,
    search: query => ({ path: '/search?keyword=' + encodeURIComponent(query) }),
    aliases: ['https://www.jjmhw.cc'],
    title: '.detail-main-info-title, .info h1',
    cover: '.detail-main-cover img, .banner_detail_form .cover img',
    author: '.detail-main-info-author, .info .subtitle:contains("作者")',
    chapters: '#detail-list-select a[href^="/chapter/"]',
    pages: '.comicpage img[data-original], #cp_img img[data-original]',
  });
