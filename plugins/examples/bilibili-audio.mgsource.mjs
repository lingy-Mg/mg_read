/* @mgread-source-v1
{
  "id": "org.mgread.example.bilibili-audio",
  "displayName": "哔哩哔哩听书（单文件示例）",
  "version": "0.1.1",
  "pluginApi": 1,
  "sourceUrl": "https://www.bilibili.com/",
  "contentKinds": [
    "audio"
  ],
  "description": "搜索站内有声书作品，也可粘贴公开视频链接，按分 P 播放独立音轨。",
  "icon": { "mediaType": "image/png", "encoding": "base64" },
  "r18": false
}
*/

/**
 * 单文件开发示例，改编自 plugins/sources/bilibili-audio/src/index.mts。
 * MgRead 通过 activate 注入公开上下文，每次激活时清空内存缓存。
 * 请求走宿主 HTTP，封面和音轨走资源代理，作品和分集分别沿用 BV 号与 CID。
 */

const api = 'https://api.bilibili.com';
const site = 'https://www.bilibili.com';
const userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/136.0.0.0 Safari/537.36';
const requestHeaders = Object.freeze({
  Accept: 'application/json, text/plain, */*',
  'Accept-Language': 'zh-CN,zh;q=0.9',
  Referer: `${site}/`,
  'User-Agent': userAgent,
});
let context;
const views = new Map();

/** @param {import('../../packages/mg_read_source_api/index.d.ts').MgReadPluginContext} next */
export async function activate(next) {
  context = next;
  views.clear();
  next.log.info('source_activated');
}

export async function discover(request) {
  if (request.target !== null || request.cursor !== null || request.collectionId !== null) {
    throw new Error('Discovery is not supported.');
  }
  return frozen({
    kind: 'document',
    document: {
      components: [{
        type: 'section',
        id: 'audio-links',
        title: 'B站链接听书',
        subtitle: '粘贴视频链接、分享文本或 BV 号，读取后选择分 P 播放音频。',
        icon: 'audio',
        children: [{
          type: 'searchInput',
          id: 'video-link',
          label: 'B站视频链接或 BV 号',
          placeholder: 'https://www.bilibili.com/video/BV… 或 b23.tv 短链接',
          submitLabel: '读取音频',
        }],
      }],
    },
  });
}

export async function search(request) {
  const query = request.query.trim();
  if (query === '')
    return frozen({ items: [], nextCursor: null, totalCount: 0 });
  const bvid = await inputBvid(query);
  if (bvid !== null) {
    const detail = await getDetail({ id: `bvid:${bvid}` });
    return frozen({ items: [detail], nextCursor: null, totalCount: 1 });
  }
  const page = cursorPage(request.cursor);
  const limit = clamp(request.pageSize);
  const json = await fetchJson(`${api}/x/web-interface/search/type?${new URLSearchParams({ search_type: 'video', keyword: query, page: String(page) })}`);
  const data = asObject(json.data);
  const results = Array.isArray(data.result) ? data.result : [];
  const items = results.filter(isObject).map((entry) => {
    const bvid = validBvid(text(entry.bvid));
    if (bvid === null)
      return null;
    return summary({
      bvid,
      title: stripHtml(text(entry.title)) || `视频 ${bvid}`,
      author: text(entry.author) || null,
      cover: text(entry.pic),
      description: stripHtml(text(entry.description)) || null,
      duration: parseDuration(text(entry.duration)),
    });
  }).filter((item) => item !== null).slice(0, limit);
  return frozen({ items, nextCursor: results.length >= limit ? `search:${page + 1}` : null, totalCount: numberOrNull(data.numResults) });
}

export async function searchSuggestions(_request) {
  return frozen({ items: [], nextCursor: null });
}

export async function getDetail(request) {
  const bvid = contentBvid(request.id);
  const data = await view(bvid);
  const item = summary({
    bvid,
    title: text(data.title) || `视频 ${bvid}`,
    author: text(asObject(data.owner).name) || null,
    cover: text(data.pic),
    description: text(data.desc) || null,
    duration: numberOrNull(data.duration),
  });
  return frozen({ ...item, description: text(data.desc) || null, aliases: [], catalogUrl: item.url });
}

export async function getChapters(request) {
  const bvid = contentBvid(request.id);
  const data = await view(bvid);
  const pages = Array.isArray(data.pages) ? data.pages.filter(isObject) : [];
  const items = pages.map((page, index) => {
    const cid = text(page.cid);
    if (cid === '')
      return null;
    const pageNumber = numberOrNull(page.page) ?? index + 1;
    const title = text(page.part) || `P${pageNumber}`;
    return frozen({
      id: episodeId(bvid, cid), title, order: index,
      url: `${site}/video/${bvid}/?p=${pageNumber}`,
      volumeTitle: '音频选集', wordCount: null,
      updatedAt: null, isLocked: null,
      attributes: durationAttribute(page.duration),
    });
  }).filter((item) => item !== null);
  const groups = items.length === 0 ? [] : [frozen({ id: `group:${bvid}:pages`, title: '视频选集', order: 0, episodes: items })];
  return frozen({ items, groups });
}

