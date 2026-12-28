/** 全站榜单一次返回，分类按站点页码读取。两者仅为本次展示的专辑登记封面。 */
import { albums, offset, pageLength, type Page } from './albums.mjs';
import type { PluginDialogSubmission } from '@mgread/source-api';
import { accountManagement } from './member-center.mjs';
import { count, member, nativeId, request, rows, text, web, type Row } from './api.mjs';

const ranking = 'https://pc.ximalaya.com/simple-revision-for-pc/rank/v4/';
const sorts = ['综合', '最近更新', '最多播放'];
type Discovery = Page & { dialog?: PluginDialogSubmission; target: string | null; collectionId: string | null };

async function categories() {
  const data = await request(web + 'revision/category/v2/allCategory', {});
  const seen = new Set<string>();
  return rows(data.categories)
    .filter(c => !c.parentId && c.isDisplay !== false)
    .sort((a, b) => (count(a.orderNum) ?? 0) - (count(b.orderNum) ?? 0))
    .flatMap(c => {
      const id = nativeId(c.id);
      const title = text(c.title);
      if (!id || !title || seen.has(id)) return [];
      seen.add(id);
      return [{ id, title, target: 'category:' + id + ':1', count: null, icon: 'audio', url: null }];
    });
}

async function chart(id: string) {
  const data = await request(ranking + 'element', { rankingId: id });
  const block = rows(data.rankList).find(r => r.contentType === 2 && nativeId(r.rankId) === id);
  if (!block) throw new Error('专辑榜单不存在');
  return { title: text(block.title), list: rows(block.albums) };
}

async function rankings() {
  const data = await request(ranking + 'rankTabs', { sceneId: 1 });
  const group = rows(data.tabLists).find(t => t.id === 1);
  const ranks = rows(group?.tabWraps).slice(0, 4).flatMap(t => {
    const id = nativeId(t.rankingId);
    const title = text(t.name);
    return id && title ? [{ id, title, target: 'rank:' + id, count: null, icon: 'ranking', url: null }] : [];
  });
  if (!ranks[0]) throw new Error('全站榜单暂不可用');
  return { ranks, first: await chart(ranks[0].id) };
}

async function categoryPage(id: string, sort: string, start: number) {
  const page = Math.floor(start / pageLength) + 1;
  const data = await request(web + 'revision/category/v2/albums', {
    categoryId: id, pageNum: page, pageSize: pageLength, sort,
  });
  const total = count(data.total);
  const list = rows(data.albums);
  if (data.pageNum !== page || data.pageSize !== pageLength || total === null || list.length > pageLength) {
    throw new Error('分类页码不匹配');
  }
  return { list, more: list.length > 0 && page * pageLength < total };
}

function entries(list: Row[], rankStart?: number) {
  return albums(list).map(({ content, index }) => ({
    content, rank: rankStart === undefined ? null : rankStart + index, metric: null, recommendation: null,
  }));
}

function section(id: string, title: string, icon: string, child: object) {
  return { type: 'section', id, title, icon, subtitle: null, children: [child] };
}

function document(components: object[]) {
  return { kind: 'document', document: { components } };
}

async function home(pageSize: number) {
  // 两个站点独立更新，任一站点短暂失败时保留另一处可用的入口。
  const [charts, channels] = await Promise.allSettled([rankings(), categories()]);
  const components: object[] = [...await member.discovery(), {
    type: 'searchInput', id: 'search', label: '搜索专辑', placeholder: '输入关键词或粘贴喜马拉雅专辑链接', submitLabel: '搜索',
  }];
  if (charts.status === 'fulfilled') {
    const { ranks, first } = charts.value;
    const free = first.list.filter(item => item.isPaid === false);
    const picks = free.length ? free : first.list;
    const items = entries(picks.slice(0, Math.min(pageSize, 10)));
    if (items.length) {
      components.push(section('picks', (first.title ?? '全站榜单') + (free.length ? ' · 免费专辑' : ''), 'hot',
        { type: 'contentCollection', id: 'featured', layout: 'shelf', items, continuation: null }));
    }
    components.push(section('charts', '全站榜单', 'ranking',
      { type: 'categoryCollection', id: 'ranks', layout: 'chips', categories: ranks }));
  }
  if (channels.status === 'fulfilled' && channels.value.length) {
    components.push(section('categories', '专辑分类', 'category',
      { type: 'categoryCollection', id: 'channels', layout: 'grid', categories: channels.value }));
  }
  if (components.length === 1) throw new Error('喜马拉雅榜单与分类暂不可用');
  return document(components);
}

export async function discover({ target, cursor, collectionId, pageSize, dialog }: Discovery) {
  if (dialog) return { ...document([]), dialogReply: await member.act(dialog) };
  if ((cursor === null) !== (collectionId === null)) throw new Error('发现分页参数不完整');
  if (target === null && cursor === null) return home(pageSize);
  if (target === 'member-accounts' && cursor === null) return document(await accountManagement());
  if (!target) throw new Error('发现目标无效');
  const id = 'albums:' + target;
  if (collectionId !== null && collectionId !== id) throw new Error('发现列表不匹配');
  const start = offset(cursor, target);
  const category = /^category:([1-9]\d{0,18}):([123])$/u.exec(target);
  const rank = /^rank:([1-9]\d{0,18})$/u.exec(target);
  let list: Row[];
  let from: number;
  let more = false;
  const components: object[] = [];
  if (category) {
    const channel = category[1]!;
    const sort = category[2]!;
    const result = await categoryPage(channel, sort, start);
    list = result.list;
    more = result.more;
    from = start % pageLength;
    components.push({
      type: 'tabs', id: 'sort', selectedTabId: sort,
      tabs: sorts.map((label, i) => ({ id: String(i + 1), label, target: 'category:' + channel + ':' + (i + 1) })),
    });
  } else if (rank) {
    list = (await chart(rank[1]!)).list;
    from = start;
  } else {
    throw new Error('发现目标无效');
  }
  const slice = list.slice(from, from + pageSize);
  const items = entries(slice, rank ? start + 1 : undefined);
  const next = from + slice.length < list.length ? start + slice.length : more ? start - from + pageLength : null;
  const continuation = next === null ? null : { target, cursor: target + ':' + next };
  if (collectionId !== null) return { kind: 'append', collectionId, items, continuation };
  components.push({ type: 'contentCollection', id, layout: rank ? 'ranking' : 'coverGrid', items, continuation });
  return document(components);
}
