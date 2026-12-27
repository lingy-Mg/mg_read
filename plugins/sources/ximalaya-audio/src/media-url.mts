/** Accept only official media hosts and the documented free redirect path. */
export function mediaUrl(value: string): string {
  if (value.length > 16384 || /[\u0000-\u001f\s#]/.test(value) || /_preview_/i.test(value)) return '';
  const cdn = /^(https?):\/\/((?:[a-z0-9-]+\.)*xmcdn\.com)(?::(?:80|443))?(\/[^\s]*)$/i.exec(value);
  if (cdn) return 'https://' + cdn[2] + cdn[3];
  const redirect = /^https?:\/\/mobile\.ximalaya\.com(?::(?:80|443))?(\/mobile\/redirect\/free\/play\/[1-9][0-9]{0,18}(?:\/[01])?)$/i.exec(value);
  return redirect ? 'https://mobile.ximalaya.com' + redirect[1] : '';
}

/** 选音质时就执行最终的地址检查，不能让一个无效候选遮住后续音源。 */
export function audioUrl(value: unknown, id: string, authorized = false): URL | null {
  if (typeof value !== 'string') return null;
  const raw = mediaUrl(value);
  if (!raw || !URL.canParse(raw)) return null;
  const url = new URL(raw);
  if (url.hostname === 'mobile.ximalaya.com') {
    const path = '/mobile/redirect/free/play/' + id;
    return [path, path + '/0', path + '/1'].includes(url.pathname) ? url : null;
  }
  if (url.hostname.startsWith('image') || url.hostname === 'fdfs.xmcdn.com') return null;
  const standard = /^\/(?:storages|group\d+)\/.+/u.test(url.pathname);
  if (!authorized && !standard && !/^\/[\w.-]+$/u.test(url.pathname)) return null;
  if (/\.(?:mp3|m4a|aac)$/iu.test(url.pathname)) return url;
  // 服务端授权的下载路径可能没有扩展名，交由代理按响应类型识别。
  if (authorized && (standard || url.pathname.startsWith('/download/')) && /\/[^/.]+$/u.test(url.pathname)) return url;
  return null;
}
