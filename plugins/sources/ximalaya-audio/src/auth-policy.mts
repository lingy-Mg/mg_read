/** 原包 AuthPolicy.ets 和 Base64Policy.ets 的参数校验。 */
export interface Params { mobile?: string; sendType?: string; biz?: string; nonce?: string; fdsOtp?: string; code?: string; smsKey?: string; deviceId?: string; timestamp?: string; uid?: string; signature?: string; }
export function canonical(p: Params): string {
  const m = new Map<string, string>();
  if (p.mobile !== undefined) m.set('mobile', p.mobile);
  if (p.sendType !== undefined) m.set('sendType', p.sendType);
  if (p.biz !== undefined) m.set('biz', p.biz);
  if (p.nonce !== undefined) m.set('nonce', p.nonce);
  if (p.fdsOtp !== undefined) m.set('fdsOtp', p.fdsOtp);
  if (p.code !== undefined) m.set('code', p.code);
  if (p.smsKey !== undefined) m.set('smsKey', p.smsKey);
  if (p.deviceId !== undefined) m.set('deviceId', p.deviceId);
  if (p.timestamp !== undefined) m.set('timestamp', p.timestamp);
  if (p.uid !== undefined) m.set('uid', p.uid);
  return Array.from(m.keys()).sort().map((k: string) => k + '=' + m.get(k) + '&').join('');
}
export function validCredentials(token: string, device: string): boolean {
  return /^[1-9][0-9]{0,19}&[A-Za-z0-9._~+/=\-]{1,8192}$/.test(token) && /^[A-Za-z0-9_.:\-]{1,128}$/.test(device);
}
export class SmsCooldown {
  private until: number = 0;
  sent(now: number): void { this.until = now + 180000; }
  failed(): void { this.until = 0; }
  remaining(now: number): number { return Math.max(0, Math.ceil((this.until - now) / 1000)); }
}
export function normalizedBase64(value: string): string {
  if (value.length > 4194304) throw new Error('编码数据过大');
  const text = value.replace(/\s/g, '').replace(/-/g, '+').replace(/_/g, '/');
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(text)) throw new Error('编码数据无效');
  const raw = text.replace(/=+$/, '');
  if (raw.length % 4 === 1 || (text.includes('=') && text.length % 4 !== 0)) throw new Error('编码数据无效');
  return raw + '='.repeat((4 - raw.length % 4) % 4);
}