export async function getContent(request) {
  const bvid = contentBvid(request.id);
  const cid = episodeCid(request.chapterId, bvid);
  const params = new URLSearchParams({ bvid, cid, qn: '80', fnval: '16', fourk: '1' });
  const data = await fetchJson(`${api}/x/player/playurl?${params}`);
  const payload = asObject(data.data);
  const dash = asObject(payload.dash);
  const tracks = (Array.isArray(dash.audio) ? dash.audio.filter(isObject) : [])
    .filter((track) => text(track.codecs).startsWith('mp4a.') && safeHttpUrl(text(track.baseUrl || track.base_url)))
    .sort((left, right) => (numberOrNull(right.bandwidth) ?? 0) - (numberOrNull(left.bandwidth) ?? 0));
  const upstream = text(tracks[0]?.baseUrl || tracks[0]?.base_url);
  if (!safeHttpUrl(upstream))
    return requireContext().errors.raise({
      code: 'source_media_resolution_failed', message: 'B站未返回可播放的独立音轨。', annotation: '请确认视频公开可用后重试。',
    });
  const headers = { Referer: `${site}/video/${bvid}/`, 'User-Agent': userAgent };
  return frozen({
    chapterId: request.chapterId, contentKind: 'audio', title: null, updatedAt: null,
    text: null, pages: [],
    media: {
      url: requireContext().resource.proxy({ kind: 'audio', url: upstream, headers }),
      resourceType: 'audio', resourcePolicy: 'sessionOnly', expiresAt: null,
      mimeType: 'audio/mp4', headers,
    },
  });
}

async function view(bvid) {
  const cached = views.get(bvid);
  if (cached !== undefined && cached.expires > Date.now())
    return cached.value;
  if (views.size >= 16)
    views.delete(views.keys().next().value);
  const value = fetchJson(`${api}/x/web-interface/view?bvid=${encodeURIComponent(bvid)}`).then((response) => {
    const data = asObject(response.data);
    if (text(data.bvid) !== bvid)
      throw new Error('B站返回的视频与输入不一致。');
    return data;
  });
  const entry = { expires: Date.now() + 60_000, value };
  views.set(bvid, entry);
  try {
    return await value;
  }
  catch (error) {
    if (views.get(bvid) === entry)
      views.delete(bvid);
    throw error;
  }
}

async function fetchJson(url) {
  const response = await requireContext().http.fetch(url, { headers: requestHeaders });
  if (!response.ok) {
    if ([403, 412, 429].includes(response.status))
      blocked(`B站请求被拒绝（HTTP ${response.status}）。`);
    throw new Error(`B站请求失败（HTTP ${response.status}）。`);
  }
  const payload = await response.json();
  const root = asObject(payload);
  if ([-352, -412].includes(Number(root.code)))
    blocked(`B站访问受限（${root.code}）。`);
  if (Number(root.code) !== 0)
    throw new Error(`B站未返回视频数据：${text(root.message) || text(root.code)}。`);
  return root;
}

function blocked(message) {
  return requireContext().errors.raise({ code: 'source_access_blocked', message, annotation: '请稍后重试；这不表示数据源未安装。' });
}

async function inputBvid(input) {
  const direct = /(?<![A-Za-z0-9])BV[1-9A-HJ-NP-Za-km-z]{10}(?![A-Za-z0-9])/u.exec(input)?.[0];
  if (direct !== undefined)
    return direct;
  const short = /https?:\/\/b23\.tv\/[A-Za-z0-9]+/u.exec(input)?.[0];
  if (short !== undefined) {
    const response = await requireContext().http.fetch(short, { headers: requestHeaders });
    if ([403, 412, 429].includes(response.status))
      blocked(`B站短链接请求被拒绝（HTTP ${response.status}）。`);
    const target = new URL(response.url || short);
    const match = /^\/video\/(BV[1-9A-HJ-NP-Za-km-z]{10})(?:\/|$)/u.exec(target.pathname);
    if (response.ok && (target.hostname === 'www.bilibili.com' || target.hostname === 'bilibili.com') && match?.[1])
      return match[1];
    throw new Error('无法解析 B站短链接，请使用完整视频链接或 BV 号。');
  }
  if (/bilibili\.com|b23\.tv|^BV/u.test(input))
    throw new Error('请输入有效的 B站视频链接或 BV 号。');
  return null;
}

