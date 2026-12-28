/** 由原包 Account.ets 的短信登录流程迁移。挑战仅在本次对话中有效。 */
import { constants, createHash, createDecipheriv, createPublicKey, publicEncrypt, randomUUID } from 'node:crypto';
import type { MgReadPluginContext } from '@mgread/source-api';
import { canonical, validCredentials, SmsCooldown, normalizedBase64, type Params } from './auth-policy.mjs';

export interface Credentials { token: string; device: string; }
export const listenAgent = 'ting_3.4.10.3(Android,30)';
export interface ListenQuota { newDevice: boolean; remaining: number; }
export interface Captcha { captcha_id: string; lot_number: string; pass_token: string; gen_time: string | number; captcha_output: string; }
interface Reply { ret?: number | string; nonce?: string; bizKey?: string; smsKey?: string; uid?: number | string; token?: string; data?: ReplyData; }
interface ReplyData { newDevice?: string; availableListenDuration?: string; uid?: number | string; token?: string; }

const PUBLIC_KEY = 'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCVhaR3Or7suUlwHUl2Ly36uVmboZ3+HhovogDjLgRE9CbaUokS2eqGaVFfbxAUxFThNDuXq/fBD+SdUgppmcZrIw4HMMP4AtE2qJJQH/KxPWmbXH7Lv+9CisNtPYOlvWJ/GHRqf9x3TBKjjeJ2CjuVxlPBDX63+Ecil2JR9klVawIDAQAB';
const SALT = 'MOBILE-V1-PRODUCT-7D74899B338B4F348E2383970CC09991E8E8D8F2BC744EF0BEE94D76D718C089';

function digest(alg: string, value: string) {
  return createHash(alg).update(value).digest('hex');
}

export function sessionHeader(c: Credentials) {
  if (!validCredentials(c.token, c.device)) throw new Error('登录信息格式无效');
  return '1&_token=' + c.token + '; 1&_device=android&' + c.device + '&3.4.10; channel=and-f5; impl=com.ximalaya.ting.lite; appid=1463';
}

export class SessionExpired extends Error {
  constructor() { super('账号授权已失效，请在发现页重新登录。'); }
}

/** 仅用本地文案、HTTP 状态和有界数字错误码构建界面提示。 */
export class LoginError extends Error {}

class RequestFailure extends Error {
  constructor(detail: string, readonly rejected = false) { super(detail); }
}

function requestFailure(error: unknown) {
  // Runtime 包装了网络异常。只检查错误类别，不能把请求地址、原始异常或响应体带到界面。
  for (let i = 0; i < 4 && error instanceof Error; i++, error = error.cause) {
    if (error.name === 'TimeoutError' || error.name === 'AbortError') return new RequestFailure('请求超时或已取消');
  }
  return new RequestFailure('网络请求未完成');
}

function failureAt(stage: string, error: unknown) {
  const detail = error instanceof RequestFailure ? error.message : '请求未完成';
  return new LoginError(stage + '失败 · ' + detail);
}

/** 所有带登录态的 HTTP 请求在此限定站点并禁止重定向，不向媒体代理传递账号。 */
export async function accountFetch(ctx: MgReadPluginContext, url: string, init: RequestInit, c?: Credentials) {
  const host = new URL(url).origin;
  const rewards = /^https:\/\/m\.ximalaya\.com\/lite-earn\/ting\/welfare\/rewardDuration\/ts-\d+$/u.test(url) && init.method === 'POST';
  if (c ? !rewards && !['https://mobile.ximalaya.com','https://mpaywsa.ximalaya.com'].includes(host)
        : host !== 'https://passport.ximalaya.com') throw new Error('账号请求地址无效');
  const headers = new Headers(init.headers);
  if (c) headers.set('Cookie', sessionHeader(c));
  const limit = AbortSignal.timeout(25000);
  const signal = init.signal ? AbortSignal.any([limit,init.signal]) : limit;
  const response = await ctx.http.fetch(url, { ...init, sensitive:true, headers, redirect:'error', signal });
  if (c && response.status === 401) throw new SessionExpired();
  return response;
}

