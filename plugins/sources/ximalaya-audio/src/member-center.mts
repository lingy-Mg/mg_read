/** 账号页与发现页共用短信或手动登录的会话。公开资料缺失时只展示已确认的账号尾号。 */
import type { PluginAccountModule, PluginJsonObject } from '@mgread/source-api';
import { accountFetch, SessionExpired, type Credentials } from './account.mjs';
import { quotaLabel } from './listening-rewards.mjs';
import { cover, member, mobileGetHeaders, row, text } from './api.mjs';

async function profile(c: Credentials) {
  const uid = c.token.split('&')[0]!;
  try {
    const url = 'https://mobile.ximalaya.com/fmobile-user/homePage/ts-' + Date.now() + '?device=android&uid=' + uid;
    const response = await accountFetch(member.ctx,url,{method:'GET',headers:mobileGetHeaders},c);
    if (!response.ok) return null;
    const r = row(await response.json());
    if (Number(r.ret) === 401) throw new SessionExpired();
    if (r.ret !== 0 || String(r.uid) !== uid || !member.matches(c)) return null;
    return {
      name:text(r.nickname)?.slice(0,80) ?? '喜马拉雅账号',
      avatarUrl:cover(r.mobileMiddleLogo ?? r.mobileLargeLogo ?? r.mobileSmallLogo),
    };
  } catch (error) {
    if (error instanceof SessionExpired) await member.expire(c);
    return null;
  }
}

// The account host checks state immediately before opening a page. Reuse
// that public profile only for the same live credentials.
const profiles=new WeakMap<Credentials,{time:number;identity:Awaited<ReturnType<typeof profile>>}>();

export async function accountManagement():Promise<PluginJsonObject[]> {
  const c=await member.current();
  if(!c) return [await member.management()];
  const last=profiles.get(c);
  const identity=last && Date.now()-last.time<5000 ? last.identity : await profile(c);
  let balance='暂时无法查询';
  try {
    if(member.matches(c)) balance=quotaLabel((await member.usage.balance(c)).remaining);
  } catch(error) {
    if(error instanceof SessionExpired) await member.expire(c);
  }
  if(!member.matches(c)) return member.ctx.errors.raise('interaction_required');
  const [card]=await member.components();
  const {query,paused,items,explanation}=await member.rewards.actions(c);
  const accounts=await member.management();
  if(!member.matches(c)) return member.ctx.errors.raise('interaction_required');
  return [
    {...card,...identity,details:[{label:'听时余额',value:balance}]},
    query,
    {
      type:'section',id:'listening',title:'听时管理',icon:'audio',
      subtitle:paused ? '领取已暂停，请先在官方 App 核对余额' : null,
      children:[...items,{
        type:'text',id:'rights',
        text:'会员与已购内容\n每集按当前账号的授权播放，不会自动购买。\n\n'+
          '听时结算\n使用听时前会请你确认。按实际收听时间和倍速结算，暂停和缓冲不计时。\n\n'+explanation,
      }],
    },
    accounts,
  ];
}

export const account: PluginAccountModule = {
  async onForeground({signal}) { await member.foreground(signal); },
  async getState() {
    const c = await member.current();
    if (member.retryForm) return {status:'unknown', components:[member.retryForm]};
    if (c) {
      const identity = await profile(c);
      if (member.matches(c)) {
        profiles.set(c,{time:Date.now(),identity});
        const components = await member.components();
        const automatic=member.ctx.dialog?.accountForeground && await member.rewards.automatic();
        if(!member.matches(c)) return member.ctx.errors.raise('interaction_required');
        return {
          status:'signedIn',
          ...(automatic ? {foregroundIntervalSeconds:300} : {}),
          components:components.map(component =>
            component.type === 'profileCard' && identity ? {...component,...identity} : component),
          entries:[{id:'membership', label:'会员中心', icon:'star', target:'member-center'}],
        };
      }
      if(await member.current()) return member.ctx.errors.raise('interaction_required');
    }
    return {status:'signedOut',components:await member.components()};
  },

  async getPage({target,cursor,collectionId}) {
    if (target !== 'member-center' || cursor !== null || collectionId !== null) throw new Error('会员中心页面参数无效。');
    if (!await member.current()) return member.ctx.errors.raise('interaction_required');
    const components=await accountManagement();
    return {kind:'document',document:{components}};
  },
};
