export const origin = 'https://wangyougu.net';

export function check(ok: unknown, message = '忘忧谷请求或页面格式无效。'): asserts ok {
  if (!ok) throw new Error(message);
}

export function text(value: unknown) {
  return typeof value === 'string' ? value.replace(/\s+/gu, ' ').trim() : '';
}

export function decodeHtml(value: string) {
  if (typeof value !== 'string' || !value) return '';
  return value
    .replace(/&nbsp;/giu, ' ')
    .replace(/&amp;/giu, '&')
    .replace(/&lt;/giu, '<')
    .replace(/&gt;/giu, '>')
    .replace(/&quot;/giu, '"')
    .replace(/&#0*39;|&#x0*27;/giu, "'")
    .replace(/&#(\d+);/gu, (_, code) => {
      const n = Number(code);
      return Number.isSafeInteger(n) && n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : '';
    })
    .replace(/&#x([0-9a-f]+);/giu, (_, hex) => {
      const n = parseInt(hex, 16);
      return Number.isSafeInteger(n) && n > 0 && n <= 0x10ffff ? String.fromCodePoint(n) : '';
    });
}

export function stripTags(value: string) {
  return text(decodeHtml(String(value || '').replace(/<[^>]+>/gu, ' ')));
}
