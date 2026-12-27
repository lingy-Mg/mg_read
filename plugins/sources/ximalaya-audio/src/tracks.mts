/** 专辑按录入方向请求正序目录。播放地址只在 getContent 中解析，不从目录保留。 */
import type { PluginChaptersRequest, PluginAudioContentRequest } from '@mgread/source-api';
import { albumId, albumInfo, trackId, trackPage } from './albums.mjs';
import { memberLocked, memberTrack, PlaybackDenied, SignedInfoUnavailable } from './member-audio.mjs';
import { audioUrl } from './media-url.mjs';
import { SessionExpired } from './account.mjs';
import { audio, blocked, count, date, member, mobile, nativeId, request, row, rows, text, type Row } from './api.mjs';
import { contentLimits } from './content-limits.js';
import { audioAccess, audioFlag, audioMatches } from './audio-policy.mjs';

const pageSize = 200;
const groupSize = 1000;
export const deferredGroups = true;

function isPublicTrack(track: Row) {
  if (audioFlag(track.isPublic) !== true || audioFlag(track.isNoCopyright) === true || audioFlag(track.isDeleted) === true ||
      audioAccess(track) === 'denied') return false;
  // 免费专辑也有付费单集。普通免费单集的 isFree / isAuthorized 可能同时为 false，
  // 这两个字段仅在付费内容中指示整集免费开放。
  const paid = audioFlag(track.isPaid ?? track.is_paid);
  return paid === false || (paid === true && audioFlag(track.isFree ?? track.is_free) === true &&
    audioFlag(track.isAuthorized ?? track.is_authorized) === true);
}

/** 原包 publicFreeUrl 的匿名回退条件比普通目录更严格。明确免费时可没有 isPublic。 */
function confirmedFree(track: Row) {
  if ((track.isPublic != null && audioFlag(track.isPublic) !== true) || audioFlag(track.isNoCopyright) === true ||
      audioFlag(track.isDeleted) === true || audioAccess(track) !== 'full') return false;
  const paid = audioFlag(track.isPaid ?? track.is_paid);
  const free = audioFlag(track.isFree ?? track.is_free);
  const authorized = audioFlag(track.isAuthorized ?? track.is_authorized);
  return paid !== true && (free === true || (paid === false && authorized !== false && free !== false));
}

function episode(track: Row, album: string, order: number, signedIn: boolean, supportsUsage=false) {
  const id = nativeId(track.trackId ?? track.track_id ?? track.id);
  const title = text(track.title);
  if (!id || !title || !audioMatches(track, id, album)) throw new Error('单集信息不匹配');
  return {
    id: trackId(album, id), order, title, url: trackPage(id), volumeTitle: null,
    wordCount: null, updatedAt: date(track.createdAt),
    isLocked: isPublicTrack(track) ? false : signedIn ? memberLocked(track,supportsUsage) : true, attributes: [],
  };
}

async function loadPage(album: string, isAsc: boolean, pageId: number) {
  const response = await request(mobile + 'v1/album/track/v2', { albumId: album, pageId, pageSize, isAsc, device: 'android' });
  const data = row(response.data);
  const total = count(data.totalCount);
  const tracks = rows(data.list);
  const start = (pageId - 1) * pageSize;
  if (data.pageId !== pageId || data.pageSize !== pageSize || total === null || total > contentLimits.catalogItems ||
      tracks.length !== Math.min(pageSize, total - start)) {
    throw new Error('专辑目录不完整，请刷新后重试');
  }
  return { total, tracks };
}

