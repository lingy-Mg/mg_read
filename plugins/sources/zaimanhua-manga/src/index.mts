// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/7777.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

const api = 'https://v4api.zaimanhua.com';
const client = '&channel=pc&app_name=zmh&version=1.0.0&timestamp=0&uid=0';
type Comic = { comic_py: string, title: string, authors: string, cover: string };
function card(x: Comic) {
  return { path: '/info/' + x.comic_py + '.html', title: x.title, author: x.authors, cover: x.cover };
}

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    book: /^\/info\/[\w-]+\.html$/,
    chapter: /^\/view\/\d+\/\d+\.html$/,
    api, images: /^images\.zaimanhua\.com$/,
    async root(reader) {
      const rank = await reader.json<{ data: Comic[] }>(api + '/app/v1/comic/rank/list?tag_id=0&by_time=0&rank_type=0&page=1&size=24' + client);
      return rank.data.map(card);
    },
    search: (query, page) => ({
      path: api + '/app/v1/search/index?keyword=' + encodeURIComponent(query) + '&source=0&page=' + page + '&size=24' + client,
    }),
    results: ({ html }) => JSON.parse(html).data.list.map(card),
    nextSearch: ({ html }) => JSON.parse(html).data.list.length === 24,
    onDetail: path => api + '/api/v1/comic2/comic/detail?comic_py=' + path.slice(6, -5) + client,
    details: ({ html }) => {
      const work = JSON.parse(html).data.comicInfo;
      return { title: work.title, cover: work.cover, description: work.description,
        author: work.authorsTagList?.map((a: { tagName: string }) => a.tagName).join('、') };
    },
    async list({ html }) {
      const work = JSON.parse(html).data.comicInfo;
      type Episode = { chapter_id: number, chapter_title: string, chapter_order: number, is_fee: boolean };
      const groups: { title: string, data: Episode[] }[] = work.chapterList;
      return groups.flatMap(group => group.data.sort((a, b) => a.chapter_order - b.chapter_order).map(ep => ({
        path: '/view/' + work.id + '/' + ep.chapter_id + '.html', title: ep.chapter_title,
        locked: !!ep.is_fee, volume: group.title,
      })));
    },
    onChapter: path => {
      const [, , work, chapter] = path.slice(0, -5).split('/');
      return api + '/api/v1/comic2/chapter/detail?comic_id=' + work + '&chapter_id=' + chapter + client;
    },
    async gallery({ html }, reader) {
      return JSON.parse(html).data?.chapterInfo?.page_url ?? reader.blocked();
    },
  });