export class Account {
  constructor(private readonly ctx: MgReadPluginContext, private readonly cooldown: SmsCooldown) {}
  private device: string = '';
  private encryptedPhone: string = '';
  private challengePhone: string = '';
  private expires: number = 0;
  private busy: boolean = false;
  private attempts: number = 0;
  private smsKey: string = '';
  private pendingCredentials: Credentials | undefined;

  private cancelled = false;
  private timer: ReturnType<typeof setTimeout> | undefined;

  cancel() { this.cancelled = true; this.clear(); }
  private check() { if (this.cancelled) throw new Error('操作已取消'); }
  private clear(): void {
    clearTimeout(this.timer);
    this.encryptedPhone = this.challengePhone = this.device = this.smsKey = '';
    this.expires = this.attempts = 0;
    this.pendingCredentials = undefined;
  }
  phoneChanged(phone: string) {
    if (this.challengePhone && phone !== this.challengePhone) this.clear();
  }
  private armExpiry() {
    clearTimeout(this.timer);
    this.expires = Date.now() + 600000;
    this.timer = setTimeout(() => this.clear(), 600000);
    this.timer.unref?.();
  }

  private requireChallenge(): void {
    this.check();
    if (Date.now() >= this.expires) throw new LoginError('验证码已过期，请重新发送');
  }
  seconds(): number { return this.cooldown.remaining(Date.now()); }
  private async request(url: string, data?: Params, device = '', credentials?: Credentials): Promise<Reply> {
    this.check();
    // 保留原包 Account.ets 的两套移动端请求头。取 nonce、发短信、验码和快捷登录共用本次设备标识。
    const headers: Record<string,string> = {
      'Content-Type':'application/json', Accept:'application/json, text/plain, */*',
      Cookie2:'$version=1', 'User-Agent':credentials ? listenAgent : 'ting_9.5.1(M2102J2SC,Android31)',
    };
    if (device) {
      headers.Cookie = '1&_device=android&' + device + '&9.5.1;channel=and-d10;impl=com.ximalaya.ting.android;' +
        'qimei36=;osversion=31;device_model=M2102J2SC;XIM=;net-mode=WIFI;manufacturer=Xiaomi;';
    }
    let response: Response;
    try {
      response = await accountFetch(this.ctx, url, {
        headers, ...(data ? {method:'POST', body:JSON.stringify(data)} : {method:'GET'}),
      }, credentials);
    } catch (error) {
      if (error instanceof SessionExpired) throw error;
      throw requestFailure(error);
    }
    const v: Reply | null = await response.json().catch(() => null);
    this.check();
    const ret = v?.ret;
    if (credentials && String(ret) === '401') throw new SessionExpired();
    const code = (typeof ret === 'number' || typeof ret === 'string') && /^-?[0-9]{1,9}$/.test(String(ret))
      ? String(ret) : null;
    if (response.status !== 200) {
      const hint = response.status === 429 ? '，请求频繁，请稍后重试' : '';
      throw new RequestFailure('HTTP ' + response.status + (code && code !== '0' ? '，错误码 ' + code : '') + hint);
    }
    if (!v || typeof v !== 'object' || Array.isArray(v)) throw new RequestFailure('响应格式异常');
    if (ret !== undefined && code !== '0') {
      throw new RequestFailure('服务拒绝请求（错误码 ' + (code ?? '未知') + '）', true);
    }
    return v;
  }
  private async nonce(device: string): Promise<string> {
    const r = await this.request('https://passport.ximalaya.com/mobile/nonce/' + Date.now(), undefined, device);
    if (typeof r.nonce !== 'string' || !r.nonce || r.nonce.length > 1024) throw new RequestFailure('响应缺少有效的登录参数');
    return r.nonce;
  }
  private async post(path: string, p: Params, device: string): Promise<Reply> {
    p.signature = digest('SHA1', canonical(p).toUpperCase() + SALT);
    const r = await this.request('https://passport.ximalaya.com/' + path, p, device);
    if (r.ret === undefined) throw new RequestFailure('响应缺少结果码');
    return r;
  }
  private encryptPhone(phone: string) {
    return publicEncrypt({ key:createPublicKey({key:Buffer.from(PUBLIC_KEY,'base64'), format:'der', type:'spki'}),
      padding:constants.RSA_PKCS1_PADDING },Buffer.from(phone)).toString('base64');
  }
  async send(phone: string, cap: Captcha): Promise<void> {
    // 保留网页返回的时间字段类型，签名和请求体共用同一份验证结果。
    const validField = (v: unknown) => typeof v === 'string' && /^[\x21-\x7e]{1,8192}$/.test(v);
    const validTime = typeof cap.gen_time === 'number'
      ? Number.isSafeInteger(cap.gen_time) && cap.gen_time > 0 : validField(cap.gen_time);
    if (this.busy || this.seconds() > 0 || !/^\+?[0-9]{6,18}$/.test(phone) || cap.captcha_id !== '3723312ce42a04b5c0b40e605a882037' ||
      !validTime || ![cap.lot_number, cap.pass_token, cap.captcha_output].every(validField)) throw new LoginError('请检查手机号和验证状态');
    this.busy = true;
    let stage = '手机号加密';
    try {
      this.clear();
      this.device = randomUUID();
      this.encryptedPhone = this.encryptPhone(phone);
      stage = '获取登录参数';
      const nonce = await this.nonce(this.device);
      stage = '短信发送';
      await this.post('mobile/sms/v3/send', { mobile:this.encryptedPhone, sendType:'1', biz:'1', nonce:nonce, fdsOtp:JSON.stringify(cap) } as Params, this.device);
      this.cooldown.sent(Date.now());
      this.challengePhone = phone;
      this.armExpiry();
    } catch (error) {
      this.cooldown.failed();
      this.clear();
      throw failureAt(stage, error);
    } finally { this.busy = false; }
  }
  async verify(code: string, phone: string): Promise<Credentials> {
    if (this.busy) throw new LoginError('登录处理中');
    if (!this.challengePhone || this.challengePhone !== phone.trim()) throw new LoginError('请为当前手机号发送验证码');
    if (Date.now() >= this.expires) { this.clear(); throw new LoginError('验证码已过期，请重新发送'); }
    if (!/^[0-9]{4,8}$/.test(code)) throw new LoginError('请输入 4 至 8 位验证码');
    this.busy = true;
    let stage = '短信验证';
    try {
      if (!this.pendingCredentials && !this.smsKey) {
        if (this.attempts >= 5) throw new Error('请重新发送验证码');
        const nonce = await this.nonce(this.device);
        this.requireChallenge();
        this.attempts++;
        const r = await this.post('mobile/sms/v2/verify', { mobile:this.encryptedPhone, code:code, nonce:nonce } as Params, this.device);
        this.requireChallenge();
        this.smsKey = r.bizKey || r.smsKey || '';
        if (typeof this.smsKey !== 'string' || !this.smsKey || this.smsKey.length > 8192) {
          this.smsKey = ''; throw new RequestFailure('响应缺少有效的短信验证结果');
        }
      }
      stage = '快捷登录';
      if (!this.pendingCredentials) {
        this.requireChallenge();
        const n = await this.nonce(this.device);
        this.requireChallenge();
        const login = await this.post('mobile/login/quick/v2', { mobile:this.encryptedPhone, smsKey:this.smsKey, nonce:n } as Params, this.device);
        this.requireChallenge();
        const uid = login.uid || login.data?.uid;
        const token = login.token || login.data?.token;
        if (typeof token !== 'string' || !token || (typeof uid !== 'string' && !Number.isSafeInteger(uid)) ||
            (login.data?.uid != null && String(login.data.uid) !== String(uid))) {
          throw new RequestFailure('响应缺少有效的账号信息');
        }
        const c: Credentials = { token:String(uid) + '&' + String(token), device:this.device };
        if (!validCredentials(c.token,c.device)) throw new RequestFailure('返回的登录信息格式异常');
        // 快捷登录已完成。销毁短信材料，单独保留十分钟供同一弹窗重试校验和落盘。
        this.encryptedPhone = this.device = this.smsKey = '';
        this.pendingCredentials = c;
        this.armExpiry();
      }
      stage = '账号校验';
      const c = this.pendingCredentials;
      await this.quota(c);
      this.requireChallenge();
      return c;
    } catch (e) {
      if (e instanceof SessionExpired) { this.clear(); throw new LoginError('账号校验失败 · 登录已失效，请重新获取验证码'); }
      if (e instanceof LoginError) { this.clear(); throw e; }
      if (stage === '短信验证' && this.attempts >= 5 && !this.smsKey) {
        this.clear(); throw new LoginError('验证码尝试次数已用完，请重新发送');
      }
      if (stage === '快捷登录' && e instanceof RequestFailure && e.rejected) this.smsKey = '';
      if (this.pendingCredentials) throw new LoginError(failureAt(stage, e).message + '。可直接重试登录。');
      throw failureAt(stage, e);
    } finally { this.busy = false; }
  }