export async function getChapters({ id, groupId, supportsDeferredGroups, supportsAudioUsage }: PluginChaptersRequest) {
  const album = albumId(id);
  const prefix = id + ':from:';
  const start = groupId === undefined ? 0 : Number(nativeId(groupId.slice(prefix.length))) - 1;
  if (groupId !== undefined && (!groupId.startsWith(prefix) || start < 0 ||
      start >= contentLimits.catalogItems || start % groupSize !== 0)) throw new Error('专辑分组不存在');
  const session = await member.current();
  const info = await albumInfo(album);
  const isAsc = info.isRecordDesc !== true;
  const firstPage = start / pageSize + 1;
  const first = await loadPage(album, isAsc, firstPage);
  const total = first.total;
  if (total === 0 && groupId === undefined) return { items: [], groups: [] };
  if (start >= total) throw new Error('专辑分组不存在');

  // 大目录在宿主支持时按连续集数分组。分组起点固定，新增单集不会改变旧组身份。
  const split = supportsDeferredGroups && total > 5000;
  const length = split ? groupSize : total;
  const groups = Array.from({ length: Math.ceil(total / length) }, (_, order) => {
    const base = order * length;
    return {
      id: prefix + (base + 1), order,
      title: split ? '第 ' + (base + 1) + '–' + Math.min(total, base + length) + ' 集' : '节目',
    };
  });
  const current = groupId === undefined ? groups[0] : groups.find(g => g.id === groupId);
  if (!current) throw new Error('专辑分组不存在');
  const end = Math.min(total, start + length);
  const items: ReturnType<typeof episode>[] = [];
  const seen = new Set<string>();

  // 每批最多三个请求，按页序合并。单页缺项、串集或跨页重复时不交付截断的目录。
  const lastPage = Math.ceil(end / pageSize);
  for (let page = firstPage; page <= lastPage; page += 3) {
    const batch = await Promise.all(Array.from({ length: Math.min(3, lastPage - page + 1) }, (_, index) =>
      page + index === firstPage ? first : loadPage(album, isAsc, page + index)));
    for (const result of batch) {
      if (result.total !== total) throw new Error('专辑目录已变化，请刷新');
      for (const track of result.tracks) {
        const item = episode(track, album, items.length, !!session, supportsAudioUsage);
        if (seen.has(item.id)) throw new Error('专辑目录包含重复单集');
        seen.add(item.id);
        items.push(item);
      }
    }
  }
  if (!member.matches(session)) blocked('登录状态已变化，请刷新目录。');
  const loaded = { ...current, order: 0, episodes: items };
  return {
    items,
    groups: groupId ? [loaded] : groups.map(g => g.order === 0 ? loaded : { ...g, deferred: true, episodes: [] }),
  };
}

export async function getContent({ id, chapterId, playbackSession }: PluginAudioContentRequest) {
  const album = albumId(id);
  const prefix = id + ':track:';
  const key = chapterId.startsWith(prefix) ? nativeId(chapterId.slice(prefix.length)) : null;
  if (!key) throw new Error('单集 ID 无效');
  const owner = member;
  const session = await owner.current();
  let unavailable: SignedInfoUnavailable | undefined;
  if (session) {
    try {
      const track = await memberTrack(owner, session, key, album,playbackSession);
      if (member !== owner || !member.matches(session)) throw new SessionExpired();
      return {
        chapterId, contentKind:'audio', title:text(track.title), updatedAt:date(track.createdAt),
        text:null, pages:[], media:audio(track.url),
        ...(track.usage ? {audioUsage:track.usage} : {}),
      };
    } catch (error) {
      if (member !== owner || !member.matches(session)) blocked('登录状态已变化，请重新播放。');
      if (error instanceof SessionExpired) {
        await owner.expire(session);
        blocked(error.message);
      }
      if (!(error instanceof SignedInfoUnavailable)) {
        blocked(error instanceof PlaybackDenied ? error.message : '会员音频解析失败，请稍后重试。');
      }
      unavailable = error;
      if (error.expired) await owner.expire(session);
    }
  }
  // 仅授权请求本身失败时可尝试匿名公开整集。不得覆盖已明确的试听、错集或无权限结论。
  const track = await request(mobile + 'track/' + key, { device: 'android' }).catch(error => {
    if (unavailable) blocked(unavailable.message);
    throw error;
  });
  if (owner !== member || !member.matches(unavailable?.expired ? undefined : session)) blocked('登录状态已变化，请重新播放。');
  const url = audioUrl(track.playUrl64,key) ?? audioUrl(track.playUrl32,key);
  if (unavailable) {
    if (!audioMatches(track,key,album) || !confirmedFree(track) || !url) blocked(unavailable.message);
  } else {
    if (!audioMatches(track, key, album)) throw new Error('单集与专辑不匹配');
    if (!isPublicTrack(track)) blocked('该单集未开放完整收听，请在喜马拉雅查看收听权限。');
  }
  return {
    chapterId, contentKind: 'audio', title: text(track.title), updatedAt: date(track.createdAt),
    text: null, pages: [], media: audio(url),
  };
}
