/** 短信、用户主动提交的 Cookie 与已保存账号共用校验及原子切换流程。 */
import { MemberStore, uid } from './member-store.mjs';
import { UsageLedger } from './usage-ledger.mjs';
import { ListeningRewards } from './listening-rewards.mjs';
import type {
  MgReadPluginContext, PluginJsonObject, PluginDialogReply, PluginDialogSubmission, PluginDiscoveryFormDialogComponent,
} from '@mgread/source-api';
import { Account, LoginError, SessionExpired, type Captcha, type Credentials } from './account.mjs';
import { SmsCooldown, validCredentials } from './auth-policy.mjs';
import { captchaHtml } from './captcha.mjs';

const login: PluginDiscoveryFormDialogComponent = {
  type:'formDialog', id:'member-login', label:'短信登录', title:'登录喜马拉雅',
  description:'通过安全验证后发送短信。登录信息保存在本机，退出时删除。',
  fields:[
    {id:'phone', kind:'phone', label:'手机号', maxLength:19},
    {id:'code', kind:'code', label:'短信验证码', maxLength:8},
  ], requestLabel:'获取验证码', submitLabel:'登录',
};
const logout: PluginDiscoveryFormDialogComponent = {
  type:'formDialog', id:'member-logout', label:'退出登录', title:'退出喜马拉雅',
  description:'删除本机当前账号的登录凭据。其他已保存账号会保留。', fields:[], requestLabel:null, submitLabel:'退出登录',
};

const cookieLogin: PluginDiscoveryFormDialogComponent = {
  type:'formDialog',id:'member-cookie',label:'Cookie 登录',title:'用 Cookie 登录喜马拉雅',
  description:'仅粘贴本人账号的 1&_token 和 1&_device 两项，用分号分隔。校验成功后在本机保存账号和设备信息，原始 Cookie 不保存。',
  fields:[{id:'cookie',kind:'password',label:'账号 Cookie',maxLength:1024}],requestLabel:null,submitLabel:'验证并登录',
};

function cookieCredentials(value: string): Credentials {
  const tokens = [...value.matchAll(/(?:^|[;\s])1&_token=([^;\s]+)/g)];
  const devices = [...value.matchAll(/(?:^|[;\s])1&_device=android&([^&;\s]+)&/g)];
  const token = tokens[0]?.[1], device = devices[0]?.[1];
  if (tokens.length!==1 || devices.length!==1 || !token || !device || !validCredentials(token,device)) {
    throw new LoginError('请检查 Cookie 中的账号和设备信息，且只粘贴一个账号。');
  }
  return {token,device};
}

function confirm(id:string,label:string,description:string,submitLabel:string) {
  return {type:'formDialog',id,label,title:label,description,fields:[],requestLabel:null,submitLabel};
}

const retry = confirm('member-retry','重新读取账号','本机账号暂时无法读取，已保留登录记录。请稍后重试。','重试');
const reset = confirm('member-reset','清理损坏的账号记录',
  '清理后将删除本机保存的全部喜马拉雅登录凭据。请先确认文件无法恢复。','删除记录');

export class Member {
  #store: MemberStore;
  #challenge: Account | undefined;
  #revision = 0;
  #cooldown = new SmsCooldown();
  #busy = false;
  readonly usage: UsageLedger;
  readonly rewards: ListeningRewards;
  constructor(readonly ctx: MgReadPluginContext) {
    this.#store = new MemberStore(ctx.dataDir);
    this.usage = new UsageLedger(ctx,c=>this.matches(c));
    this.rewards = new ListeningRewards(ctx,this.usage);
  }

