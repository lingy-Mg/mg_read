/** 来自《听喜马拉雅》原包，仅用于当前账号经服务端授权的播放响应。 */
import { normalizedBase64 } from './auth-policy.mjs';
import { AudioCrypto } from './audio-crypto.mjs';
import { type AudioAccess, audioAccess, audioFlag, audioMatches } from './audio-policy.mjs';
import { mediaUrl } from './media-url.mjs';
export interface PaidMedia extends AudioAccess {
  ret?: number;
  fileId?: string;
  ep?: string;
  domain?: string;
  apiVersion?: string;
  duration?: number;
}

// Decode the official playback descriptor only after the service confirms full access.
export function paidDescriptorParts(ep: string): string[] {
  if (ep.length > 16384 || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(ep)) return [];
  const raw = Buffer.from(normalizedBase64(ep),'base64');
  const key = 'MZe3GV3txvMOKb1p';
  const state = new Uint8Array(256);
  for (let i = 0; i < 256; i++) state[i] = i;
  let j = 0;
  for (let i = 0; i < 256; i++) {
    j = (j + state[i]! + key.charCodeAt(i % key.length)) & 255;
    const swap = state[i]!; state[i] = state[j]!; state[j] = swap;
  }
  let i = 0; j = 0;
  for (let n = 0; n < raw.length; n++) {
    i = (i + 1) & 255; j = (j + state[i]!) & 255;
    const swap = state[i]!; state[i] = state[j]!; state[j] = swap;
    raw[n] = raw[n]! ^ state[(state[i]! + state[j]!) & 255]!;
  }
  const parts = new TextDecoder().decode(raw).trim().split('-');
  return parts.length === 4 && parts.every((p: string) => p.length > 0 && p.length < 2048) &&
    /^[a-fA-F0-9]{32}$/.test(parts[1]!) && /^[0-9]{10,20}$/.test(parts[3]!) ? parts : [];
}
export async function paidMediaUrl(r: PaidMedia, track: string, album: string, uid: string): Promise<string> {
  if (r.ret !== 0 || !audioMatches(r, track, album) || audioAccess(r) !== 'full' ||
    audioFlag(r.isAuthorized ?? r.is_authorized) !== true || !/^[1-9][0-9]{0,19}$/.test(uid) ||
    !r.fileId || !r.ep || !r.domain || !r.apiVersion || !/^[0-9]+\.[0-9]+\.[0-9]+$/.test(r.apiVersion) ||
    !Number.isInteger(r.duration) || (r.duration ?? 0) <= 0 || (r.duration ?? 0) > 2147483647) return '';
  const domain = /^https?:\/\/((?:[a-z0-9-]+\.)*xmcdn\.com)\/?$/i.exec(r.domain);
  if (!domain) return '';
  try {
    const filename = await new AudioCrypto().paidFilename(r.fileId);
    if (!/^[A-Za-z0-9][A-Za-z0-9/_.-]*\.(?:m4a|mp3)$/.test(filename) ||
      filename.split('/').some((s: string) => !s || s === '.' || s === '..')) return '';
    const parts = paidDescriptorParts(r.ep);
    if (!parts.length) return '';
    const query = 'buy_key=' + encodeURIComponent(parts[0]!) + '&duration=' + r.duration +
      '&sign=' + parts[1]! + '&timestamp=' + parts[3]! + '&token=' + encodeURIComponent(parts[2]!) +
      '&uid=' + uid + '&is_charge=true';
    return mediaUrl('https://' + domain[1] + '/download/' + r.apiVersion + '/' + filename + '?' + query);
  } catch (_) { return ''; }
}
