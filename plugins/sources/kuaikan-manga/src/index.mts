// 源仓库 https://www.yck2027.vip/yuedu/shuyuan/content/id/8356.html
import { load } from 'cheerio/slim';
import manifest from '../package.json' with { type: 'json' };
import { createReader } from '../../../serial-reader/reader.mjs';

// Nuxt serializes repeated primitive fields as parameters of an IIFE. Read
// the primitive table and flat record arrays without executing site scripts.
function nuxt(html: string, key: string) {
  const code = html.split('window.__NUXT__=')[1]?.split('</script>')[0] ?? '';
  const names = code.match(/^\(function\(([^)]*)\)/)?.[1]?.split(',') ?? [];
  const args = code.slice(code.lastIndexOf('}(') + 2).replace(/\)\);?\s*$/, '');
  const primitives = args.replace(/"(?:[^"\\]|\\.)*"|Array\(\d+\)|void 0|undefined/g, token =>
    token.startsWith('"') ? token : 'null');
  const values = JSON.parse('[' + primitives + ']') as unknown[];
  const params = new Map(names.map((name, i) => [name, values[i]]));
  function field(record: string, name: string) {
    const raw = record.match(new RegExp('(?:^|,)' + name + ':("(?:[^"\\\\]|\\\\.)*"|[\\w$.-]+)'))?.[1];
    if (!raw) return;
    return params.has(raw) ? params.get(raw) : JSON.parse(raw);
  }
  const list = code.split(key + ':[')[1] ?? '';
  const records: string[] = [];
  // A chapter may contain a nested label_info object. Only top-level
  // entries belong to the catalog, even when a literal title contains ']'.
  let depth = 0, start = 0;
  for (const m of list.matchAll(/"(?:[^"\\]|\\.)*"|[{}\]]/g)) {
    if (m[0] === ']' && depth === 0) break;
    if (m[0] === '{' && depth++ === 0) start = m.index + 1;
    if (m[0] === '}' && --depth === 0) records.push(list.slice(start, m.index));
  }
  return { field, records };
}

export const { activate, discover, search, searchSuggestions, getDetail, getChapters, getContent } =
  createReader(load, manifest.mgread, {
    coverFromBook: true,
    book: /^\/web\/topic\/\d+$/,
    chapter: /^\/web\/comic\/\d+\/$/,
    images: /^(?:[\w-]+\.)+(?:v3mh|kkmh|kuaikanmanhua)\.com$/,
    links: 'a.tabLink, a.link[title]',
    search: query => ({ path: '/sou/' + encodeURIComponent(query) }),
    cover: '.TopicHeader img.img[src]',
    title: '.TopicHeader h3.title', author: '.TopicHeader .nickname', intro: '.comicIntro .detailsBox p',
    async list({ html }) {
      const { field, records } = nuxt(html, 'comics');
      return records.map(record => ({
        path: '/web/comic/' + field(record, 'id') + '/',
        title: String(field(record, 'title') ?? ''),
        locked: field(record, 'locked') !== false || field(record, 'is_free') === false,
      }));
    },
    async gallery({ html }, reader) {
      const { records, field } = nuxt(html, 'comicImages');
      if (!records.length) reader.blocked();
      return records.map(record => String(field(record, 'url')));
    },
  });
