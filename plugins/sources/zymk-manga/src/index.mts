// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/2112.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';
import { contentLimits } from './content-limits.js';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/\d+\/$/,
    chapter: /^\/\d+\/[\w-]+\.html$/,
    images: /^(?:chapter-cover\.yyhao\.com|mhpic\.(?:yyhao|zymkcdn)\.com)$/,
    search: query => ({ path: '/sort/all.html?key=' + encodeURIComponent(query) }),
    cover: 'img[data-src*="chapter-cover"]',
    chapters: '.chapterlist a.chapterBtn', reverse: true,
    async gallery({ html }, reader) {
      if (/\b(?:price|is_vip):[1-9]/.test(html)) reader.blocked();
      const folder = html.match(/chapter_addr_original:"([^"]+)"/)?.[1];
      const count = Number(html.match(/end_var:(\d+)/)?.[1]);
      if (!folder || !Number.isSafeInteger(count) || count < 1 || count > contentLimits.mangaPages) throw Error('Missing chapter manifest');
      return Array.from({ length: count }, (_, i) =>
        'https://mhpic.yyhao.com/comic/' + folder + (i + 1) + '.jpg-zymk.middle');
    },
  });
