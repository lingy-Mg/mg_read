// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/4446.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    sniffImages: true,
    book: /^\/index\.php\/comic\/[\w-]+$/,
    chapter: /^\/index\.php\/chapter\/\d+$/,
    images: /^(?:oss\.mkzcdn\.com|static(?:-tw)?\.baozimh\.com|www\.mhua5\.com)$/,
    search: query => ({ path: '/index.php/search/' + encodeURIComponent(query) }),
    title: '.j-comic-title', cover: '.de-info__cover img',
    chapters: 'a.j-chapter-link',
    pages: 'img.lazy-read',
  });
