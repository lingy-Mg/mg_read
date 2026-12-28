import { contentLimits } from './content-limits.js';
const record = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const text = (v) => typeof v === 'string' ? v.trim() : '';
function numberKey(v) {
    const key = String(v);
    return /^[1-9]\d*$/u.test(key) ? key : null;
}
function url(value) {
    if (!text(value) || !URL.canParse(text(value)))
        return null;
    const u = new URL(text(value));
    return /^https?:$/u.test(u.protocol) && !u.username && !u.password ? u.href : null;
}
const base = 'https://m.i275.com';
const pageSize = 2000;
export function albumApi(ctx) {
    // Keep the current ranking stable for home continuations. Proxies and media
    // addresses are never persisted, and a new activation drops both snapshots.
    let home;
    let last;
    async function request(path) {
        const response = await ctx.http.fetch(base + path, { headers: { Accept: 'application/json', Referer: base + '/' } });
        if (!response.ok)
            throw Error('i275 HTTP ' + response.status);
        const body = await response.json();
        if (!record(body) || (body.code !== undefined && Number(body.code) !== 200))
            throw Error('Invalid i275 response');
        return body;
    }
    function card(row) {
        const id = numberKey(row.album_id);
        const title = text(row.title) || text(row.album_name);
        if (!id || !title)
            throw Error('Invalid i275 album');
        const cover = url(row.cover_url);
        return {
            id: 'album:' + id, title, contentKind: 'audio', coverOrientation: 'portrait',
            author: text(row.teller) || text(row.author) || null, url: base + '/book.html?id=' + id,
            coverUrl: cover ? ctx.resource.proxy({ kind: 'image', url: cover, headers: { Referer: base + '/' } }) : null,
            description: text(row.description) || null, language: 'zh-CN', status: 'unknown', access: 'unknown',
            wordCount: null, chapterCount: Number(row.count) || null, publishedAt: null, updatedAt: null, latestChapter: null,
            categories: text(row.cat) ? [text(row.cat)] : [], tags: [], attributes: [],
        };
    }
    async function list(path) {
        const { data } = await request(path);
        if (!record(data) || !Array.isArray(data.items))
            throw Error('Missing i275 listing');
        const rows = new Map();
        for (const row of data.items) {
            if (!record(row))
                continue;
            const id = numberKey(row.album_id);
            // Remote matches without an album have no public track listing.
            if (id && text(row.title) && !rows.has(id))
                rows.set(id, row);
        }
        return { rows: [...rows.values()], more: data.has_more === true };
    }
    async function tracks(id, page, size) {
        const body = await request('/api/albums/' + id + '/tracks?user_id=-1&page=' + page + '&page_size=' + size);
        if (!Array.isArray(body.data) || !body.data.every(record))
            throw Error('Missing i275 tracks');
        const rows = body.data;
        const total = Number(body.total);
        if (!Number.isSafeInteger(total) || total < 1 || total > contentLimits.catalogItems ||
            !rows.length || rows.some(t => numberKey(t.album_id) !== id))
            throw Error('Invalid i275 catalog');
        return { rows, total };
    }
    async function catalog(id) {
        const { total, rows } = await tracks(id, 1, pageSize);
        const size = rows.length;
        for (let page = 2; rows.length < total; page++) {
            const next = await tracks(id, page, pageSize);
            if (next.total !== total || next.rows.length !== Math.min(size, total - rows.length))
                throw Error('Incomplete i275 catalog');
            rows.push(...next.rows);
        }
        const seen = new Set();
        const items = rows.map((row, order) => {
            const key = numberKey(row.id);
            const title = text(row.title);
            if (!key || !title || seen.has(key))
                throw Error('Invalid i275 track');
            seen.add(key);
            return {
                id: 'album:' + id + ':' + key, order, title, url: base + '/book.html?id=' + id + '&track=' + key,
                volumeTitle: null, wordCount: null, updatedAt: null, attributes: [],
                isLocked: Number(row.price) > 0 || row.is_locked === true || row.is_paid === true || row.is_free === false,
            };
        });
        if (items.length !== total)
            throw Error('Incomplete i275 catalog');
        return { items, rows };
    }
    function read(id, refresh = false) {
        if (!refresh && last?.id === id && last.expires > Date.now())
            return last.value;
        const value = catalog(id);
        last = { id, value, expires: Date.now() + 60000 };
        value.catch(() => { if (last?.value === value)
            last = undefined; });
        return value;
    }
    return {
        async ranking(offset, size) {
            if (!home || (!offset && home.expires <= Date.now())) {
                const { rows } = await list('/tingyou-app/rank?type=extract&limit=50');
                if (!rows.length)
                    throw Error('Empty i275 ranking');
                home = { rows, expires: Date.now() + 60000 };
            }
            return { values: home.rows.slice(offset, offset + size).map(card), total: home.rows.length };
        },
        async search(query, cursor, limit) {
            const match = /^search:([1-9]\d*):(\d+)$/u.exec(cursor ?? 'search:1:0');
            if (!match || !Number.isSafeInteger(Number(match[1])) || !Number.isSafeInteger(Number(match[2])))
                throw Error('Invalid search cursor');
            const page = Number(match[1]), offset = Number(match[2]);
            const { rows, more } = await list('/tingyou-app/search?keyword=' + encodeURIComponent(query) + '&page=' + page + '&client=h5');
            const items = rows.slice(offset, offset + limit).map(card);
            const end = offset + items.length;
            const nextCursor = end < rows.length ? 'search:' + page + ':' + end : more ? 'search:' + (page + 1) + ':0' : null;
            return { items, nextCursor, totalCount: null };
        },
        async detail(id) {
            const { rows, total } = await tracks(id, 1, 1);
            const item = card({ ...rows[0], title: rows[0]?.album_name, count: total });
            return { ...item, catalogUrl: item.url, aliases: [] };
        },
        async chapters(id, refresh) {
            const { items } = await read(id, refresh);
            return { items, groups: [{ id: 'album:' + id, title: '专辑', order: 0, episodes: items }] };
        },
        async content(id, chapterId) {
            if (!chapterId.startsWith('album:' + id + ':'))
                throw Error('Invalid i275 chapter ID');
            const { items, rows } = await read(id);
            const track = items.find(item => item.id === chapterId);
            if (!track)
                throw Error('Unknown i275 track');
            if (track.isLocked)
                return ctx.errors.raise('interaction_required');
            const row = rows[track.order];
            const stream = url(row.audio_url) ?? url(row.audio_url2);
            if (!stream)
                return ctx.errors.raise('source_media_resolution_failed');
            const headers = { Accept: '*/*' };
            return { chapterId, contentKind: 'audio', title: track.title, updatedAt: null, text: null, pages: [],
                media: { url: ctx.resource.proxy({ kind: 'audio', url: stream, headers }), headers,
                    resourceType: 'audio', resourcePolicy: 'sessionOnly', expiresAt: null, mimeType: null } };
        },
    };
}
