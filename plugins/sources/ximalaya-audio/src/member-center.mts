/** 账号页与发现页共用短信会话。公开资料缺失时只展示登录响应中已确认的账号尾号。 */
import type { PluginAccountModule, PluginJsonObject } from '@mgread/source-api';
import { Account, accountFetch, SessionExpired, type Credentials } from './account.mjs';
import { SmsCooldown } from './auth-policy.mjs';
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
      name:text(r.nickname)?.slice(0,80) ?? '喜马拉雅账号 · 尾号 ' + uid.slice(-4),
      avatarUrl:cover(r.mobileMiddleLogo ?? r.mobileLargeLogo ?? r.mobileSmallLogo),
      details:[{ label:'账号尾号', value:String(r.uid).slice(-4) }],
    };
  } catch (error) {
    if (error instanceof SessionExpired) await member.expire(c);
    return null;
  }
}

export const account: PluginAccountModule = {
  async getState() {
    const c = await member.current();
    if (member.retryForm) return {status:'unknown', components:[member.retryForm]};
    if (c) {
      const identity = await profile(c);
      if (member.matches(c)) {
        const components = await member.components();
        return {
          status:'signedIn',
          components:components.map(component =>
            component.type === 'profileCard' && identity ? {...component,...identity} : component),
          entries:[{id:'membership', label:'会员中心', icon:'star', target:'member-center'}],
        };
      }
    }
    return {status:'signedOut',components:(await member.components()).filter(item=>item.type==='formDialog')};
  },

  async getPage({target,cursor,collectionId}) {
    const c = await member.current();
    if (!c || target !== 'member-center' || cursor !== null || collectionId !== null) {
      return member.ctx.errors.raise('interaction_required');
    }
    let balance = '暂时无法查询';
    try {
      const quota = await new Account(member.ctx,new SmsCooldown()).quota(c);
      balance = quota.newDevice ? '新设备' : Math.floor(quota.remaining / 60) + ' 分 ' + quota.remaining % 60 + ' 秒';
    } catch (error) {
      if (error instanceof SessionExpired) await member.expire(c);
    }
    if (!member.matches(c)) return member.ctx.errors.raise('interaction_required');
    const components: PluginJsonObject[] = (await member.components()).map(component => component.type === 'profileCard' ?
      {...component,details:[{label:'可用听时',value:balance}]} : component);
    components.splice(1,0,{
      type:'text',id:'rights',text:'会员和已购单集按账号授权播放。需要使用听时的专辑会在播放前询问，确认后按实际收听时间和倍速结算。暂停和缓冲不计时。不会自动购买。',
    });
    components.push(...await member.management());
    return {kind:'document',document:{components}};
  },
};