  /** 默认只查余额。只有已确认的播放台账可传入整秒数。 */
  async quota(c: Credentials, seconds=0, knownNewDevice=false): Promise<ListenQuota> {
    if (!Number.isInteger(seconds) || seconds < 0 || seconds > 2147483647) throw new RequestFailure('听时请求无效');
    const uid = c.token.split('&')[0]!;
    const p = { deviceId:c.device, timestamp:String(Date.now()), uid };
    const fields = [ 'deviceId=' + c.device, 'timestamp=' + p.timestamp, 'uid=' + uid ];
    if (seconds > 0) fields.push('duration=' + seconds);
    const canonical = fields.sort().join('&') + '&';
    const signature = digest('MD5', (canonical + 'q35435432sadks2i3546p2ndkcaqiwurhqfebt4kn').toLowerCase());
    const body = {deviceId:c.device,timestamp:p.timestamp,signature,...(seconds ? {duration:String(seconds)} : {})};
    const r = await this.request('https://mobile.ximalaya.com/lite-mobile/audi/func/v1/'+(seconds ? 'report':'config'),body,'',c);
    let newDevice = knownNewDevice;
    if (!seconds) {
      if (!r.data?.newDevice) throw new RequestFailure('响应缺少设备状态');
      const flag = this.decodeQuota(r.data.newDevice);
      if (!['true','false'].includes(flag)) throw new RequestFailure('设备状态异常');
      newDevice = flag === 'true';
    } else if (String(r.ret) !== '0') throw new RequestFailure('听时结算响应缺少结果码');
    if (!r.data?.availableListenDuration) {
      if (newDevice) return { newDevice:true, remaining:0 };
      throw new RequestFailure('响应缺少听时余额');
    }
    const remaining = this.decodeQuota(r.data.availableListenDuration);
    if (!/^[0-9]+$/.test(remaining) || !Number.isSafeInteger(Number(remaining))) throw new RequestFailure('听时余额无效');
    return { newDevice:newDevice, remaining:Number(remaining) };
  }
  private decodeQuota(value: string) {
    const cipher = createDecipheriv('aes-128-ecb',Buffer.from('jkq1hsksjxg4mf2y'),null);
    let decoded: string;
    try {
      decoded = Buffer.concat([cipher.update(Buffer.from(normalizedBase64(value),'base64')),cipher.final()]).toString('utf8');
    } catch { throw new RequestFailure('账号校验数据格式异常'); }
    const split = decoded.lastIndexOf('|');
    const timestamp = Number(decoded.substring(split + 1));
    if (split < 0 || !Number.isSafeInteger(timestamp)) throw new RequestFailure('账号校验时间无效');
    if (Math.abs(Date.now() - timestamp) >= 180000) throw new RequestFailure('校验时间超出 3 分钟，请检查系统时间');
    return decoded.substring(0, split);
  }
}
