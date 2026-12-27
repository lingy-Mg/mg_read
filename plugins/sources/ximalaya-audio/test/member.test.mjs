/** 离线合成账号及固定时钟下的服务端响应。绝不请求真实短信、扣费或播放会员媒体。 */
import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import test from 'node:test';
import * as plugin from '../dist/index.mjs';

const responses = {
  "newDevice": "I/Uf+0dU5voTvjjzAUChSKIPnS2CH2BzrieTbiQCVX4=",
  "availableListenDuration": "Qb3PdU0r/RTuH9lcpRcAjhyx2q5v5J0RnBSJlAk7v94=",
  "full": "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP32RGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lf1ZJXkmKvGfCqbpPry2Dud+sthnp4KBYpVnVkdqTJTLnbxup6P4g30GVh1vB4JaytwGSTEM73M5O5q+CCiw6jkTcW68PP1UrTQajUh99+W/YERHgaP7drC0w3d7YZ9BaUtBynqHsS9LQ+uDDAwxfgmQ==",
  "trial": "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP32RGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lf1ZJXkmKvGfCqbpPry2Dud+sthnp4KBYpVnVkdqTJTLnbxup6P4g30GVh1vB4JaytwGSTEM73M5O5q+CCiw6jkTcW68PP1UrTQajUh99+W/YERHgaP7drC0w3d7YZ9BaU9xi0KiZm8T4FnwB56g/Fa4UNZWG/nvIeTSsj9Tw5CKg=",
  "locked": "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP32RGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lfCo0xaUOiDxhFN0/oF9HLkDmw7gC+Cd30WS9E6rdpd4bS41Oq321e+g19u/N31Ju0d+ZtZmfpFnJxD9sFAoZgJ81BLujhGDVL6NTT0o0pNbSTPpI927y8e4YyQfaANb3iA02qHhloT3mgionlhzqhuw==",
  "wrong": "4PPZmQYnWbNFf5WMQRJW5PEt+IgpN4lggbHiBfyx4qqRGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lf1ZJXkmKvGfCqbpPry2Dud+sthnp4KBYpVnVkdqTJTLnbxup6P4g30GVh1vB4JaytwGSTEM73M5O5q+CCiw6jkTcW68PP1UrTQajUh99+W/YERHgaP7drC0w3d7YZ9BaUtBynqHsS9LQ+uDDAwxfgmQ=="
};

const home = {target:null,cursor:null,collectionId:null,pageSize:10};
const content = {id:'album:31',chapterId:'album:31:track:1'};
const phone = '10000000000';
const code = '023456';
const fixtureTrack = {albumId:31,trackId:1,title:'会员单集',isPaid:true,isFree:false,isPublic:true};
async function dialog(action, values={},id='member-login') {
  const result = await plugin.discover({...home,dialog:{id,action,values}});
  assert.deepEqual(result.document.components,[]);
  return result.dialogReply;
}

