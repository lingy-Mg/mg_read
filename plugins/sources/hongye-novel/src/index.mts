// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8435.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

import { gbkQuery } from '../../../serial-reader/gbk.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/shuzhai\/\d+\/$/,
    chapter: /^\/shuzhai\/\d+\/\d+\.html$/,
    images: /^img\.hongyebookzhai\.com$/,
    search: query => ({ path: '/modules/article/search.php?searchkey=' + gbkQuery(query) }),
    chapters: '#list dd a',
    text: '#content',
    aliases: ['https://www.hongyebookzhai.com'],
  });