function summary(value) {
  return frozen({
    id: `bvid:${value.bvid}`, title: value.title, contentKind: 'audio', coverOrientation: 'landscape',
    author: value.author, url: `${site}/video/${value.bvid}/`, coverUrl: proxyImage(value.cover),
    description: value.description, language: 'zh-CN', status: 'unknown', access: 'unknown',
    wordCount: null, chapterCount: null, publishedAt: null, updatedAt: null, latestChapter: null,
    categories: [], tags: [], attributes: durationAttribute(value.duration),
  });
}

function proxyImage(value) {
  if (value === '')
    return null;
  const url = absoluteHttpUrl(value.startsWith('//') ? `https:${value}` : value);
  return url === null ? null : requireContext().resource.proxy({ kind: 'image', url, headers: { Referer: `${site}/` } });
}

function contentBvid(id) {
  const match = /^bvid:(BV[1-9A-HJ-NP-Za-km-z]{10})$/u.exec(id);
  if (match?.[1] === undefined)
    throw new Error('Video ID is invalid.');
  return match[1];
}

function episodeId(bvid, cid) { return `bvid:${bvid}:cid:${cid}`; }

function episodeCid(id, bvid) {
  const match = new RegExp(`^bvid:${bvid}:cid:(\\d+)$`, 'u').exec(id);
  if (match?.[1] === undefined)
    throw new Error('Episode ID is invalid.');
  return match[1];
}

function validBvid(value) {
  return /^BV[1-9A-HJ-NP-Za-km-z]{10}$/u.test(value) ? value : null;
}

function cursorPage(cursor) {
  if (cursor === null)
    return 1;
  const page = Number(cursor.startsWith('search:') ? cursor.slice(7) : NaN);
  if (!Number.isSafeInteger(page) || page < 2 || page > 1000)
    throw new Error('Cursor is invalid.');
  return page;
}

function clamp(value) { return Math.max(1, Math.min(50, Math.floor(value))); }

function durationAttribute(value) {
  const duration = numberOrNull(value);
  return duration === null ? [] : [{ key: 'durationSeconds', label: '时长（秒）', value: String(duration) }];
}

function parseDuration(value) {
  const parts = value.split(':').map(Number);
  if (parts.some((part) => !Number.isFinite(part)))
    return null;
  return parts.reduce((total, part) => total * 60 + part, 0);
}

function stripHtml(value) { return decodeHtml(value.replace(/<[^>]*>/gu, '').replace(/\s+/gu, ' ')).trim(); }

