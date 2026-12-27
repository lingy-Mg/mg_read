// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/4704.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/\d+\/$/,
    chapter: /^\/\d+\/[\w-]+\.html$/,
    images: /^(?:cms\.samanlehua\.com|image\.yqmh\.com|[\w-]+\.kaimanhua\.com)$/,
    search: (query, page) => ({
      path: '/api/getsortlist/?comic_sort=&orderby=date&search_type=&search_key=' + encodeURIComponent(query) + '&page=' + page + '&size=48',
    }),
    results: ({ html }) => {
      const rows: { comic_id: number, comic_name: string, comic_author: string, cover_img: string }[] = JSON.parse(html).data.data;
      return rows.map(x => ({ path: '/' + x.comic_id + '/', title: x.comic_name, author: x.comic_author, cover: x.cover_img }));
    },
    nextSearch: ({ html }) => {
      const pager = JSON.parse(html).data.page;
      return Number(pager.current_page) < Number(pager.total_page);
    },
    chapters: '#js_chapter_list a.chapter-name',
    async gallery({ html }, reader) {
      const list = html.match(/chapter_img_list:(\[[^\]]*\])/);
      if (!list) return reader.blocked();
      return JSON.parse(list[1]!);
    },
  });
