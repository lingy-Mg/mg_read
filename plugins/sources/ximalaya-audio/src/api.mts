/** 账号仅用于授权接口。封面、音频及其 Range 请求交给宿主代理。 */
import { Member } from './member.mjs';
import { accountFetch, SessionExpired } from './account.mjs';
import type { MgReadPluginContext } from '@mgread/source-api';
import { audioFailure } from './audio-policy.mjs';

export type Row = Record<string, unknown>;
export const web = 'https://www.ximalaya.com/';
export const mobile = 'https://mobile.ximalaya.com/mobile/';
const headers = { Referer: web };

let context: MgReadPluginContext;
export let member: Member;
export async function activate(ctx: MgReadPluginContext) {
  member?.cancel();
  context = ctx;
  member = new Member(ctx);
}

export function row(value: unknown): Row {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('喜马拉雅响应格式异常');
  return value as Row;
}

export function rows(value: unknown): Row[] {
  if (!Array.isArray(value)) throw new Error('喜马拉雅列表缺失');
  return value.map(row);
}

export function text(value: unknown) {
  return typeof value === 'string' ? value.trim() || null : null;
}

export function nativeId(value: unknown) {
  if (typeof value === 'number' && !Number.isSafeInteger(value)) return null;
  if (typeof value !== 'number' && typeof value !== 'string') return null;
  return /^[1-9]\d{0,18}$/u.test(String(value)) ? String(value) : null;
}

export function count(value: unknown) {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : null;
}

export function date(value: unknown) {
  const ms = count(value);
  return ms !== null && ms > 0 && ms <= 8640000000000000 ? new Date(ms).toISOString() : null;
}

export function blocked(message: string): never {
  return context.errors.raise({ code: 'source_access_blocked', message });
}

export async function request(endpoint: string, params: Record<string, string | number | boolean>) {
  const url = new URL(endpoint);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, String(value));
  const session = endpoint.startsWith(mobile + 'v1/album/') ? await member.current() : undefined;
  const init = { headers: { ...headers, Accept: 'application/json' } };
  const response = session ? await accountFetch(context, url.href, init, session).catch(async error => {
    if (error instanceof SessionExpired) {
      await member.expire(session);
      blocked(error.message);
    }
    throw new Error('喜马拉雅账号请求失败，请稍后重试。');
  }) : await context.http.fetch(url.href, init);
  const isTrack = endpoint.startsWith(mobile + 'track/');
  if (isTrack && (response.status === 401 || response.status === 403)) blocked(audioFailure(response.status));
  if (response.status === 401 || response.status === 403 || response.status === 429) {
    blocked('喜马拉雅暂时限制了访问，请稍后重试。');
  }
  if (!response.ok) throw new Error('喜马拉雅请求失败');
  const result = row(await response.json());
  if (session && Number(result.ret) === 401) {
    await member.expire(session);
    blocked(new SessionExpired().message);
  }
  if (isTrack && typeof result.ret === 'number' && result.ret !== 0) {
    const message = audioFailure(response.status, result.ret);
    if ([401, 403, 5, 726, 924].includes(result.ret)) blocked(message);
    return context.errors.raise({ code: 'source_media_resolution_failed', message });
  }
  const isMobile = endpoint.startsWith(mobile);
  if (result.ret !== (isMobile ? 0 : 200)) throw new Error('喜马拉雅未返回有效数据');
  return isMobile ? result : row(result.data);
}

function resourceUrl(value: unknown) {
  const raw = text(value);
  if (!raw || !URL.canParse(raw, 'https://imagev2.xmcdn.com/')) return null;
  const url = new URL(raw, 'https://imagev2.xmcdn.com/');
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.port || url.hash) return null;
  url.protocol = 'https:';
  return url;
}

const cdnPath = /^\/(?:storages|group\d+)\/.+/u;
export function cover(value: unknown) {
  const url = resourceUrl(value);
  if (!url || !/^(?:image(?:v?\d+)?|fdfs)\.xmcdn\.com$/u.test(url.hostname) || !cdnPath.test(url.pathname)) return null;
  if (!/\.(?:jpe?g|png|webp|gif)(?:!.*)?$/iu.test(url.pathname)) return null;
  return context.resource.proxy({ kind: 'image', url: url.href, headers });
}

export function audio(track: Row, id: string, authorized = false) {
  for (const value of [track.playUrl64, track.playUrl32]) {
    if (typeof value !== 'string' || /[\u0000-\u0020#]|_preview_/iu.test(value)) continue;
    const url = resourceUrl(value);
    if (!url) continue;
    // 免费单集也可能经站点重定向，最终音频容器由服务器决定。
    const redirect = url.hostname === 'mobile.ximalaya.com' &&
      [0, 1].some(quality => url.pathname === '/mobile/redirect/free/play/' + id + '/' + quality);
    const cdn = url.hostname.endsWith('.xmcdn.com') && !url.hostname.startsWith('image') &&
      (cdnPath.test(url.pathname) || (authorized && url.pathname.startsWith('/download/'))) && /\.(?:mp3|m4a|aac)$/iu.test(url.pathname);
    if (!cdn && !redirect) continue;
    return {
      url: context.resource.proxy({ kind: 'audio', url: url.href, headers }),
      resourceType: 'audio', resourcePolicy: 'sessionOnly', headers, expiresAt: null,
      mimeType: redirect ? null : /\.mp3$/iu.test(url.pathname) ? 'audio/mpeg'
        : /\.m4a$/iu.test(url.pathname) ? 'audio/mp4' : 'audio/aac',
    };
  }
  return context.errors.raise({ code: 'source_media_resolution_failed', message: '该单集暂时没有可用的完整音频。' });
}
