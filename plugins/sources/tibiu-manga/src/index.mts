// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/7267.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

const api = '/index.php/api/data/';

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    sniffImages: true,
    book: /^\/comic\/\d+$/,
    chapter: /^\/chapter\/\d+$/,
    images: /^s3-aws\.tibiu\.xyz$/,
    links: 'a.home3-banner-slide',
    search: (query, page) => ({ path: api + 'search?key=' + encodeURIComponent(query.split('/')[0]!) + '&page=' + page }),
    results: ({ html }) => {
      const rows: { id: string, name: string, pic: string, author: string }[] = JSON.parse(html).data;
      return rows.map(x => ({ path: '/comic/' + x.id, title: x.name, cover: x.pic, author: x.author }));
    },
    onDetail: path => api + 'comicinfo?cid=' + path.slice(7),
    details: ({ html }) => {
      const x = JSON.parse(html).data;
      return { title: x.name, author: x.author, description: x.content, cover: x.pic };
    },
    async list({ html }, reader) {
      const work = JSON.parse(html).data;
      type Row = { id: string, name: string, xid: string, vip: string, cion: string };
      const result = await reader.json<{ data: Row[] }>(api + 'chapter?mid=' + encodeURIComponent(work.id));
      return result.data.sort((a, b) => Number(a.xid) - Number(b.xid)).map(ch => ({
        path: '/chapter/' + ch.id, title: ch.name, locked: Number(ch.vip) > 0 || Number(ch.cion) > 0,
      }));
    },
    onChapter: path => api + 'pic?cid=' + path.slice(9),
    async gallery({ html }) {
      const rows: { img: string, xid: string }[] = JSON.parse(html).data;
      return rows.sort((a, b) => Number(a.xid) - Number(b.xid)).map(row => row.img);
    },
  });