  async foreground(signal:AbortSignal) {
    const current=await this.current();
    if(!current || !this.ctx.dialog?.accountForeground || this.#busy || signal.aborted) return;
    await this.rewards.foreground([current,...this.#store.saved],c=>
      this.matches(current) && (c===current || this.#store.saved.some(saved=>saved===c)),signal);
  }

  async current() { return this.ctx.dialog ? this.#store.current() : undefined; }
  get retryForm() { return this.#store.unavailable ? retry : undefined; }
  matches(c: Credentials | undefined) { return this.#store.matches(c); }
  private cookieForm() {
    return {...cookieLogin,fields:cookieLogin.fields.map(field=>({...field,maxLength:this.ctx.dialog?.maxPasswordLength ?? 1024}))};
  }
  async expire(c: Credentials) {
    if (!this.matches(c)) return;
    this.usage.discardOffer();
    await this.#store.logout(c,true).catch(()=>{ this.#store.readError = true; });
  }

  async management(): Promise<PluginJsonObject> {
    const current = await this.current();
    const children:PluginJsonObject[]=[];
    let subtitle:string|null=null;
    if (this.retryForm) children.push(this.retryForm);
    else if (this.#store.readError) children.push(reset);
    else if(this.ctx.dialog) {
      const saved=this.#store.saved;
      subtitle=saved.length ? '添加、切换或移除账号' : current ? '添加账号或退出登录' : '短信或 Cookie 登录';
      children.push(current ? {...login,label:'用短信添加账号'} : login,
        current ? {...this.cookieForm(),label:'用 Cookie 添加账号'} : this.cookieForm());
      for (const [i,account] of saved.entries()) {
        const name = '账号 ' + (i+1) + ' · 尾号 ' + uid(account).slice(-4);
        children.push(confirm('member-switch-'+account.ref,'切换到'+name,'验证成功后切换。当前账号的登录信息会保留。','切换'),
          confirm('member-remove-'+account.ref,'移除'+name,'仅删除该账号在本机的登录信息。','移除'));
      }
      if(current) children.push({...logout,label:'退出当前账号'});
    }
    return {type:'section',id:'account-list',title:'账号管理',icon:'system',subtitle,children};
  }

  async discovery(): Promise<PluginJsonObject[]> {
    if (!this.ctx.dialog) return [];
    const current=await this.current();
    const entry={type:'categoryCollection',id:'account-management',layout:'chips',
      categories:[{id:'accounts',title:current?'会员中心':'已保存的账号',target:'member-accounts',icon:'star',count:null,url:null}]};
    if(current) return [entry];
    if(this.retryForm) return [this.retryForm];
    if(this.#store.readError) return [reset];
    const children:PluginJsonObject[]=[login,this.cookieForm()];
    if(this.#store.saved.length) children.push(entry);
    return [{type:'section',id:'account-sign-in',title:'登录喜马拉雅',icon:'star',
      subtitle:this.#store.expired ? '登录已失效，请重新登录。' : null,children}];
  }

  async components(): Promise<PluginJsonObject[]> {
    if (!this.ctx.dialog) return [];
    const c = await this.current();
    if (this.retryForm) return [this.retryForm];
    if (c) {
      const suffix=uid(c).slice(-4);
      return [{
        type:'profileCard', id:'member', name:'喜马拉雅账号',
        badge:'已登录', avatarUrl:null, subtitle:'账号尾号 '+suffix, details:[{label:'账号尾号',value:suffix}],
      }, logout];
    }
    if (this.#store.readError) return [reset];
    return [this.#store.expired ? {...login,title:'重新登录喜马拉雅',description:'登录已失效。'+login.description} : login];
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
      if (!this.ctx.dialog) return reply('error','请更新应用后重试。');
      if (this.retryForm) return reply('error',this.retryForm.description);
      if (id === retry.id && action === 'submit') return reply('done','已重新读取本机账号。');
      if (this.#store.readError && id !== reset.id) return reply('error','本机账号记录损坏，请先清理后重新登录。');
      if (id !== login.id) {
        if (action !== 'submit') return reply('error','操作无效。');
        if (id.startsWith('listen-')) {
          if (!current) return reply('error','请先登录。');
          try {
            const message=await this.rewards.submit(id,current,()=>revision===this.#revision && this.matches(current));
            return reply('done',message);
          } catch(error) {
            if (error instanceof LoginError) return reply('error',error.message);
            if (error instanceof SessionExpired) {
              await this.expire(current);
              return reply('error',error.message);
            }
            if (await this.rewards.paused(current)) return reply('error','领取已暂停，请先在官方 App 核对余额，刷新后可恢复领取。');
            return reply('error','听时操作未完成，请先核对余额和扣时记录。');
          }
        }
        this.#challenge?.cancel();
        this.#challenge = undefined;
        if (id === 'member-reset') {
          await this.#store.clearDamaged();
          return reply('done','已清理账号记录');
        }
        if (id === logout.id) {
          if (current) await this.#store.logout(current);
          this.usage.discardOffer();
          return {...reply('done','已退出喜马拉雅'),accountChanged:true};
        }
        const saved = this.#store.saved.find(a=>id==='member-switch-'+a.ref || id==='member-remove-'+a.ref);
        if (saved && id.startsWith('member-remove-')) {
          await this.#store.remove(saved.ref);
          return reply('done','已移除保存的账号');
        }
        const c = id===cookieLogin.id ? cookieCredentials(values.cookie?.trim() ?? '') : saved;
        if (!c) return reply('error','该账号不可用，请刷新列表。');
        try { await new Account(this.ctx,this.#cooldown).quota(c); }
        catch (error) {
          return reply('error',error instanceof SessionExpired ? '账号授权已失效，请重新登录。' : '账号校验失败，请检查登录信息和网络。');
        }
        await this.#store.activate(c,()=>revision===this.#revision);
        this.usage.discardOffer();
        return {...reply('done',saved ? '已切换账号' : '已登录喜马拉雅'),accountChanged:true};
      }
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
      await this.#store.activate(c,()=>pending===this.#challenge);
      this.usage.discardOffer();
      this.cancel();
      return {...reply('done','已登录喜马拉雅'),accountChanged:true};
    } catch (error) {
      return reply('error',error instanceof LoginError ? error.message : '操作失败，请检查网络和本机存储后重试。',this.#cooldown.remaining(Date.now()));
    } finally { this.#busy = false; }
  }
}
