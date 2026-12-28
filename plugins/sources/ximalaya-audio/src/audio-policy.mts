/** 迁自《听喜马拉雅》AudioPolicy.ets。只解析单集身份与授权标记，不处理账号材料。 */
export type AudioFlag = boolean | number | string | null | undefined;
export interface AudioAccess {
  id?: number | string;
  trackId?: number | string;
  track_id?: number | string;
  albumId?: number | string;
  album_id?: number | string;
  isPaid?: AudioFlag;
  is_paid?: AudioFlag;
  isAuthorized?: AudioFlag;
  is_authorized?: AudioFlag;
  isFree?: AudioFlag;
  is_free?: AudioFlag;
  isPreview?: AudioFlag;
  is_preview?: AudioFlag;
  isTrial?: AudioFlag;
  is_trial?: AudioFlag;
  isSample?: AudioFlag;
  is_sample?: AudioFlag;
  isPublic?: AudioFlag;
  isNoCopyright?: AudioFlag;
  isDeleted?: AudioFlag;
}
export function audioFlag(value: unknown): boolean | undefined {
  if (value === true || value === 1 || value === '1' || value === 'true') return true;
  if (value === false || value === 0 || value === '0' || value === 'false') return false;
  return undefined;
}
export function audioFailure(status: number, ret: number = 0): string {
  if (status === 401 || ret === 401) return '账号授权已失效';
  if (status === 403 || ret === 5 || ret === 403 || ret === 726) return '需要有权限的账号才能播放';
  if (ret === 924) return '该内容已下架';
  return '音频授权失败';
}
export function audioMatches(r: AudioAccess, track: string, album: string): boolean {
  if (!/^[1-9][0-9]{0,18}$/.test(track) || !/^[1-9][0-9]{0,18}$/.test(album)) return false;
  const ids: (number | string | undefined)[] = [r.trackId, r.track_id];
  let hasId = false;
  for (const id of ids) {
    if (id != null) { hasId = true; if (!sameId(id, track)) return false; }
  }
  if (!hasId && !sameId(r.id, track)) return false;
  const albums: (number | string | undefined)[] = [r.albumId, r.album_id];
  let hasAlbum = false;
  for (const id of albums) {
    if (id != null) { hasAlbum = true; if (!sameId(id, album)) return false; }
  }
  return hasAlbum;
}
function sameId(value: unknown, id: string) {
  return value === id || (Number.isSafeInteger(value) && String(value) === id);
}
export function audioAccess(r: AudioAccess): 'denied' | 'full' | 'quota' {
  const previews: AudioFlag[] = [r.isPreview, r.is_preview, r.isTrial, r.is_trial, r.isSample, r.is_sample];
  for (const flag of previews) {
    if (flag != null && audioFlag(flag) !== false) return 'denied';
  }
  const pairs: AudioFlag[][] = [[r.isPaid, r.is_paid], [r.isAuthorized, r.is_authorized], [r.isFree, r.is_free]];
  for (const pair of pairs) {
    let value: boolean | undefined;
    for (const flag of pair) {
      if (flag == null) continue;
      const parsed = audioFlag(flag);
      if (parsed === undefined || (value !== undefined && value !== parsed)) return 'denied';
      value = parsed;
    }
  }
  const paid = audioFlag(r.isPaid ?? r.is_paid);
  const authorized = audioFlag(r.isAuthorized ?? r.is_authorized);
  const free = audioFlag(r.isFree ?? r.is_free);
  if (authorized === true || free === true || (paid === false && authorized !== false && free !== false)) return 'full';
  return 'quota';
}

// 登录前后的公开单集使用相同规则。非付费整集也会同时返回 isFree=false 和
// isAuthorized=false。先校验公开状态、试听及冲突字段，付费内容仍要明确授权。
export function isPublicTrack(track: AudioAccess) {
  if (audioFlag(track.isPublic) !== true || audioFlag(track.isNoCopyright) === true || audioFlag(track.isDeleted) === true ||
      audioAccess(track) === 'denied') return false;
  const paid = audioFlag(track.isPaid ?? track.is_paid);
  return paid === false || (paid === true && audioFlag(track.isFree ?? track.is_free) === true &&
    audioFlag(track.isAuthorized ?? track.is_authorized) === true);
}
