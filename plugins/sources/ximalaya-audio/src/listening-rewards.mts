/** 原包 ListeningRewards 的前台检查和一次领取。只有经用户开启的前台回调会遍历已保存账号。 */
import { createHash, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { MgReadPluginContext, PluginJsonObject } from '@mgread/source-api';
import { accountFetch, listenAgent, LoginError, type Credentials, type ListenQuota } from './account.mjs';
import { AudioCrypto } from './audio-crypto.mjs';
import { atomicSave, uid } from './member-store.mjs';
import type { UsageLedger } from './usage-ledger.mjs';

// 开关行展示首行，开启前的确认框和收听说明展示完整规则。
const automaticSummary='每 5 分钟检查，低于 2 小时尝试补至 4 小时';
const automaticRule=automaticSummary+'\n仅在前台对所有已保存账号生效。领取结果不明时，暂停该账号的领取。';

export function quotaLabel(seconds:number) {
  const hours=Math.floor(seconds/3600), minutes=Math.floor(seconds%3600/60), rest=seconds%60;
  const parts=[];
  if(hours) parts.push(hours+' 小时');
  if(minutes) parts.push(minutes+(rest ? ' 分' : ' 分钟'));
  if(rest || !parts.length) parts.push(rest+' 秒');
  return parts.join(' ');
}

async function flag(file:string, damaged:boolean) {
  try {
    const value:unknown=JSON.parse(await readFile(file,'utf8'));
    return typeof value==='boolean' ? value : damaged;
  } catch(error) {
    return (error as NodeJS.ErrnoException)?.code==='ENOENT' ? false : damaged;
  }
}

export class ListeningRewards {
  readonly #settings:string;
  readonly #bindings=new WeakMap<Credentials,string>();
  #busy=false;
  #generation=0;
  #lastCheck:number|undefined;
  constructor(private readonly ctx:MgReadPluginContext,private readonly ledger:UsageLedger) {
    this.#settings=join(ctx.dataDir,'listen-automatic.json');
  }

  #file(c:Credentials) {
    const key=createHash('sha256').update(uid(c)).digest('hex');
    return join(this.ctx.dataDir,'listen-claim-'+key+'.json');
  }
  automatic() { return flag(this.#settings,false); }
  paused(c:Credentials) { return flag(this.#file(c),true); }

  async actions(c:Credentials) {
    const ref=this.#bindings.get(c) ?? randomUUID();
    this.#bindings.set(c,ref);
    const button=(id:string,label:string,description:string,submitLabel:string) =>
      ({type:'formDialog',id:'listen-'+id+'-'+ref,label,title:label,description,fields:[],requestLabel:null,submitLabel});
    const query={...button('query','查询余额','查询当前账号的听时余额。','查询'),direct:true};
    const paused=await this.paused(c);
    const items:PluginJsonObject[]=[paused
      ? button('resume','核对后恢复领取','请确认已在喜马拉雅 App 核对上次领取结果和余额。恢复后不会重发上次请求。','已核对，恢复领取')
      : button('claim','领取听时','为当前账号领取一次听时？','领取一次')];
    if (this.ctx.dialog?.accountForeground) {
      const on=await this.automatic();
      items.push({...button(on?'off':'on','自动领取听时',on?automaticSummary:automaticRule,on?'关闭':'开启'),
        title:on?'关闭自动领取听时':'开启自动领取听时',toggleValue:on,...(on?{direct:true}:{})});
    }
    const explanation=this.ctx.dialog?.accountForeground ? '自动领取听时\n'+automaticRule : '更新 MgRead 后可开启自动领取。';
    return {query,paused,items,explanation};
  }

  async submit(id:string,c:Credentials,allowed:()=>boolean) {
    const ref=this.#bindings.get(c);
    const stale=new LoginError('当前账号或设置已变化，请刷新后重试。');
    if(!ref || !allowed()) throw stale;
    if(id==='listen-query-'+ref) {
      const q=await this.ledger.balance(c);
      if(!allowed()) throw stale;
      return '听时余额 '+quotaLabel(q.remaining);
    }
    if(id==='listen-resume-'+ref) {
      await this.resume(c);
      return '已恢复领取。';
    }
    if(id==='listen-claim-'+ref) {
      const q=await this.once(c,allowed);
      if(!q || !allowed()) throw stale;
      return '领取成功，听时余额 '+quotaLabel(q.remaining);
    }
    const on=await this.automatic();
    if(!this.ctx.dialog?.accountForeground || id!=='listen-'+(on?'off':'on')+'-'+ref || !allowed()) throw stale;
    await this.setAutomatic(!on);
    return on?'已关闭自动领取听时。':'已开启自动领取听时。';
  }

  async setAutomatic(enabled:boolean) {
    this.#generation++;
    await atomicSave(this.#settings,enabled);
    this.#lastCheck=undefined;
  }

  async resume(c:Credentials) {
    if (this.#busy) throw new LoginError('正在检查听时，请稍后再试。');
    await atomicSave(this.#file(c),false);
  }

  async once(c:Credentials,allowed:()=>boolean) {
    if (this.#busy) throw new LoginError('正在检查听时，请稍后再试。');
    this.#busy=true;
    try { return await this.#claim(c,allowed); }
    finally { this.#busy=false; }
  }

  async #claim(c:Credentials,allowed:()=>boolean,signal?:AbortSignal) {
    return this.ledger.credit(c,async()=>{
      if (!allowed()) return;
      if (await this.paused(c)) throw new LoginError('领取已暂停，请先核对官方余额。');
      if (signal && (await this.ledger.balance(c)).remaining>=14400) return;
      const id=uid(c);
      if (!/^[1-9][0-9]{0,19}$/u.test(id) || !allowed()) return;
      const requestId=randomUUID(), ts=Date.now();
      const signature=createHash('md5').update(requestId+'&'+id+'&'+ts+'&0ab3443b71834b33be675af744d76ef0aaa74cd2b60c4b67').digest('hex');
      const ticket=await new AudioCrypto().ticket(c,'b=lite&s=lite_time_reward&u='+id);
      if (!allowed()) return;
      // 先持久化未决状态。请求超时、被取消、响应异常或余额查询失败时均不自动重发。
      const file=this.#file(c);
      await atomicSave(file,true);
      if (!allowed()) { await atomicSave(file,false); return; }
      const response=await accountFetch(this.ctx,'https://m.ximalaya.com/lite-earn/ting/welfare/rewardDuration/ts-'+ts,{
        method:'POST',headers:{'Content-Type':'application/json','User-Agent':listenAgent},
        body:'{"requestId":'+JSON.stringify(requestId)+',"uid":'+id+',"ts":'+ts+
          ',"signature":'+JSON.stringify(signature)+',"ticket":'+JSON.stringify(ticket)+'}',
        ...(signal ? {signal} : {}),
      },c);
      if (response.status!==200 || (await response.json())?.data?.success!==true) {
        throw new LoginError('领取结果待核对，请先查看官方余额。');
      }
      const quota=await this.ledger.balance(c);
      await atomicSave(file,false);
      return quota;
    });
  }

  async foreground(accounts:Credentials[],saved:(c:Credentials)=>boolean,signal:AbortSignal) {
    const generation=this.#generation;
    const allowed=()=>!signal.aborted && generation===this.#generation;
    if (!await this.automatic() || this.#busy || !allowed()) return;
    const now=Date.now();
    if (this.#lastCheck!==undefined && now>=this.#lastCheck && now-this.#lastCheck<300000) return;
    this.#lastCheck=now;
    this.#busy=true;
    try {
      for (const c of accounts) {
        if (!allowed()) break;
        const valid=()=>allowed() && saved(c);
        try {
          if (!valid() || await this.paused(c)) continue;
          let quota=await this.ledger.balance(c);
          if (quota.remaining>=7200) continue;
          for(let i=0;i<64 && valid() && quota.remaining<14400;i++) {
            const next=await this.#claim(c,valid,signal);
            if (!next || next.remaining<=quota.remaining) break;
            quota=next;
          }
        } catch { /* 未决状态按账号隔离，不能阻止检查其他账号。 */ }
      }
    } finally { this.#busy=false; }
  }
}
