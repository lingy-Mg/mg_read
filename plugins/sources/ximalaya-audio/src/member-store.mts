/** 同一文件原子替换当前身份和列表。单账号沿用旧结构，切换时重新创建会话对象使在途响应失效。 */
import { readFile, rename, rm, writeFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { join } from 'node:path';
import { LoginError, type Credentials } from './account.mjs';
import { validCredentials } from './auth-policy.mjs';

type Saved = { ref: string; token: string; device: string };
type Snapshot = { active: string | null; accounts: Saved[] };
export function uid(c: Credentials) { return c.token.split('&')[0]!; }

export async function atomicSave(file: string, data: unknown, valid = () => true) {
  const tmp = file + '.' + randomUUID();
  try {
    await writeFile(tmp, JSON.stringify(data), {mode:0o600,flag:'wx'});
    if (!valid()) throw new LoginError('操作已取消。');
    await rename(tmp,file);
  } finally { await rm(tmp,{force:true}).catch(()=>{}); }
}

function decode(raw: string): Snapshot {
  const data = JSON.parse(raw);
  const legacy = data?.version === undefined;
  const accounts = legacy ? [{...data,ref:randomUUID()}] : data.accounts;
  if ((!legacy && data.version !== 2) || !Array.isArray(accounts)) throw new Error();
  const ids = new Set<string>(), refs = new Set<string>();
  const saved = accounts.map((item: Saved) => {
    const {token,device,ref} = item;
    if (typeof token !== 'string' || typeof device !== 'string' || !validCredentials(token,device) ||
        typeof ref !== 'string' || !/^[0-9a-f-]{36}$/.test(ref) || ids.has(uid(item)) || refs.has(ref)) throw new Error();
    ids.add(uid(item)); refs.add(ref);
    return {token,device,ref};
  });
  const active = legacy ? saved[0]!.ref : data.active;
  if (active !== null && !refs.has(active)) throw new Error();
  return {active,accounts:saved};
}

export class MemberStore {
  readonly #file: string;
  #state: Snapshot = {active:null,accounts:[]};
  #session: Credentials | undefined;
  #loading: Promise<void> | undefined;
  #writing = Promise.resolve();
  unavailable = false;
  readError = false;
  expired = false;

  constructor(dir: string) { this.#file = join(dir,'member.json'); }
  get saved() { return this.#state.accounts.filter(a=>a.ref!==this.#state.active); }
  matches(c: Credentials | undefined) { return this.#session === c; }
  async current() {
    await (this.#loading ??= this.#restore());
    return this.#session;
  }

  async #restore() {
    let raw: string;
    try {
      raw = await readFile(this.#file,'utf8');
    } catch (error) {
      // 文件暂时被占用时保留原记录，下次查询重新读取。只有读到内容后才能判断格式损坏。
      this.unavailable = (error as NodeJS.ErrnoException)?.code !== 'ENOENT';
      if (this.unavailable) this.#loading = undefined;
      return;
    }
    this.unavailable = false;
    try {
      this.#state = decode(raw);
      const active = this.#state.accounts.find(c=>c.ref===this.#state.active);
      if (active) this.#session = Object.freeze({token:active.token,device:active.device});
    } catch { this.readError = true; }
  }

  async #save(state: Snapshot, valid:()=>boolean) {
    if (!valid()) throw new LoginError('操作已取消。');
    if (!state.accounts.length) return rm(this.#file,{force:true});
    if (state.accounts.length === 1 && state.active) {
      const {token,device} = state.accounts[0]!;
      return atomicSave(this.#file,{token,device},valid);
    }
    return atomicSave(this.#file,{version:2,...state},valid);
  }

  #queue(work:()=>Promise<void>) {
    const task = this.#writing.then(work);
    this.#writing = task.catch(()=>{});
    return task;
  }

  activate(c: Credentials, valid:()=>boolean) {
    return this.#queue(async()=>{
      if (this.unavailable) throw new LoginError('本机账号暂时无法读取，请稍后刷新。');
      if (this.readError) throw new LoginError('本机账号列表无法读取，请先在账号管理中清理损坏的记录。');
      const accounts = this.#state.accounts.slice();
      const i = accounts.findIndex(a=>uid(a)===uid(c));
      const ref = accounts[i]?.ref ?? randomUUID();
      accounts[i<0 ? accounts.length : i] = {ref,token:c.token,device:c.device};
      const next = {accounts,active:ref};
      try {
        await this.#save(next,valid);
        if (!valid()) {
          await this.#save(this.#state,()=>true);
          throw new LoginError('操作已取消。');
        }
      } catch(error) {
        if (error instanceof LoginError) throw error;
        throw new LoginError('账号校验已通过，保存登录信息失败。请检查本机存储后直接重试登录。');
      }
      this.#state = next;
      this.#session = Object.freeze({token:c.token,device:c.device});
      this.expired = false;
    });
  }

  remove(ref: string) {
    return this.#queue(async()=>{
      if (!this.saved.some(a=>a.ref===ref)) throw new LoginError('账号不可移除，请刷新列表。');
      const next = {...this.#state,accounts:this.#state.accounts.filter(a=>a.ref!==ref)};
      await this.#save(next,()=>true);
      this.#state = next;
    });
  }

  logout(c: Credentials, expired=false) {
    if (expired && this.matches(c)) this.#session = undefined;
    return this.#queue(async()=>{
      if (expired ? this.#session !== undefined : !this.matches(c)) return;
      const next = {active:null, accounts:this.#state.accounts.filter(a=>uid(a)!==uid(c))};
      await this.#save(next,()=>true);
      this.#state = next;
      this.#session = undefined;
      this.expired = expired;
    });
  }

  clearDamaged() {
    return this.#queue(async()=>{
      if (!this.readError || this.#session) throw new LoginError('账号状态已更新，请刷新。');
      await rm(this.#file,{force:true});
      this.#state = {active:null,accounts:[]};
      this.readError = false;
    });
  }
}