async function setup(t) {
  const dataDir = await mkdtemp(join(tmpdir(),'mg-xmly-'));
  t.after(()=>rm(dataDir,{force:true,recursive:true}));
  t.mock.method(Date,'now',()=>1800000000000);
  const state = { challenge:'yes', sms:0, opens:0, account:true, verified:true, payload:'full', auth:[], proxies:[] };
  const ctx = {
    dataDir,
    dialog:{async openWebView({html}) {
      state.opens++;
      assert.match(html,/static\.geetest\.com\/v4\/gt4\.js/);
      assert.match(html,/mgreadDialog\.complete\(result\)/);
      if(state.challenge==='cancel') return null;
      const captcha_id = /var id='([a-f0-9]+)'/.exec(html)[1];
      if(state.challenge==='bad') return {captcha_id};
      return {captcha_id,lot_number:'lot',pass_token:'synthetic',captcha_output:'output',gen_time:'time'};
    }},
    errors:{raise({message}){throw new Error(message);}},
    resource:{proxy(req){state.proxies.push(req);return 'http://localhost/proxy';}},
    http:{async fetch(input,init) {
      const {hostname,pathname} = new URL(input);
      const headers = new Headers(init.headers);
      const body = init.body ? JSON.parse(init.body) : {};
      const json = obj=>Response.json({ret:0,...obj});
      if (hostname==='passport.ximalaya.com' || headers.has('cookie')) {
        state.auth.push([hostname,pathname,init.sensitive,init.redirect]);
      }
      if(pathname.startsWith('/mobile/nonce/')) return json({nonce:'nonce'});
      if (pathname.endsWith('/sms/v3/send')) {
        assert.equal(init.method,'POST');
        assert.equal(Buffer.from(body.mobile,'base64').length,128);
        assert.equal(JSON.parse(body.fdsOtp).lot_number,'lot');
        assert.match(body.signature,/^[0-9a-f]{40}$/);
        state.sms++;
        return json({});
      }
      if(pathname.endsWith('/sms/v2/verify')) return json(state.verified && body.code===code ? {bizKey:'key'} : {ret:1});
      if(pathname.endsWith('/login/quick/v2')) return json({data:{token:'synthetic_session',uid:12345678}});
      if(pathname.endsWith('/config')) {
        assert.equal(body.duration,undefined);
        return json({data:state.account ? {newDevice:responses.newDevice,availableListenDuration:responses.availableListenDuration}:{}});
      }
      if(pathname.startsWith('/fmobile-user/homePage/')) return json({uid:12345678,nickname:'山谷里的风'});
      if(pathname.endsWith('/baseInfo')){
        if (state.payload==='expired') return json({ret:401});
        assert.match(headers.get('cookie'),/synthetic_session/);
        assert.ok(headers.get('x-tk'));
        return json({data:responses[state.payload]});
      }
      if(pathname.endsWith('/album/info')) return json({albumId:31,title:'书'});
      if(pathname.endsWith('/album/track/v2')) {
        const isAuthorized=headers.has('cookie');
        return json({data:{pageSize:200,pageId:1,totalCount:2,list:[
          {...fixtureTrack,isAuthorized},{...fixtureTrack,trackId:2,isAuthorized:false}]}});
      }
      if(pathname.endsWith('/track/1')) {
        assert.equal(headers.has('cookie'),false);
        return json(fixtureTrack);
      }
      return Response.json({ret:200,data:{categories:[]}});
    }},
  };
  await plugin.activate(ctx);
  return {ctx,state};
}

async function login() {
  const send=await dialog('request',{phone});
  assert.equal(send.state,'stay',send.message);
  assert.equal(send.retryAfterSeconds,180);
  const result=await dialog('submit',{phone,code});
  assert.equal(result.state,'done',result.message);
}

test('取登录参数、发短信、验码、快捷登录使用同一设备，账号校验切换到原包的听时客户端',async t=>{
  const {ctx}=await setup(t);
  const requests=[];
  const transport=ctx.http.fetch;
  ctx.http.fetch=async (url,init)=>{
    requests.push({url:new URL(url),init,headers:new Headers(init.headers)});
    return transport(url,init);
  };
  await login();
  const paths=requests.map(r=>r.url.pathname.replace(/\/nonce\/\d+$/,'/nonce'));
  assert.deepEqual(paths,[
    '/mobile/nonce','/mobile/sms/v3/send','/mobile/nonce','/mobile/sms/v2/verify',
    '/mobile/nonce','/mobile/login/quick/v2','/lite-mobile/audi/func/v1/config',
  ]);
  const device=/^1&_device=android&([a-f0-9-]{36})&/.exec(requests[0].headers.get('cookie'))?.[1];
  assert.ok(device);
  for(const {url,init,headers} of requests.slice(0,-1)){
    assert.equal(url.origin,'https://passport.ximalaya.com');
    assert.equal(headers.get('user-agent'),'ting_9.5.1(M2102J2SC,Android31)');
    assert.equal(headers.get('cookie2'),'$version=1');
    assert.equal(headers.get('cookie'),'1&_device=android&'+device+
      '&9.5.1;channel=and-d10;impl=com.ximalaya.ting.android;qimei36=;osversion=31;device_model=M2102J2SC;XIM=;net-mode=WIFI;manufacturer=Xiaomi;');
    assert.equal(init.sensitive,true);
    assert.equal(init.redirect,'error');
    assert.equal(init.method,url.pathname.includes('/nonce/')?'GET':'POST');
  }
  const sent=JSON.parse(requests[1].init.body);
  assert.equal(sent.sendType,'1');
  assert.equal(sent.biz,'1');
  assert.equal(sent.nonce,'nonce');
  assert.equal(JSON.parse(requests[3].init.body).mobile,sent.mobile);
  assert.equal(JSON.parse(requests[5].init.body).mobile,sent.mobile);
  assert.equal(requests[6].headers.get('user-agent'),'ting_3.4.10.3(Android,30)');
  assert.ok(requests[6].headers.get('cookie').includes(device+'&3.4.10'));
});

