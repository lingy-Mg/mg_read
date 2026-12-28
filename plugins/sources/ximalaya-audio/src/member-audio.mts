/** 原包 Api.signedInfo 和 audio 的会员收听路径。仅接受与请求同一专辑、单集的完整授权。 */
import { accountFetch, listenAgent, SessionExpired, type Credentials, type ListenQuota } from './account.mjs';
import { audioAccess, audioFlag, audioMatches, audioFailure, isPublicTrack } from './audio-policy.mjs';
import { AudioCrypto } from './audio-crypto.mjs';
import { paidMediaUrl } from './paid-audio.mjs';
import { audioUrl } from './media-url.mjs';
import { row, type Row } from './api.mjs';
import type { Member } from './member.mjs';

/** 有的目录没有逐集授权标记，保留未知状态，点播时仍须逐集校验。 */
export function memberLocked(track: Row, supportsUsage=false): boolean | null {
  const access = audioAccess(track);
  if (access === 'denied' || audioFlag(track.isPublic) === false ||
      audioFlag(track.isNoCopyright) === true || audioFlag(track.isDeleted) === true) return true;
  if (isPublicTrack(track)) return false;
  const authorized = audioFlag(track.isAuthorized ?? track.is_authorized);
  if (access === 'full' && (authorized === true || audioFlag(track.isPaid ?? track.is_paid) !== true)) return false;
  if (supportsUsage && access === 'quota' && audioFlag(track.isPaid ?? track.is_paid) === true) return null;
  return authorized === undefined ? null : true;
}

export class PlaybackDenied extends Error {}
export class SignedInfoUnavailable extends Error {
  readonly expired: boolean;
  constructor(error: unknown) {
    super(error instanceof PlaybackDenied || error instanceof SessionExpired ? error.message : '会员音频授权失败，请稍后重试。');
    this.expired = error instanceof SessionExpired;
  }
}

async function signedInfo(member: Member, c: Credentials, trackId: string, quota?: ListenQuota) {
  const codec = new AudioCrypto();
  const data = await codec.encrypt(JSON.stringify({device:'android',trackId,...(quota ? {
    a1:quota.newDevice ? '1' : String(quota.remaining),a2:String(Date.now()),a3:'0',
  } : {})}));
  const ticket = await codec.ticket(c);
  if (!member.matches(c)) throw new SessionExpired();
  const url = 'https://mobile.ximalaya.com/fmobile-track/fmobile/track/v2/baseInfo';
  const response = await accountFetch(member.ctx,url,{
    method:'POST',headers:{'Content-Type':'application/json','x-tk':ticket,'User-Agent':listenAgent},
    body:JSON.stringify({data}),
  },c);
  if (response.status !== 200) throw new PlaybackDenied(audioFailure(response.status));
  const envelope = row(await response.json());
  if (Number(envelope.ret) === 401) throw new SessionExpired();
  if (envelope.ret !== 0 || typeof envelope.data !== 'string') {
    throw new PlaybackDenied(audioFailure(200,Number(envelope.ret)));
  }
  const decoded = row(JSON.parse(await codec.decrypt(envelope.data)));
  return row(typeof decoded.trackInfo === 'string' ? JSON.parse(decoded.trackInfo) : decoded.trackInfo);
}

async function media(track: Row, member: Member, c: Credentials, key: string, album: string) {
  for (const candidate of [track.playUrl64,track.playUrl32]) {
    const url = audioUrl(candidate,key,true);
    if (url) return url;
  }
  let variants: unknown;
  try {
    variants = typeof track.playUrlList === 'string' ? JSON.parse(track.playUrlList) : track.playUrlList;
  } catch { /* 可继续使用服务端提供的授权地址。 */ }
  if (Array.isArray(variants)) {
    for (const quality of ['mp3_64','m4a_64','mp3_32']) {
      for (const variant of variants) {
        if (typeof variant?.type !== 'string' || variant.type.toLowerCase() !== quality || typeof variant.url !== 'string') continue;
        try {
          const value = variant.url.startsWith('http') ? variant.url : await new AudioCrypto().decrypt(variant.url);
          const url = audioUrl(value,key,true);
          if (url) return url;
        } catch { /* 尝试下一个可用音质。 */ }
      }
    }
  }
  if (!member.matches(c)) throw new SessionExpired();
  const url = 'https://mpaywsa.ximalaya.com/mobile/track/pay/' + key + '/ts-' + Date.now() + '?device=android';
  const response = await accountFetch(member.ctx,url,{method:'GET',headers:{'User-Agent':listenAgent}},c);
  if (response.status !== 200) throw new PlaybackDenied(audioFailure(response.status));
  const info = row(await response.json());
  if (Number(info.ret) === 401) throw new SessionExpired();
  if (info.ret !== 0) throw new PlaybackDenied(audioFailure(200,Number(info.ret)));
  return audioUrl(await paidMediaUrl(info,key,album,c.token.split('&')[0]!),key,true);
}

export async function memberTrack(member: Member, c: Credentials, key: string, album: string, playbackSession?:string) {
  let track = await signedInfo(member,c,key).catch(error => { throw new SignedInfoUnavailable(error); });
  if (!member.matches(c)) throw new SessionExpired();
  let quota:ListenQuota|undefined;
  if (playbackSession && audioMatches(track,key,album) && audioAccess(track)==='quota' &&
      audioFlag(track.isPaid ?? track.is_paid)===true && memberLocked(track,true)===null) {
    quota=await member.usage.balance(c);
    if (!quota.newDevice && quota.remaining<=0) throw new PlaybackDenied('听时不足，请检查官方听时余额。');
    if (!member.matches(c)) throw new SessionExpired();
    track=await signedInfo(member,c,key,quota);
    if (!member.matches(c)) throw new SessionExpired();
  }
  if (!audioMatches(track,key,album) || (memberLocked(track) !== false &&
      !(quota && audioAccess(track)==='quota' && audioFlag(track.isPaid ?? track.is_paid)===true && memberLocked(track,true)===null))) {
    throw new PlaybackDenied('该账号未取得本集的完整收听权限。');
  }
  const url = await media(track,member,c,key,album);
  if (!member.matches(c)) throw new SessionExpired();
  if (!url) throw new PlaybackDenied('该单集暂时没有可用的完整音频。');
  const usage=quota && playbackSession ? member.usage.offer(c,album,playbackSession,quota) : undefined;
  return {title:track.title,createdAt:track.createdAt,url,usage};
}
