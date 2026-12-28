/** 原包 UsageLedger 的账号台账。播放器只发送本次会话已按倍速折算的累计毫秒数。 */
import { readFile } from 'node:fs/promises';
import { createHash, randomUUID } from 'node:crypto';
import { join } from 'node:path';
import type { MgReadPluginContext, PluginAudioUsageEvent, PluginAudioUsageOffer, PluginAudioUsageReply } from '@mgread/source-api';
import { Account, type Credentials, type ListenQuota } from './account.mjs';
import { SmsCooldown } from './auth-policy.mjs';
import { atomicSave, uid } from './member-store.mjs';

interface Journal { debtMs:number; pending:number; before:number }
interface Offer { session:string; scope:string; album:string; credentials:Credentials; quota:ListenQuota }
interface Active extends Offer { file:string; journal:Journal; playedMs:number }
const uncertain = '扣时结果待核对，请检查官方听时余额。不会重复扣时。';
const insufficient = '可用听时已用完，请检查官方听时余额。';
const invalid = '播放会话已变化，请重新打开专辑。';
class MeterError extends Error {}
function remaining(q:ListenQuota,debt:number) {
  return q.newDevice || q.remaining>72000 ? null : Math.max(0,q.remaining*1000-debt);
}
function stopped(message:string):PluginAudioUsageReply {
  return {status:'stop',message,remainingMs:null};
}
async function restore(file:string):Promise<Journal> {
  let journal:Journal;
  try { journal=JSON.parse(await readFile(file,'utf8')); }
  catch(error) {
    if ((error as NodeJS.ErrnoException)?.code==='ENOENT') return {debtMs:0,pending:0,before:0};
    throw new MeterError('听时记录无法读取，请先核对本机记录。');
  }
  if (!journal || ![journal.debtMs,journal.pending,journal.before].every(n=>Number.isSafeInteger(n)&&n>=0) ||
      journal.pending*1000>journal.debtMs) throw new MeterError('听时记录异常，已停止结算。');
  return journal;
}

export class UsageLedger {
  readonly #account: Account;
  #offered: Offer | undefined;
  #active: Active | undefined;
  #queue = Promise.resolve();

  constructor(private readonly ctx: MgReadPluginContext, private readonly matches:(c:Credentials)=>boolean) {
    this.#account=new Account(ctx,new SmsCooldown());
  }
  balance(c:Credentials) { return this.#account.quota(c); }
  #file(c:Credentials) {
    const key=createHash('sha256').update(uid(c)).digest('hex');
    return join(this.ctx.dataDir,'usage-'+key+'.json');
  }
  // A credit must never change the balance while a debit is awaiting reconciliation.
  // Share the playback queue, including the window between the report and the journal write.
  credit(c:Credentials, change:()=>Promise<ListenQuota|undefined>) {
    const job=this.#queue.then(async()=>{
      if ((await restore(this.#file(c))).pending) throw new MeterError(uncertain);
      const quota=await change();
      if (quota && this.#active && uid(this.#active.credentials)===uid(c)) this.#active.quota=quota;
      return quota;
    });
    this.#queue=job.then(()=>{},()=>{});
    return job;
  }
  // Identity changes invalidate unopened offers. A confirmed session keeps
  // its original binding only until the player closes and settles it.
  discardOffer() { this.#offered=undefined; }

  offer(credentials:Credentials,album:string,session:string,quota:ListenQuota):PluginAudioUsageOffer {
    const existing=this.#active ?? this.#offered;
    const same=existing?.credentials===credentials && existing.session===session && existing.album===album;
    if (!same && this.#active) throw new MeterError(invalid);
    const scope=same ? existing.scope : randomUUID();
    if (!this.#active) this.#offered={credentials,album,session,scope,quota};
    return {scope,remainingMs:remaining(quota,0),notice:quota.newDevice ? '当前为新设备，听时待结算。' :
      '当前听时余额为 '+quota.remaining+' 秒。'+(quota.remaining>72000 ? '当前为免扣时段，结算时将重新核对余额。':'')};
  }

  handle(event:PluginAudioUsageEvent):Promise<PluginAudioUsageReply> {
    const job=this.#queue.then(()=>this.#apply(event));
    this.#queue=job.then(()=>{},()=>{});
    return job.catch(error=>stopped(error instanceof MeterError ? error.message : '听时记录或结算失败，请检查网络和本机存储。'));
  }

  async #apply(e:PluginAudioUsageEvent):Promise<PluginAudioUsageReply> {
    const binding=this.#active ?? this.#offered;
    if (!binding || e.session!==binding.session || e.scope!==binding.scope) return stopped(invalid);
    let a=this.#active;
    if (e.action==='open') {
      if (a || e.playedMs!==0 || !this.matches(binding.credentials)) return stopped(invalid);
      const file=this.#file(binding.credentials);
      const journal=await restore(file);
      const quota=await this.balance(binding.credentials);
      if (journal.pending) {
        if (quota.remaining!==journal.before-journal.pending) throw new MeterError(uncertain);
        journal.debtMs-=journal.pending*1000;
        journal.pending=journal.before=0;
        await atomicSave(file,journal);
      }
      if (!this.matches(binding.credentials)) return stopped(invalid);
      a={...binding,quota,file,journal,playedMs:0};
      await this.#settle(a);
      if (!this.matches(a.credentials)) return stopped(invalid);
      if (remaining(a.quota,a.journal.debtMs)===0) return stopped(insufficient);
      this.#active=a;
      this.discardOffer();
    } else {
      if (!a || !Number.isSafeInteger(e.playedMs) || e.playedMs<a.playedMs) return stopped(invalid);
      try {
        if (a.journal.pending) throw new MeterError(uncertain);
        const delta=e.playedMs-a.playedMs;
        const available=remaining(a.quota,a.journal.debtMs);
        a.journal.debtMs+=available===null ? delta : Math.min(delta,available);
        a.playedMs=e.playedMs;
        if (delta) await atomicSave(a.file,a.journal);
        if (e.action==='settle' || e.action==='close') await this.#settle(a);
      } finally {
        if (e.action==='close') { this.#active=undefined; this.#offered=undefined; }
      }
      if (e.action!=='close' && !this.matches(a.credentials)) return stopped(invalid);
    }
    const remainingMs=remaining(a.quota,a.journal.debtMs);
    return remainingMs===0 && e.action!=='close' ? stopped(insufficient) : {status:'ok',remainingMs,message:null};
  }

  async #settle(a:Active) {
    const j=a.journal;
    if (j.pending) throw new MeterError(uncertain);
    const seconds=Math.floor(j.debtMs/1000);
    if (!seconds) return;
    const current=await this.balance(a.credentials);
    if (current.remaining>72000) {
      a.quota=current;
    } else {
      if (!current.newDevice && seconds>current.remaining) throw new MeterError(insufficient);
      // 写前日志先于唯一一次扣时请求。网络或响应不确定时，后续只能查余额对账。
      j.pending=seconds;
      j.before=current.remaining;
      await atomicSave(a.file,j);
      try { a.quota=await this.#account.quota(a.credentials,seconds,current.newDevice); }
      catch { throw new MeterError(uncertain); }
    }
    const next={debtMs:j.debtMs-seconds*1000,pending:0,before:0};
    await atomicSave(a.file,next);
    a.journal=next;
  }
}