test('获取登录参数失败会停止，拒绝发短信只显示安全错误码，不自动重发',async t=>{
  const {ctx}=await setup(t);
  const transport=ctx.http.fetch;
  let submitted=0;
  for(const [stage,fail,expected] of [
    ['nonce',()=>Response.json({ret:0}),/获取登录参数失败.*缺少/],
    ['nonce',()=>{throw new Error(phone,{cause:new DOMException(code,'TimeoutError')});},/获取登录参数失败.*超时/],
    ['nonce',()=>new Response('private',{status:403}),/获取登录参数失败.*HTTP 403/],
    ['send',()=>Response.json({ret:-123,msg:phone+' '+code}),/短信发送失败.*错误码 -123/],
    ['send',()=>Response.json({ret:phone,msg:code}),/短信发送失败.*错误码 未知/],
    ['send',()=>new Response('private',{status:429}),/短信发送失败.*HTTP 429.*频繁/],
    ['send',()=>new Response('<html>private</html>'),/短信发送失败.*响应格式异常/],
    ['send',()=>Response.json({msg:phone}),/短信发送失败.*缺少结果码/],
    ['send',()=>{throw new Error('private '+phone);},/短信发送失败.*网络请求/],
  ]){
    const before=submitted;
    ctx.http.fetch=async (url,init)=>{
      const sending=init.method==='POST';
      if(sending) submitted++;
      if ((sending?'send':'nonce')===stage) return fail();
      return transport(url,init);
    };
    const result=await dialog('request',{phone});
    assert.equal(result.state,'error');
    assert.match(result.message,expected);
    assert.ok(![phone,code,'private','synthetic'].some(part=>result.message.includes(part)));
    assert.equal(result.retryAfterSeconds,0);
    assert.equal(submitted-before,stage==='nonce'?0:1);
  }
  assert.deepEqual(await readdir(ctx.dataDir),[]);
  ctx.http.fetch=transport;
  await login();
});

test('手机号、人机验证、重发限时和号码绑定，取消或失败不落盘',async t=>{
  const {ctx,state}=await setup(t);
  assert.equal((await dialog('request',{phone:'xx'})).state,'error');
  assert.equal(state.opens,0);
  state.challenge='cancel';
  assert.equal((await dialog('request',{phone})).state,'stay');
  state.challenge='bad';
  assert.equal((await dialog('request',{phone})).state,'error');
  assert.equal(state.sms,0);
  state.challenge='yes';
  assert.equal((await dialog('request',{phone})).retryAfterSeconds,180);
  assert.equal((await dialog('request',{phone})).state,'error');
  assert.equal(state.sms,1);
  assert.equal(state.opens,3);
  assert.equal((await dialog('submit',{phone:'11111111111',code})).state,'error');
  await dialog('cancel');
  assert.equal((await dialog('submit',{phone,code})).state,'error');
  assert.deepEqual(await readdir(ctx.dataDir),[]);
});

