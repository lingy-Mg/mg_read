import { check, origin } from './utils.mts';

export const catOptions = [
  { id: 'all', title: '不限' },
  { id: 'mv', title: '电影' },
  { id: 'tv', title: '剧集' },
];

export const typeOptions = [
  { id: '', title: '不限' },
  { id: '1', title: '剧情' },
  { id: '9', title: '喜剧' },
  { id: '18', title: '惊悚' },
  { id: '2', title: '爱情' },
  { id: '4', title: '动作' },
  { id: '14', title: '纪录片' },
  { id: '19', title: '犯罪' },
  { id: '11', title: '恐怖' },
  { id: '17', title: '悬疑' },
  { id: '6', title: '冒险' },
  { id: '20', title: '动画' },
  { id: '5', title: '奇幻' },
  { id: '12', title: '科幻' },
  { id: '21', title: '家庭' },
  { id: '49', title: '历史' },
  { id: '41', title: '战争' },
  { id: '28', title: '传记' },
  { id: '23', title: '音乐' },
  { id: '76', title: '短片' },
  { id: '75', title: '古装' },
];

export const orderOptions = [
  { id: 'update', title: '资源更新' },
  { id: 'id', title: '添加时间' },
  { id: 'score', title: '豆瓣评分' },
];

export const qualityOptions = [
  { id: '', title: '不限' },
  { id: '10', title: '4K' },
  { id: '6', title: '蓝光原盘' },
  { id: '5', title: 'Remux' },
  { id: '4', title: 'BluRay-1080P' },
  { id: '3', title: 'BluRay-720P' },
  { id: '2', title: 'WEB-1080P' },
  { id: '1', title: 'WEB-720P' },
  { id: '-1', title: 'HDTV/HDRip/DVDRip' },
  { id: '-2', title: 'TS/CAM/HC/DVDScr' },
  { id: '7', title: 'BluRay-3D' },
];

export const defaultFilter = { cat: 'mv', type: '12', order: 'update', quality: '' };
export const catTitleMap = new Map(catOptions.map(o => [o.id, o.title]));
export const typeTitleMap = new Map(typeOptions.map(o => [o.id, o.title]));
export const orderTitleMap = new Map(orderOptions.map(o => [o.id, o.title]));
export const qualityTitleMap = new Map(qualityOptions.map(o => [o.id, o.title]));

export type Filter = typeof defaultFilter;

export function encodeFilter(f: Filter) {
  return `f:${f.cat}:${f.type}:${f.order}:${f.quality}`;
}

export function parseFilter(target: string | null) {
  if (target == null) return { ...defaultFilter };
  if (typeof target !== 'string' || !target.startsWith('f:')) return null;
  const parts = target.split(':');
  if (parts.length !== 5) return null;
  const [, cat, type, order, quality] = parts;
  if (!catTitleMap.has(cat) || !typeTitleMap.has(type) || !orderTitleMap.has(order) || !qualityTitleMap.has(quality)) {
    return null;
  }
  return { cat, type, order, quality };
}

export function buildListingUrl(filter: Filter | null, query: string | null, page: number) {
  if (filter) {
    const pathname = filter.cat === 'all' ? '/' : `/${filter.cat}`;
    const u = new URL(pathname, origin);
    if (filter.type) u.searchParams.set('type', filter.type);
    if (filter.cat === 'all') {
      if (filter.quality) u.searchParams.set('quality', filter.quality);
    } else {
      u.searchParams.set('order', filter.order || 'update');
    }
    if (page > 1) u.searchParams.set('p', String(page));
    return u.href;
  }
  check(query);
  const u = new URL('/search', origin);
  u.searchParams.set('q', query);
  if (page > 1) u.searchParams.set('p', String(page));
  return u.href;
}

export function filterSectionTitle(f: Filter) {
  const parts = [];
  if (f.cat !== 'all') parts.push(catTitleMap.get(f.cat));
  if (f.type) parts.push(typeTitleMap.get(f.type));
  if (f.cat === 'all' && f.quality) parts.push(qualityTitleMap.get(f.quality));
  if (f.cat !== 'all') parts.push(orderTitleMap.get(f.order));
  return parts.length ? parts.join(' · ') : '全部最新资源';
}

export function filterComponents(f: Filter) {
  const chips = (id: string, options: typeof catOptions, currentId: string, buildNext: (id: string) => Filter, icon = 'category') => ({
    type: 'categoryCollection',
    id,
    layout: 'chips',
    categories: options.map(opt => {
      const active = opt.id === currentId;
      return {
        id: `${id}-${opt.id || 'all'}`,
        title: active ? `✓ ${opt.title}` : opt.title,
        target: encodeFilter(buildNext(opt.id)),
        count: null,
        url: null,
        icon,
      };
    }),
  });

  const list = [
    chips('filter-cat', catOptions, f.cat, cat => ({ ...f, cat }), 'video'),
    chips('filter-type', typeOptions, f.type, type => ({ ...f, type }), 'category'),
  ];
  if (f.cat === 'all') {
    list.push(chips('filter-quality', qualityOptions, f.quality, quality => ({ ...f, quality }), 'category'));
  } else {
    list.push(chips('filter-order', orderOptions, f.order, order => ({ ...f, order }), 'category'));
  }
  return list;
}