function decodeHtml(value) {
  return value.replace(/&amp;/giu, '&').replace(/&quot;/giu, '"').replace(/&#39;/giu, "'")
    .replace(/&lt;/giu, '<').replace(/&gt;/giu, '>').replace(/&nbsp;/giu, ' ');
}

function absoluteHttpUrl(value) { return safeHttpUrl(value) ? new URL(value).toString() : null; }

function safeHttpUrl(value) {
  try {
    const url = new URL(value);
    return (url.protocol === 'https:' || url.protocol === 'http:') && url.username === '' && url.password === '';
  }
  catch {
    return false;
  }
}

function text(value) { return typeof value === 'string' ? value.trim() : typeof value === 'number' ? String(value) : ''; }

function numberOrNull(value) { return typeof value === 'number' && Number.isFinite(value) ? value : null; }

function asObject(value) { return value !== null && typeof value === 'object' && !Array.isArray(value) ? value : {}; }

function isObject(value) { return value !== null && typeof value === 'object' && !Array.isArray(value); }

function frozen(value) { return Object.freeze(value); }

function requireContext() { if (context === undefined)
  throw new Error('Source is not activated.'); return context; }

/* @mgread-source-icon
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
+pU13d+m9EfWfoCLydbnlAC0WgE8Z2tuNDjoFCLlceZ1xP379c+yfgQkt5kH4N2jWyvP/nD3nvZuzCuGn8stKoDYBw8fgDtL
r+f27q4OcYj29TzV2DtIYJh3D4C9g4See+4k4MYNffUB4lH1btVDd3qcT3OrQxERcyR/v6GRWw6dQ5wy0a8jkHxUWmqzc9GA
ItOQP9jCbMWUtNbqqIxkSgJa2USUTBAgkcmgOa4X8y9mCkB2SHagZKedXF5S809AaBGuF0v3y1wvn6cToCWhz1bpt308lRBW
k4tEl+iKZm4xiz/LwpSAwz3Y3bu37P72TdvZfTh/3P7WiHtHt3j44OfvTNsu/uG3Rmxfz7t4N7y1fdPu3r1l2Nsz7KfNd8Wk
B8CdO/PO/FOL/+Dix3F05OP+eV1jUnYrjkMdzwCcwPXEiCdJIo1nJMYgZ2DyEFx4hzXyZgZkjYZiZkk8oX1kTA9QmVJ1aUsF
ggxyg8cAj+61d2PmsQiabvfWNcHPOwG40JXUFdEBWDB5x+UAskbwx1rYri7QdvU0T4PL7rF8SvJrGearOaHIWxWgi2Uu02A9
kE7SLdBjeLnC8aeTigAwHI140PzI/X3Y4TuwdqF1jycszko+PDq34qzku8cT3m8ANT/PDEBAFxmMxVnJ4qxk93jC298a8f72
+yuJAAD3X2ChfbAPHuw31U7KFMLt2/6ocz1uIy/H/XLqBc9BPwF0IugJgBNRZyRGAsaSppJibEXBk58hDGnHzwyt6kdKAE1C
CMkwIDWQ2bgkESIsinTBoiPEDFmMnZmX5cjXTkC/gASQ/P0a6SY0AiBkRjBACCvUT2nZQO9SdhYv++2S2m9cjPjmmnjzKmAp
DTRsGzHpzi91nscv9b7eXEoCeADu74NvL+2y7eK/+O/OBoN2Mf58b8Y70MPde6lBeFEe+3hySSJI7+d5x4oDAHiwx8MHe62K
iXDnjm6+dj9iu6rfHPdmPvHxrMzPavdTUCeATgieNCChEYixk7PaFevm82spgmwcgq2RU7dWFmzJ2Xh+y1AuKJKqJdV01Ba9
zszrLjtxe7vnePveC6/5wYVrtk4AP3sUSoCfnAn5lzd48ADIJNiyFZaWboDlI8Dytn+JbDZbcw0lcX9GKHX3lrDkiyNAgytd
YhEu3mj/xe/o5iIJdCcT3r2RFsteIs7OoxwWaZ6+u+HlsNDbRzt+e3dXv4gbi4DevQFh957ePtrx069tefv6licNN5uqZt67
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
4kRlYG1gJXFK0zhQJ654HGidkMn+X3/1N+K//Z/+i+Nnctz/xr+jKvy08lnejZl1UNMUo2K0GDbqWRizeuS5Twrgq5+za/DV
Wd/H1bSKoZrWygyZV+YwwGoUVcng4ytX+qf4398+xb9/OYa3PCu2iqK8JueuBW47uC35FhL/oQexSK5P7ADqIvVUek5uUOgL
6CehJXQAdowoSBbJ95MhpAYAKcwtftsNYK4YS9DQJgjO7apWuSNc8X1oK0dL498gMCwkI+lIcvDJPS41FSMNtaQaYsWEJ+oD
KCWUJErJo8gaopOsIc1ETCWNSZwK/kTg41z4pCIKOawwRxyV/v1vf73GM3pKF+NwLxnM3v7WiPcxAl7DMl9MXzYk4KTpuLtM
SmhAZYRVkNdikvBb/jDnY8ALRwBouQ24QP9Bz1IPXrDmW64g567lyAH0XB5AFhI2AG1DnKaSECWkmoYqAlUGPxds5NAxjUOj
505aJ5T+vW//pfjN3/uD00svwP/9H4yrd/6yx3JSjjoqClNAXWI8q5X3enXudZ0XVf3k6Imw+7l+dpyefeKj2quqp0lmWYzT
kKFL9Ou6CkK1PcUUN0bjhoL7VPzRX/2NbYrXa2WvkvWrDuzAcU3gNqlNihsUugblDhagFQQKOAqYCpEdCgWoHGBg6/ZtyAIQ
jDRrJwAEW5FIXgRycbUS9KYCkLACD7vYQr/YDbJmXxDmTFSxbQonQkds1OTr9FAfYE2iBhSZphIgm6NGqhwmAsaAnwh8DGpD
YMGAQAuSu8zoO52NqFu3Il8AIlpGCb57PGEX7agXuP1lrABEnDOh3yJAh9wE5qAqibHFBKphBhmW5oHSU/j9p7p7S8udF4RI
F+mDyyjiBAYSzCgTmFPqAqib5lANIYKIBtSCKqRO8YjAKcWhhF4S/gjMaV53p/qjv/Yb4Tf+w3/x5CJApCk7p/jtm/V9/KTM
jrftSRSrDegrZ/A/6fV0/ezch6Prfrj7J5/rh/fh5I34Jj6Yfdjveo1sNplVFj0o68dqM27G7e2q5m/fv5T78Hjv5tYPZuWu
wV8N8NdcfN0drwi4LugqhC0RQxJdiYU1lu8AssYLIjBhLQIBs/SRWmhg4UYyEGYNTsOwAtl+Gv7d1s+NxPQqnlbPJI5d9qel
p2EzfjI6IDagNMJTdcCYnlbe3s1tVSLQSVWQpiTOJfZBdCCGuWJNpLuTM+acdcEPOw/tX+7dGP364YPyZZiGrVQ5ANze/ZI2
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
V1EbAAAAAElFTkSuQmCC
*/