test('验证码失败次数、账号校验、错误详情和存储边界',async t=>{
  const {ctx,state}=await setup(t);
  await dialog('request',{phone});
  state.verified=false;
  for(let i=0;i<5;i++){
    const result=await dialog('submit',{phone,code});
    assert.equal(result.state,'error');
    assert.ok(!result.message.includes(phone) && !result.message.includes(code));
    if (i===4) assert.match(result.message,/次数/);
  }
  await plugin.activate(ctx);
  state.verified=true;
  state.account=false;
  await dialog('request',{phone});
  assert.match((await dialog('submit',{phone,code})).message,/账号校验失败/);
  assert.deepEqual(await readdir(ctx.dataDir),[]);
  await dialog('cancel');
});

test('发现登录、恢复、授权目录、完整播放、拒绝试听及错集、退出',async t=>{
  const {ctx,state}=await setup(t);
  const discover=async()=> (await plugin.discover(home)).document.components;
  assert.equal((await discover())[0].type,'formDialog');
  assert.equal((await plugin.account.getState()).status,'signedOut');
  assert.deepEqual((await plugin.getChapters(content)).items.map(x=>x.isLocked),[true,true]);
  await login();
  assert.deepEqual(Object.keys(JSON.parse(await readFile(join(ctx.dataDir,'member.json'),'utf8'))).sort(),['device','token']);
  await plugin.activate(ctx);
  const account=await plugin.account.getState();
  assert.equal(account.status,'signedIn');
  assert.equal(account.components[0].name,'山谷里的风');
  assert.deepEqual(account.components[0].details,[{label:'账号尾号',value:'5678'}]);
  assert.equal(account.components[1].id,'member-logout');
  assert.deepEqual(account.entries,[{id:'membership',label:'会员中心',icon:'star',target:'member-center'}]);
  assert.doesNotMatch(JSON.stringify(account),/synthetic_session|12345678|10000000000/);
  const page=await plugin.account.getPage({target:'member-center',cursor:null,collectionId:null,pageSize:10});
  assert.equal(page.document.components[0].details[0].value,'1 分 40 秒');
  const components=await discover();
  assert.equal(components[0].type,'profileCard');
  assert.equal(components[1].id,'member-logout');
  assert.doesNotMatch(JSON.stringify(components),/synthetic_session|12345678|10000000000/);
  assert.deepEqual((await plugin.getChapters(content)).items.map(x=>x.isLocked),[false,true]);
  const {media}=await plugin.getContent(content);
  assert.equal(media.resourcePolicy,'sessionOnly');
  assert.equal(state.proxies.length,1);
  assert.equal(state.proxies[0].url,'https://audio.xmcdn.com/storages/member/1.mp3');
  assert.doesNotMatch(JSON.stringify(state.proxies),/synthetic_session|Cookie/i);
  for (const payload of ['trial','wrong','locked']) {
    state.payload=payload;
    await assert.rejects(plugin.getContent(content),/完整收听/);
  }
  assert.equal(state.proxies.length,1);
  assert.ok(state.auth.every(([host,,sensitive,redirect])=>['mobile.ximalaya.com','passport.ximalaya.com'].includes(host) && sensitive && redirect==='error'));
  assert.equal((await dialog('submit',{},'member-logout')).state,'done');
  await plugin.activate(ctx);
  assert.deepEqual(await readdir(ctx.dataDir),[]);
  assert.equal((await discover())[0].id,'member-login');
  assert.equal((await plugin.account.getState()).status,'signedOut');
  await assert.rejects(plugin.getContent(content),/未开放/);
});

test('明确的登录过期信号撤销会话，不登记会员资源',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  state.payload='expired';
  await assert.rejects(plugin.getContent(content),/失效/);
  assert.deepEqual(await readdir(ctx.dataDir),[]);
  assert.equal(state.proxies.length,0);
});
