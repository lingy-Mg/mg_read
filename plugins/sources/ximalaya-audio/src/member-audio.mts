/** 原包 Api.signedInfo 和 audio 的会员收听路径。仅接受与请求同一专辑、单集的完整授权。 */
import { accountFetch, SessionExpired, type Credentials } from './account.mjs';
import { audioAccess, audioFlag, audioMatches, audioFailure } from './audio-policy.mjs';
import { AudioCrypto } from './audio-crypto.mjs';
import { paidMediaUrl } from './paid-audio.mjs';
import { mediaUrl } from './media-url.mjs';
import { row, type Row } from './api.mjs';
import type { Member } from './member.mjs';

export function memberAccess(track: Row) {
  return audioAccess(track) === 'full' && audioFlag(track.isAuthorized ?? track.is_authorized) === true &&
    audioFlag(track.isPublic) !== false && audioFlag(track.isNoCopyright) !== true && audioFlag(track.isDeleted) !== true;
}

export class PlaybackDenied extends Error {}

async function signedInfo(member: Member, c: Credentials, trackId: string) {
  const codec = new AudioCrypto();
  const data = await codec.encrypt(JSON.stringify({device:'android',trackId}));
  const url = 'https://mobile.ximalaya.com/fmobile-track/fmobile/track/v2/baseInfo';
  const response = await accountFetch(member.ctx,url,{
    method:'POST',headers:{'Content-Type':'application/json','x-tk':await codec.ticket(c)},
    body:JSON.stringify({data}),
  },c);
  if (!response.ok) throw new PlaybackDenied(audioFailure(response.status));
  const envelope = row(await response.json());
  if (Number(envelope.ret) === 401) throw new SessionExpired();
  if (envelope.ret !== 0 || typeof envelope.data !== 'string') {
    throw new PlaybackDenied(audioFailure(200,Number(envelope.ret)));
  }
  const decoded = row(JSON.parse(await codec.decrypt(envelope.data)));
  return row(typeof decoded.trackInfo === 'string' ? JSON.parse(decoded.trackInfo) : decoded.trackInfo);
}

async function media(track: Row, member: Member, c: Credentials, key: string, album: string) {
  for (const url of [track.playUrl64,track.playUrl32]) {
    if (typeof url === 'string' && mediaUrl(url)) return mediaUrl(url);
  }
  let variants: unknown;
  try {
    variants = typeof track.playUrlList === 'string' ? JSON.parse(track.playUrlList) : track.playUrlList;
  } catch { /* 可继续使用服务端提供的授权地址。 */ }
  if (Array.isArray(variants)) {
    for (const quality of ['mp3_64','m4a_64','mp3_32']) {
      for (const variant of variants) {
        if (variant?.type !== quality || typeof variant.url !== 'string') continue;
        try {
          const value = variant.url.startsWith('http') ? variant.url : await new AudioCrypto().decrypt(variant.url);
          const url = mediaUrl(value);
          if (url) return url;
        } catch { /* 尝试下一个可用音质。 */ }
      }
    }
  }
  if (!member.matches(c)) throw new SessionExpired();
  const url = 'https://mpaywsa.ximalaya.com/mobile/track/pay/' + key + '/ts-' + Date.now() + '?device=android';
  const response = await accountFetch(member.ctx,url,{method:'GET'},c);
  if (!response.ok) throw new PlaybackDenied(audioFailure(response.status));
  const info = row(await response.json());
  if (Number(info.ret) === 401) throw new SessionExpired();
  return paidMediaUrl(info,key,album,c.token.split('&')[0]!);
}

export async function memberTrack(member: Member, c: Credentials, key: string, album: string): Promise<Row> {
  const track = await signedInfo(member,c,key);
  if (!member.matches(c)) throw new SessionExpired();
  if (!audioMatches(track,key,album) || !memberAccess(track)) {
    throw new PlaybackDenied('该账号未取得本集的完整收听权限。');
  }
  const url = await media(track,member,c,key,album);
  if (!member.matches(c)) throw new SessionExpired();
  if (!url) throw new PlaybackDenied('该单集暂时没有可用的完整音频。');
  return {title:track.title,createdAt:track.createdAt,playUrl64:url};
}
