/** 一次激活只持有一个账号。仅在首次使用时读盘，切换和撤销使在途的旧请求失效。 */
import { readFile, rename, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import type {
  MgReadPluginContext, PluginJsonObject, PluginDialogReply, PluginDialogSubmission, PluginDiscoveryFormDialogComponent,
} from '@mgread/source-api';
import { Account, LoginError, type Captcha, type Credentials } from './account.mjs';
import { SmsCooldown, validCredentials } from './auth-policy.mjs';
import { captchaHtml } from './captcha.mjs';

const login: PluginDiscoveryFormDialogComponent = {
  type:'formDialog', id:'member-login', label:'会员登录', title:'登录喜马拉雅',
  description:'使用喜马拉雅账号登录。安全验证通过后将发送短信。登录凭据保存在本机插件数据目录，退出时删除。',
  fields:[
    {id:'phone', kind:'phone', label:'手机号', maxLength:19},
    {id:'code', kind:'code', label:'短信验证码', maxLength:8},
  ], requestLabel:'获取验证码', submitLabel:'登录',
};
const logout: PluginDiscoveryFormDialogComponent = {
  type:'formDialog', id:'member-logout', label:'退出登录', title:'退出喜马拉雅',
  description:'清除本机的登录凭据，之后只能收听公开单集。', fields:[], requestLabel:null, submitLabel:'退出登录',
};

const retry = {
  type:'formDialog', id:'member-retry', label:'重新读取账号', title:'重新读取账号',
  description:'本机账号暂时无法读取，已保留登录记录。请稍后重试。', fields:[], requestLabel:null, submitLabel:'重试',
} satisfies PluginDiscoveryFormDialogComponent;

export class Member {
  #session: Credentials | undefined;
  #restoring: Promise<void> | undefined;
  #unavailable = false;
  #challenge: Account | undefined;
  #revision = 0;
  #cooldown = new SmsCooldown();
  #busy = false;
  #expired = false;
  #readError = false;
  #writing = Promise.resolve();
  constructor(readonly ctx: MgReadPluginContext) {}

  get file() { return join(this.ctx.dataDir, 'member.json'); }

  get retryForm() { return this.#unavailable ? retry : undefined; }

  async #restore() {
    let raw: string;
    try {
      raw = await readFile(this.file, 'utf8');
    } catch (error) {
      // 文件暂时被占用时保留原记录，下次查询重新读取。只有读到内容后才能判断格式损坏。
      this.#unavailable = (error as NodeJS.ErrnoException)?.code !== 'ENOENT';
      if (this.#unavailable) this.#restoring = undefined;
      return;
    }
    this.#unavailable = false;
    try {
      const stored = JSON.parse(raw);
      if (typeof stored?.token !== 'string' || typeof stored?.device !== 'string' ||
          !validCredentials(stored.token, stored.device)) throw new Error();
      this.#session = Object.freeze({token:stored.token,device:stored.device});
    } catch { this.#readError = true; }
  }

  async current() {
    if (!this.ctx.dialog) return undefined;
    await (this.#restoring ??= this.#restore());
    return this.#session;
  }

  matches(session: Credentials | undefined) { return this.#session === session; }

  #write(work:()=>Promise<void>) {
    const task = this.#writing.then(work);
    this.#writing = task.catch(()=>{});
    return task;
  }

  async expire(session: Credentials) {
    if (!this.matches(session)) return;
    this.#expired = true;
    this.#session = undefined;
    await this.#write(async()=>{
      if (!this.#session) await rm(this.file,{force:true});
    }).catch(()=>{ this.#readError = true; });
  }

  async components(): Promise<PluginJsonObject[]> {
    if (!this.ctx.dialog) return [];
    const c = await this.current();
    if (this.retryForm) return [this.retryForm];
    if (c) return [{
      type:'profileCard', id:'member', name:'喜马拉雅账号 · 尾号 ' + c.token.split('&')[0]!.slice(-4),
      badge:'已登录', avatarUrl:null, subtitle:'会员及已购内容以每集实际授权为准。', details:[],
    }, logout];
    const message = this.#readError ? '本机登录凭据无法读取，请重新登录。' :
      this.#expired ? '登录已失效，请重新登录。' : '';
    return message ? [{ type:'text', id:'member-notice', text:message }, login] : [login];
  }

  cancel() {
    this.#revision++;
    this.#challenge?.cancel();
    this.#challenge = undefined;
  }

  async act(input: PluginDialogSubmission): Promise<PluginDialogReply> {
    const { id, action, values } = input;
    const reply = (state:PluginDialogReply['state'],message:string,retryAfterSeconds=0) =>
      ({state,message,retryAfterSeconds});
    if (action === 'cancel') {
      this.cancel();
      return reply('done','已取消');
    }
    if (this.#busy) return reply('error','请等待上次操作结束。');
    this.#busy = true;
    try {
      const revision = this.#revision;
      const current = await this.current();
      if (revision !== this.#revision) return reply('done','已取消');
      if (this.retryForm) return reply('error',this.retryForm.description);
      if (id === retry.id && action === 'submit') return reply('done','已重新读取本机账号。');
      if (id === logout.id && action === 'submit') {
        this.cancel();
        await this.#write(async()=>{ await rm(this.file,{force:true}); this.#session = undefined; });
        this.#expired = this.#readError = false;
        return reply('done','已退出喜马拉雅');
      }
      if (id !== login.id || !this.ctx.dialog) return reply('error','请更新应用后重试。');
      if (current) return reply('done','已登录喜马拉雅');
      const phone = values.phone?.trim() ?? '';
      this.#challenge?.phoneChanged(phone);
      if (!/^\+?[0-9]{6,18}$/u.test(phone)) return reply('error','请检查手机号。');
      const pending = this.#challenge ??= new Account(this.ctx, this.#cooldown);
      if (action === 'request') {
        const wait = pending.seconds();
        if (wait > 0) return reply('error','请稍后再获取验证码。',wait);
        let result;
        try {
          result = await this.ctx.dialog.openWebView({ title:'喜马拉雅安全验证',html:captchaHtml,timeoutMs:120000 });
        } catch { return reply('error','安全验证加载失败或已超时，请重试。'); }
        if (!result || pending !== this.#challenge) return reply('stay','已取消安全验证。');
        const {captcha_id,lot_number,pass_token,gen_time,captcha_output} = result;
        await pending.send(phone,{captcha_id,lot_number,pass_token,gen_time,captcha_output} as Captcha);
        return reply('stay','验证码已发送，请在 10 分钟内输入。',pending.seconds());
      }
      if (action !== 'submit') return reply('error','操作无效。');
      const c = await pending.verify(values.code?.trim() ?? '',phone);
      await this.#write(async()=>{
        if (pending !== this.#challenge) throw new Error();
        const tmp = this.file + '.' + randomUUID();
        try {
          await writeFile(tmp, JSON.stringify(c), {mode:0o600,flag:'wx'});
          if (pending !== this.#challenge) throw new Error();
          await rename(tmp,this.file);
          if (pending !== this.#challenge) { await rm(this.file,{force:true}); throw new Error(); }
          this.#session = Object.freeze(c);
          this.#readError = this.#expired = false;
        } catch {
          if (pending !== this.#challenge) throw new LoginError('已取消登录。');
          throw new LoginError('账号校验已通过，保存登录信息失败。请检查本机存储后直接重试登录。');
        } finally { await rm(tmp,{force:true}).catch(()=>{}); }
      });
      this.cancel();
      return reply('done','已登录喜马拉雅');
    } catch (error) {
      return reply('error',error instanceof LoginError ? error.message : '操作失败，请检查网络和本机存储后重试。',this.#cooldown.remaining(Date.now()));
    } finally { this.#busy = false; }
  }
}
