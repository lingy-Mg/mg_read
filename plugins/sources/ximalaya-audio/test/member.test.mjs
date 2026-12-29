/** 离线合成账号及固定时钟下的服务端响应。绝不请求真实短信、扣费或播放会员媒体。 */
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdir, mkdtemp, readFile, readdir, rename, rm, rmdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import test from 'node:test';
import * as plugin from '../dist/index.mjs';
import { isPublicTrack } from '../src/audio-policy.mts';

test('怯富贵的公开整集不需要付费授权或扣听时，仍拒绝试听、冲突与下架',()=>{
  const track={trackId:899428355,albumId:82080513,isPaid:false,isFree:false,isAuthorized:false,isPublic:true};
  assert.equal(isPublicTrack(track),true);
  for(const update of [{isPaid:true},{isPublic:false},{isPreview:true},{isSample:true},{isTrial:true},
    {is_paid:true},{isNoCopyright:true},{isDeleted:true}]) assert.equal(isPublicTrack({...track,...update}),false);
});

const responses = {
  mixed: "E/xl2Tw29oO/+x5jwujZ9E8MsDJkHCOvDDtlEtCOarFm7I78ZiYDoEjkI/WCg82NSj+YuZv8Wp63LgvX+uhC+h4p86ECS5EZXb9K1Ry6FJb9zfzGpIY6+NtXlVd+c4x5Dl3SNLsr0Lc3aVf9Ffjkm5ht+KtlRldWxs9RcDMyhHSSiU2/ivZFIIoXdyx7f4ePobox79lFoGSqysVihF3/d1TNtSFans7HasyhK2JNZWauXUzVUitI3ZYL8AauzmLlAEXd0c7Q4dNFgMLaZI2nFXsOtaYxeg6+KvdWfPfWv89QGIPIg9PZIUzQquAzZ+tgygarzLJ7YgwFoQ+vSFXQnNpUjjdPXvKCr/Vp+Kn9FO1fbzHEECkbIeMNWuWzijBD0VGKJepr0ytUUnVagfxZ0rabX6dxnPKI84R6DZ7TehQR4j1+jiYDlZn2WH7WhOW2/qczmaPQBrACra3WCHuBWCgdG5Vla0LKIv7ZMRF0GwvGZzQmeGceeLtsF+wnQKvRT2d8wc7qytKfX3XVcydIpg==",
  paid: "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP328AmyqXgSCwKzGBve207rgld/tQCjQivzSEOjVxQfuVesdjnlQzsFadNXSLoyj0CM=",
  free: "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP328AmyqXgSCwKzGBve207rgPeqMi16j+NC1pVsghCglmu2ShxnWmMng9cp9uNiiB9OymasaCCha7CyB0t3gWXlmciywhpvDi7+CMiwwuA4it9bmPUdv86EVgPW1lobQ46HoJn0kdl6UHKRmJ/evXMLMr8T4EmAFz4g3q586xSdFF45y7Y3X1tjYsx3p3e4praI=",
  unknown: "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP328AmyqXgSCwKzGBve207rg8PA7NEWOxzh9lSXvA9hI36ySFuwThDGBDd3yIw16i3pa4/WLfLkreX5+OIMqFIAh0bjjsouH7D+tysFLlXagmw==",
  paidFile: "o7M2+pes1maBEO6vjMJRgw==",
  paidDescriptor: "A3ne0gnZNbUISo5rd5dlXXsV5mVOsKTMb1+1vl2ONX7HV2uf67thSO/UNZdZFiPJRV4DIPft0PHZfWQ=",
  request: "oZjyg4zawJpVk_n0M99yaoGOs46EKK5Qg-0VIFT7GjggMuxjQX_B4AqtSqZ9ThJh\n",
  "newDevice": "I/Uf+0dU5voTvjjzAUChSKIPnS2CH2BzrieTbiQCVX4=",
  "availableListenDuration": "Qb3PdU0r/RTuH9lcpRcAjhyx2q5v5J0RnBSJlAk7v94=",
  "full": "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP32RGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lf1ZJXkmKvGfCqbpPry2Dud+sthnp4KBYpVnVkdqTJTLnbxup6P4g30GVh1vB4JaytwGSTEM73M5O5q+CCiw6jkTcW68PP1UrTQajUh99+W/YERHgaP7drC0w3d7YZ9BaUtBynqHsS9LQ+uDDAwxfgmQ==",
  "trial": "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP32RGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lf1ZJXkmKvGfCqbpPry2Dud+sthnp4KBYpVnVkdqTJTLnbxup6P4g30GVh1vB4JaytwGSTEM73M5O5q+CCiw6jkTcW68PP1UrTQajUh99+W/YERHgaP7drC0w3d7YZ9BaU9xi0KiZm8T4FnwB56g/Fa4UNZWG/nvIeTSsj9Tw5CKg=",
  "locked": "4PPZmQYnWbNFf5WMQRJW5ASHildRV5oE8E8Q5fZCP32RGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lfCo0xaUOiDxhFN0/oF9HLkDmw7gC+Cd30WS9E6rdpd4bS41Oq321e+g19u/N31Ju0d+ZtZmfpFnJxD9sFAoZgJ81BLujhGDVL6NTT0o0pNbSTPpI927y8e4YyQfaANb3iA02qHhloT3mgionlhzqhuw==",
  "wrong": "4PPZmQYnWbNFf5WMQRJW5PEt+IgpN4lggbHiBfyx4qqRGVYLXJ5y2HK7FCZ9w1lbkZn+nJZ9emzt6bQokFkm2HVTv2StcFrQwzjQp7hhLO262qq/G3d7fGi9BSjwW3lf1ZJXkmKvGfCqbpPry2Dud+sthnp4KBYpVnVkdqTJTLnbxup6P4g30GVh1vB4JaytwGSTEM73M5O5q+CCiw6jkTcW68PP1UrTQajUh99+W/YERHgaP7drC0w3d7YZ9BaUtBynqHsS9LQ+uDDAwxfgmQ=="
};

const home = {target:null,cursor:null,collectionId:null,pageSize:10};
const membership = async () => (await plugin.account.getPage({...home,target:'member-center'})).document.components;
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
  const state = { now:1800000000000, challenge:'yes', sms:0, opens:0, account:true, verified:true, payload:'full', auth:[], proxies:[] };
  t.mock.method(Date,'now',()=>state.now);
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
      if(pathname.startsWith('/mobile/nonce/')) return json({nonce:'nonce-'+state.auth.length});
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
  assert.deepEqual(JSON.parse(sent.fdsOtp),{
    captcha_id:'3723312ce42a04b5c0b40e605a882037',lot_number:'lot',pass_token:'synthetic',gen_time:'time',captcha_output:'output',
  });
  const verify=JSON.parse(requests[3].init.body),quick=JSON.parse(requests[5].init.body);
  assert.deepEqual([sent.nonce,verify.nonce,quick.nonce],['nonce-1','nonce-3','nonce-5']);
  assert.deepEqual([verify.mobile,quick.mobile],[sent.mobile,sent.mobile]);
  assert.equal(verify.code,code);
  assert.equal(quick.smsKey,'key');
  assert.deepEqual(Object.keys(verify).sort(),['code','mobile','nonce','signature']);
  assert.deepEqual(Object.keys(quick).sort(),['mobile','nonce','signature','smsKey']);
  for(const body of [sent,verify,quick]) assert.match(body.signature,/^[0-9a-f]{40}$/);
  const config=JSON.parse(requests[6].init.body);
  assert.deepEqual(Object.keys(config).sort(),['deviceId','signature','timestamp']);
  assert.equal(config.deviceId,device);
  assert.equal(config.timestamp,String(Date.now()));
  assert.match(config.signature,/^[0-9a-f]{32}$/);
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

test('保留网页验证时间的原始类型，畸形字段不会发出请求',async t=>{
  const {ctx,state}=await setup(t);
  const open=ctx.dialog.openWebView,fetch=ctx.http.fetch;
  let time,received;
  ctx.dialog.openWebView=async options=>({...await open(options),gen_time:time});
  ctx.http.fetch=async(url,init)=>{
    if(url.endsWith('/send')) received=JSON.parse(JSON.parse(init.body).fdsOtp).gen_time;
    return fetch(url,init);
  };
  for(time of [null,{},[],0,-1,0.1,'']){
    assert.equal((await dialog('request',{phone})).state,'error');
  }
  assert.equal(state.auth.length,0);
  time=1800000000;
  assert.equal((await dialog('request',{phone})).state,'stay');
  assert.equal(received,time);
  await dialog('cancel');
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
  assert.equal((await dialog('submit',{phone,code})).state,'error');
  assert.equal((await dialog('request',{phone})).retryAfterSeconds,180);
  assert.equal(state.auth.length,2);
  await dialog('cancel');
  assert.equal((await dialog('submit',{phone,code})).state,'error');
  assert.deepEqual(await readdir(ctx.dataDir),[]);
});

test('短信过期前完成快捷登录，账号校验和本机保存均可独立重试，不重复消耗验证码',async t=>{
  const {ctx,state}=await setup(t);
  state.now-=600001;
  await dialog('request',{phone});
  state.now+=599999;
  state.account=false;
  const validate=await dialog('submit',{phone,code});
  assert.match(validate.message,/账号校验失败.*设备状态.*直接重试/);
  assert.deepEqual(await readdir(ctx.dataDir),[]);
  state.now+=2;
  state.account=true;
  const file=join(ctx.dataDir,'member.json');
  await mkdir(file);
  const write=await dialog('submit',{phone,code});
  assert.match(write.message,/保存登录信息失败.*直接重试/);
  assert.equal((await plugin.account.getState()).status,'signedOut');
  assert.deepEqual(await readdir(ctx.dataDir),['member.json']);
  await rmdir(file);
  assert.equal((await dialog('submit',{phone,code})).state,'done');
  assert.equal(state.sms,1);
  assert.equal(state.auth.filter(([,path])=>path.endsWith('/verify')).length,1);
  assert.equal(state.auth.filter(([,path])=>path.endsWith('/quick/v2')).length,1);
  assert.equal(state.auth.filter(([,path])=>path.endsWith('/config')).length,3);
  assert.doesNotMatch(await readFile(file,'utf8'),/10000000000|023456|smsKey|pass_token/);
});

test('短信到期、待校验凭据到期和账号失效都不允许继续提交',async t=>{
  const {ctx,state}=await setup(t);
  await dialog('request',{phone});
  state.now+=600000;
  assert.match((await dialog('submit',{phone,code})).message,/过期/);
  assert.equal(state.auth.length,2);
  await dialog('request',{phone});
  assert.match((await dialog('submit',{phone,code})).message,/系统时间/);
  state.now+=600000;
  assert.match((await dialog('submit',{phone,code})).message,/过期/);
  await dialog('request',{phone});
  const fetch=ctx.http.fetch;
  ctx.http.fetch=(url,init)=>url.endsWith('/config') ? Response.json({ret:'401'}) : fetch(url,init);
  assert.match((await dialog('submit',{phone,code})).message,/登录已失效/);
  assert.match((await dialog('submit',{phone,code})).message,/发送验证码/);
  assert.deepEqual(await readdir(ctx.dataDir),[]);
});

test('兼容 smsKey 和顶层账号，快捷登录断网保留验证结果，服务拒绝后重新验码',async t=>{
  const {ctx}=await setup(t);
  const fetch=ctx.http.fetch;
  let verifies=0, quick=0;
  const keys=[];
  ctx.http.fetch=async(url,init)=>{
    if(url.endsWith('/verify')) return Response.json({ret:'0',smsKey:'key-'+(++verifies)});
    if(url.endsWith('/quick/v2')){
      keys.push(JSON.parse(init.body).smsKey);
      if(++quick===1) throw new Error(phone);
      if(quick===2) return Response.json({ret:17,msg:code});
      return Response.json({ret:0,uid:'12345678',token:'synthetic_session'});
    }
    return fetch(url,init);
  };
  await dialog('request',{phone});
  assert.match((await dialog('submit',{phone,code})).message,/快捷登录失败.*网络请求/);
  assert.match((await dialog('submit',{phone,code})).message,/快捷登录失败.*错误码 17/);
  assert.equal((await dialog('submit',{phone,code})).state,'done');
  assert.deepEqual(keys,['key-1','key-1','key-2']);
  assert.equal((await plugin.account.getState()).status,'signedIn');
});

test('登录后半段的缺字段、账号冲突和异常响应都拒绝保存且不泄露敏感值',async t=>{
  const {ctx}=await setup(t);
  const fetch=ctx.http.fetch;
  await dialog('request',{phone});
  for(const [stage,data,reason] of [
    ['/verify',{ret:0},/短信验证失败.*短信验证结果/],
    ['/verify',{ret:33,msg:phone},/短信验证失败.*错误码 33/],
    ['/quick/v2',{ret:0,uid:12345678},/快捷登录失败.*账号信息/],
    ['/quick/v2',{ret:0,uid:12345678,data:{uid:98765432,token:'synthetic_session'}},/快捷登录失败.*账号信息/],
    ['/quick/v2',{ret:0,uid:12345678,token:'bad;'+code},/快捷登录失败.*登录信息格式/],
    ['/config',{ret:0,data:{newDevice:'invalid!'}},/账号校验失败.*数据格式/],
  ]){
    ctx.http.fetch=(url,init)=>url.endsWith(stage) ? Response.json(data) : fetch(url,init);
    const result=await dialog('submit',{phone,code});
    assert.equal(result.state,'error');
    assert.match(result.message,reason);
    assert.doesNotMatch(result.message,/10000000000|023456|synthetic_session|12345678/);
    assert.deepEqual(await readdir(ctx.dataDir),[]);
  }
  await dialog('cancel');
  assert.match((await dialog('submit',{phone,code})).message,/发送验证码/);
});

test('账号校验期间取消或重复提交，不保存已取消的登录',async t=>{
  const {ctx}=await setup(t);
  const fetch=ctx.http.fetch;
  const started=Promise.withResolvers(),resume=Promise.withResolvers();
  ctx.http.fetch=async(url,init)=>{
    if(url.endsWith('/config')) {started.resolve(); await resume.promise;}
    return fetch(url,init);
  };
  await dialog('request',{phone});
  const pending=dialog('submit',{phone,code});
  await started.promise;
  assert.match((await dialog('submit',{phone,code})).message,/等待/);
  await dialog('cancel');
  resume.resolve();
  assert.equal((await pending).state,'error');
  assert.equal((await plugin.account.getState()).status,'signedOut');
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

test('重启时账号文件暂不可读，恢复后原地刷新且不覆盖已有登录',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  const file=join(ctx.dataDir,'member.json');
  const held=join(ctx.dataDir,'held');
  const before=await readFile(file);
  // 临时让该路径不可读，模拟冷启动时文件被占用，不依赖平台文件锁。
  await rename(file,held);
  await mkdir(file);
  await plugin.activate(ctx);
  const unavailable=await plugin.account.getState();
  assert.equal(unavailable.status,'unknown');
  assert.deepEqual(unavailable.components.map(c=>c.id),['member-retry']);
  assert.equal((await dialog('request',{phone})).state,'error');
  assert.equal(state.sms,1);
  assert.equal(state.opens,1);
  await rmdir(file);
  await rename(held,file);

  const restored=await plugin.account.getState();
  assert.equal(restored.status,'signedIn');
  assert.equal(restored.components[0].name,'山谷里的风');
  assert.equal((await readFile(file)).equals(before),true);
  assert.equal(state.sms,1);
});

test('本地账号记录损坏时不再让用户先发短信，清理需明确确认',async t=>{
  const {ctx,state}=await setup(t);
  await writeFile(join(ctx.dataDir,'member.json'),'{');
  await plugin.activate(ctx);
  const [{id,direct,fields}]=(await plugin.account.getState()).components;
  assert.equal(id,'member-reset');
  assert.equal(direct,undefined);
  assert.deepEqual(fields,[]);
  assert.equal((await dialog('request',{phone})).state,'error');
  assert.equal(state.opens,0);
  assert.equal(state.sms,0);
  assert.equal((await dialog('submit',{},id)).state,'done');
  assert.equal((await plugin.account.getState()).components[0].id,'member-login');
});

test('发现登录、恢复、授权目录、完整播放、拒绝试听及错集、退出',async t=>{
  const {ctx,state}=await setup(t);
  const discover=async()=> (await plugin.discover(home)).document.components;
  assert.deepEqual((await discover())[0].children.map(c=>c.id),['member-login','member-cookie']);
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
  const [profile,query,rewards,accounts]=await membership();
  assert.deepEqual(profile.details,[{label:'听时余额',value:'1 分 40 秒'}]);
  assert.equal(profile.subtitle,'账号尾号 5678');
  assert.equal(query.label,'查询余额');
  assert.equal(query.direct,true);
  assert.equal(rewards.title,'听时管理');
  assert.equal(rewards.children.some(c=>c.toggleValue!==undefined),false);
  assert.equal(accounts.title,'账号管理');
  assert.equal(accounts.subtitle,'添加账号或退出登录');
  assert.deepEqual(accounts.children.map(c=>c.id),['member-login','member-cookie','member-logout']);
  assert.equal(accounts.children.at(-1).direct,undefined);
  const components=await discover();
  assert.equal(components[0].categories[0].target,'member-accounts');
  assert.equal(components.some(c=>c.id==='member-logout'),false);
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
  assert.equal((await discover())[0].children[0].id,'member-login');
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
  const expired=await plugin.account.getState();
  assert.equal(expired.status,'signedOut');
  assert.equal(expired.components.length,1);
  assert.equal(expired.components[0].id,'member-login');
  assert.match(expired.components[0].description,/失效/);
});

const cookieFor=id=>'extra=not_saved; 1&_token='+id+'&synthetic_'+id+'; 1&_device=android&device-'+id+'&3.4.10';
const useCookie=id=>dialog('submit',{cookie:cookieFor(id)},'member-cookie');
const manage=async()=> (await plugin.discover({...home,target:'member-accounts'})).document.components.flatMap(c=>c.children??[c]);
const activeId=async()=> (await plugin.account.getState()).components[0]?.details?.[0]?.value ??
  (await plugin.account.getState()).components[0]?.name?.slice(-4);

test('旧登录升级、手动 Cookie、切换校验失败、重启、移除和仅退出当前账号',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  await plugin.activate(ctx);
  assert.equal(await activeId(),'5678');
  const before=state.auth.length;
  for(const cookie of ['', '1&_token=1&synthetic',cookieFor('0000'),cookieFor('1234')+'; '+cookieFor('5678')]){
    assert.equal((await dialog('submit',{cookie},'member-cookie')).state,'error');
  }
  assert.equal(state.auth.length,before);
  assert.equal((await useCookie('23456789')).state,'done');
  assert.equal((await useCookie('23456789')).state,'done');
  const file=join(ctx.dataDir,'member.json');
  assert.doesNotMatch(await readFile(file,'utf8'),/not_saved|1&_device|1&_token/);
  await plugin.activate(ctx);
  assert.equal(await activeId(),'6789');
  let forms=await manage();
  assert.equal((await membership()).at(-1).subtitle,'添加、切换或移除账号');
  assert.equal(forms.find(c=>c.id==='member-cookie').fields[0].kind,'password');
  assert.equal(forms.filter(c=>c.id.startsWith('member-switch-')).length,1);
  assert.doesNotMatch(JSON.stringify(forms),/synthetic|23456789|12345678/);
  const saved=forms.find(c=>c.id.startsWith('member-switch-'));
  state.account=false;
  assert.equal((await dialog('submit',{},saved.id)).state,'error');
  assert.equal(await activeId(),'6789');
  state.account=true;
  assert.equal((await dialog('submit',{},saved.id)).state,'done');
  assert.equal(await activeId(),'5678');
  assert.equal((await dialog('submit',{},saved.id.replace('switch','remove'))).state,'error');
  await dialog('submit',{},'member-logout');
  await plugin.activate(ctx);
  assert.equal((await plugin.account.getState()).status,'signedOut');
  assert.equal((await plugin.discover(home)).document.components[0].children.at(-1).categories[0].target,'member-accounts');
  forms=await manage();
  assert.equal(forms.find(c=>c.id.startsWith('member-switch-')).label.endsWith('6789'),true);
  assert.equal((await dialog('submit',{},forms.find(c=>c.id.startsWith('member-remove-')).id)).state,'done');
  assert.deepEqual(await readdir(ctx.dataDir),[]);
  assert.equal(state.sms,1);
});

test('从当前账号添加短信账号，旧会话的迟到结果不能覆盖新身份',async t=>{
  const {ctx}=await setup(t);
  await useCookie('23456789');
  const fetch=ctx.http.fetch;
  const started=Promise.withResolvers(),resume=Promise.withResolvers();
  ctx.http.fetch=async (url,init)=>{
    if(url.endsWith('/baseInfo')) {started.resolve();await resume.promise;return Response.json({ret:401});}
    return fetch(url,init);
  };
  const stale=plugin.getContent(content);
  await started.promise;
  await login();
  resume.resolve();
  await assert.rejects(stale,/登录状态已变化/);
  assert.equal(await activeId(),'5678');
  assert.ok((await manage()).some(c=>c.id.startsWith('member-switch-') && c.label.endsWith('6789')));
});

// 与原包 usage-ledger 测试使用相同的合成余额场景。
const balances={
  "0": "ei5X/cCxvqQDSSHZzoWZMg==",
  "1": "o6DItg7tRU/gLt6dpf3AAQ==",
  "10": "ZqT3rsMcjwsionNe63oc5clTKrCIOrJ7DhU+9VM340I=",
  "94": "NKQJb08Um4bbrG418g2Y98lTKrCIOrJ7DhU+9VM340I=",
  "95": "If/d1ZdAoM8aMVjTjeLpVMlTKrCIOrJ7DhU+9VM340I=",
  "98": "w2KUBIXNqzcCktlWCU2Av8lTKrCIOrJ7DhU+9VM340I=",
  "99": "rA7bgVdZs07ME8wPXqGXo8lTKrCIOrJ7DhU+9VM340I=",
  "100": "Qb3PdU0r/RTuH9lcpRcAjhyx2q5v5J0RnBSJlAk7v94=",
  "72001": "cyv11HqVfibZDdNt99bzOqIPnS2CH2BzrieTbiQCVX4=",
  "true": "5r5v/mSjvggLF62fm6qxg5wpEiSIR1Ma3pdsMfgVWKU="
};
const playbackSession='test_player_session_001';
async function rewardsFixture(t) {
  const {ctx,state}=await setup(t);
  ctx.dialog.accountForeground=true;
  await login();
  const fetch=ctx.http.fetch;
  const payouts=[], quota=new Map();
  const options={lost:false, target:72001, queries:0};
  ctx.http.fetch=async(url,init)=>{
    const headers=new Headers(init.headers);
    const owner=/1&_token=(\d+)&/.exec(headers.get('cookie'))?.[1];
    if(url.endsWith('/config')){
      options.queries++;
      const balance=quota.get(owner)??100;
      return Response.json({ret:0,data:{newDevice:responses.newDevice,availableListenDuration:balances[balance]}});
    }
    if(url.startsWith('https://m.ximalaya.com/lite-earn/ting/welfare/rewardDuration/ts-')){
      const r=JSON.parse(init.body);
      assert.equal(init.method,'POST');
      assert.equal(init.redirect,'error');
      assert.equal(init.sensitive,true);
      assert.equal(String(r.uid),owner);
      assert.equal(r.ts,state.now);
      assert.match(r.requestId,/^[a-f0-9-]{36}$/);
      assert.ok(r.ticket.startsWith('TAC'));
      assert.match(r.signature,/^[a-f0-9]{32}$/);
      assert.equal(init.signal.aborted,false);
      const key=createHash('sha256').update(owner).digest('hex');
      assert.equal(JSON.parse(await readFile(join(ctx.dataDir,'listen-claim-'+key+'.json'),'utf8')),true);
      payouts.push(owner);
      if(options.lost)throw new Error('模拟响应丢失');
      quota.set(owner,options.target);
      return Response.json({data:{success:true}});
    }
    return fetch(url,init);
  };
  const form=async name=>(await manage()).find(c=>c.id.startsWith('listen-'+name+'-'));
  const run=async name=>dialog('submit',{},(await form(name)).id);
  const tick=async(signal=new AbortController().signal)=>plugin.account.onForeground({signal});
  return {ctx,state,quota,payouts,options,form,run,tick};
}

test('账号管理与会员中心共用余额、查询和领取。结果不明确时重启仍暂停，核对后才可再领',async t=>{
  const {ctx,payouts,form,run,tick,options}=await rewardsFixture(t);
  assert.equal((await form('query')).direct,true);
  const enable=await form('on');
  assert.equal(enable.toggleValue,false);
  assert.equal(enable.direct,undefined);
  assert.match(enable.description,/前台.*所有已保存账号.*结果不明.*暂停/);
  assert.equal((await form('claim')).direct,undefined);
  assert.equal((await run('query')).message,'听时余额 1 分 40 秒');
  const [, ,rewards]=await membership();
  assert.equal(rewards.subtitle,null);
  assert.ok(rewards.children.some(c=>c.label==='领取听时'));
  assert.ok(rewards.children.at(-1).text.includes(enable.description));
  assert.equal((await plugin.account.getState()).foregroundIntervalSeconds,undefined);
  await tick();
  assert.equal(payouts.length,0);
  options.lost=true;
  const old=(await form('claim')).id;
  assert.equal((await dialog('submit',{},old)).state,'error');
  assert.equal((await dialog('submit',{},old)).state,'error');
  assert.equal(payouts.length,1);
  await plugin.activate(ctx);
  assert.equal(await form('claim'),undefined);
  const [, ,paused]=await membership();
  assert.match(paused.subtitle,/暂停.*官方 App 核对余额/);
  assert.equal(paused.children[0].label,'核对后恢复领取');
  assert.equal(paused.children[0].direct,undefined);
  assert.equal((await run('resume')).state,'done');
  assert.equal(payouts.length,1);
  options.lost=false;
  assert.match((await run('claim')).message,/20 小时 1 秒/);
  assert.equal(payouts.length,2);
  await useCookie('23456789');
  assert.equal((await dialog('submit',{},old)).state,'error');
  assert.equal(payouts.length,2);
});

test('区分零听时与查询失败，并保留查询和账号管理入口',async t=>{
  const {ctx,quota,payouts}=await rewardsFixture(t);
  quota.set('12345678',0);
  assert.equal((await membership())[0].details[0].value,'0 秒');
  const transport=ctx.http.fetch;
  ctx.http.fetch=(url,init)=>url.endsWith('/config') ? Promise.reject(new Error('offline')) : transport(url,init);
  const [card,query,,accounts]=await membership();
  assert.equal(card.details[0].value,'暂时无法查询');
  assert.equal(query.direct,true);
  assert.ok(accounts.children.some(c=>c.id==='member-logout'));
  assert.equal(payouts.length,0);
});

test('自动领取只在前台执行，5 分钟内去重，按账号检查和暂停，关闭后重启不领取',async t=>{
  const {ctx,state,quota,payouts,options,run,tick,form}=await rewardsFixture(t);
  await useCookie('23456789');
  assert.equal((await run('on')).state,'done');
  const disable=await form('off');
  assert.equal(disable.toggleValue,true);
  assert.equal(disable.direct,true);
  const instructions=(await membership())[2].children.at(-1).text;
  assert.ok(instructions.includes(disable.description));
  assert.match(instructions,/前台.*所有已保存账号.*结果不明.*暂停/);
  await plugin.activate(ctx);
  assert.equal((await plugin.account.getState()).foregroundIntervalSeconds,300);
  // 两次检查相距五分钟，合成的同一份余额响应须在前后各三分钟有效期内。
  state.now-=150000;
  await tick(AbortSignal.abort());
  assert.equal(payouts.length,0);
  await Promise.all([tick(),tick()]);
  assert.deepEqual(payouts,['23456789','12345678']);
  quota.clear();
  await tick();
  assert.equal(payouts.length,2);
  state.now+=300000;
  quota.set('23456789',72001);
  options.target=100;
  await tick();
  assert.deepEqual(payouts,['23456789','12345678','12345678']);
  await plugin.activate(ctx);
  options.lost=true;
  await tick();
  await plugin.activate(ctx);
  await tick();
  assert.equal(payouts.length,4);
  assert.equal((await run('off')).state,'done');
  await plugin.activate(ctx);
  quota.clear();
  await tick();
  assert.equal(payouts.length,4);
});

test('扣时未对平时不能领取或自动改变余额',async t=>{
  const {ctx,meter,prepare}=await usageFixture(t);
  const send=await prepare();
  await send('open');
  meter.lost=true;
  await send('settle',1100);
  await send('close',1100);
  let credits=0;
  const fetch=ctx.http.fetch;
  ctx.http.fetch=async (url,init)=>{
    if(url.startsWith('https://m.ximalaya.com/'))credits++;
    return fetch(url,init);
  };
  const claim=(await manage()).find(c=>c.label==='领取听时');
  assert.equal((await dialog('submit',{},claim.id)).state,'error');
  assert.equal(credits,0);
});

async function usageFixture(t) {
  const {ctx,state}=await setup(t);
  await login();
  state.payload='locked';
  const fetch=ctx.http.fetch;
  const meter={balance:100,reports:[],owners:[],lost:false,charged:true,queries:0,device:false,info:[]};
  ctx.http.fetch=async (url,init)=>{
    if(url.endsWith('/baseInfo')) meter.info.push(JSON.parse(init.body).data);
    if(!url.endsWith('/config')&&!url.endsWith('/report'))return fetch(url,init);
    assert.equal(init.sensitive,true);
    assert.equal(init.redirect,'error');
    const body=JSON.parse(init.body);
    assert.match(body.signature,/^[0-9a-f]{32}$/);
    if(url.endsWith('/report')){
      assert.ok((await readdir(ctx.dataDir)).some(path=>path.startsWith('usage-')));
      const path=(await readdir(ctx.dataDir)).find(path=>path.startsWith('usage-'));
      const journal=JSON.parse(await readFile(join(ctx.dataDir,path),'utf8'));
      assert.equal(journal.pending,Number(body.duration));
      assert.equal(journal.before,meter.balance);
      meter.reports.push(body.duration);
      meter.owners.push(new Headers(init.headers).get('cookie').match(/1&_token=(\d+)&/)[1]);
      if(meter.charged) meter.balance-=Number(body.duration);
      if(meter.lost) throw new Error('模拟结算响应丢失');
      return Response.json({ret:0,data:{availableListenDuration:balances[meter.balance]}});
    }
    meter.queries++;
    return Response.json({ret:0,data:{newDevice:meter.device ? balances.true:responses.newDevice,
      availableListenDuration:balances[meter.balance]}});
  };
  async function prepare(session=playbackSession) {
    const result=await plugin.getContent({...content,playbackSession:session});
    const {scope}=result.audioUsage;
    return (action,playedMs=0)=>plugin.audioUsage({session,scope,action,playedMs});
  }
  return {ctx,state,meter,prepare};
}

test('听时播放需播放器协商、二次逐集授权和明确打开，同一累计值只扣一次',async t=>{
  const {meter,state,prepare}=await usageFixture(t);
  assert.deepEqual((await plugin.getChapters({...content,supportsAudioUsage:true})).items.map(c=>c.isLocked),[false,null]);
  await assert.rejects(plugin.getContent(content),/完整收听/);
  assert.equal(meter.queries,0);
  const send=await prepare();
  assert.notEqual(meter.info.at(-1),meter.info.at(-2));
  assert.equal((await send('settle',5000)).status,'stop');
  assert.deepEqual(meter.reports,[]);
  assert.equal((await send('open')).remainingMs,100000);
  assert.equal((await send('sample',5500)).remainingMs,94500);
  assert.deepEqual(meter.reports,[]);
  const replies=await Promise.all([send('settle',5500),send('settle',5500)]);
  assert.deepEqual(replies.map(r=>r.remainingMs),[94500,94500]);
  assert.deepEqual(meter.reports,['5']);
  assert.equal((await send('sample',5200)).status,'stop');
  assert.equal((await send('close',6100)).status,'ok');
  assert.deepEqual(meter.reports,['5','1']);
  assert.equal((await send('close',6100)).status,'stop');
  state.payload='full';
  assert.equal((await plugin.getContent({...content,playbackSession})).audioUsage,undefined);
  assert.deepEqual(meter.reports,['5','1']);
});

test('切换账号后只为原账号结算已播放的内容，零头不带入新账号',async t=>{
  const {meter,prepare}=await usageFixture(t);
  const first=await prepare();
  await first('open');
  await first('sample',5500);
  const cookie=cookieFor('23456789').replace('synthetic_', 'synthetic_session_');
  assert.equal((await dialog('submit',{cookie},'member-cookie')).accountChanged,true);
  assert.equal((await first('close',5500)).status,'ok');
  assert.deepEqual(meter.owners,['12345678']);
  assert.deepEqual(meter.reports,['5']);
  const second=await prepare('second_player_session_01');
  assert.equal((await second('open')).remainingMs,95000);
  assert.equal((await first('close',5500)).status,'stop');
  assert.equal((await second('close')).status,'ok');
  assert.deepEqual(meter.reports,['5']);
});

test('听时台账无法写入时停止且不调用扣时接口',async t=>{
  const {ctx,meter,prepare}=await usageFixture(t);
  const send=await prepare();
  assert.equal((await send('open')).status,'ok');
  const key=createHash('sha256').update('12345678').digest('hex');
  await mkdir(join(ctx.dataDir,'usage-'+key+'.json'));
  assert.equal((await send('settle',5000)).status,'stop');
  assert.equal((await send('close',5000)).status,'stop');
  assert.deepEqual(meter.reports,[]);
});

test('异步扣时结果不明时不重发，重启仅在余额对平后恢复',async t=>{
  const {ctx,meter,prepare}=await usageFixture(t);
  const send=await prepare();
  await send('open');
  meter.lost=true;
  assert.match((await send('settle',1100)).message,/核对/);
  assert.equal((await send('close',1100)).status,'stop');
  assert.equal(meter.balance,99);
  await plugin.activate(ctx);
  meter.balance=100;
  const retry=await prepare();
  assert.match((await retry('open')).message,/核对/);
  assert.deepEqual(meter.reports,['1']);
  meter.balance=99;
  const recover=await prepare();
  assert.equal((await recover('open')).remainingMs,98900);
  assert.equal((await recover('close')).status,'ok');
  assert.deepEqual(meter.reports,['1']);
});

test('免扣时段、余额耗尽、新设备和不允许的试听',async t=>{
  const {meter,prepare,state}=await usageFixture(t);
  meter.balance=72001;
  const free=await prepare();
  assert.equal((await free('open')).remainingMs,null);
  await free('close',10000);
  assert.deepEqual(meter.reports,[]);
  meter.balance=1;
  const last=await prepare();
  assert.equal((await last('open')).remainingMs,1000);
  assert.equal((await last('sample',1050)).status,'stop');
  await last('close',1050);
  assert.deepEqual(meter.reports,['1']);
  await assert.rejects(prepare(),/听时不足/);
  meter.device=true;
  const fresh=await prepare();
  assert.equal((await fresh('open')).remainingMs,null);
  await fresh('close');
  state.payload='trial';
  await assert.rejects(prepare(),/完整收听/);
  assert.deepEqual(meter.reports,['1']);
});

test('登录后目录未知权限留待逐集校验，拒绝试听、冲突、错集、删除和缺失授权',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  const fetch=ctx.http.fetch;
  let anonymous=0,paid=0;
  ctx.http.fetch=async(url,init)=>{
    if(url.includes('/album/track/v2')){
      const list=[{}, {isTrial:true}, {isNoCopyright:true}, {isDeleted:true}, {isPublic:false},
        {isAuthorized:true,is_authorized:false}, {isAuthorized:false}, {isAuthorized:true}]
        .map((fields,i)=>({...fixtureTrack,trackId:i+1,...fields}));
      return Response.json({ret:0,data:{pageSize:200,pageId:1,totalCount:list.length,list}});
    }
    if(url.includes('/mobile/track/1')) {
      anonymous++;
      return Response.json({ret:0,...fixtureTrack,isPaid:false,isFree:true,playUrl64:'https://audio.xmcdn.com/group1/1.mp3'});
    }
    if(url.includes('/mobile/track/pay/')) paid++;
    return fetch(url,init);
  };
  assert.deepEqual((await plugin.getChapters(content)).items.map(t=>t.isLocked),[null,true,true,true,true,true,true,false]);
  for(const payload of ['unknown','trial','wrong','locked']){
    state.payload=payload;
    await assert.rejects(plugin.getContent(content),/完整收听/);
  }
  assert.equal(anonymous,0);
  assert.equal(paid,0);
  assert.equal(state.proxies.length,0);
  state.payload='full';
  await plugin.getContent(content);
  assert.equal(state.proxies.length,1);
});

test('会员授权、已购音源和资料按原包使用对应请求头，备用音质与无音质后缀的公开地址可用',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  const fetch=ctx.http.fetch;
  const requests=[];
  const paid={ret:0,trackId:1,albumId:31,isPaid:true,isAuthorized:true,domain:'https://audio.xmcdn.com',
    apiVersion:'1.2.3',duration:60,fileId:responses.paidFile,ep:responses.paidDescriptor};
  let extra={};
  ctx.http.fetch=async(url,init)=>{
    requests.push({url:new URL(url),headers:new Headers(init.headers),init});
    if(url.includes('/mobile/track/pay/')) return Response.json({...paid,...extra});
    return fetch(url,init);
  };
  await plugin.account.getState();
  await plugin.getChapters(content);
  state.payload='mixed';
  assert.equal((await plugin.getContent(content)).media.mimeType,'audio/mp4');
  assert.equal(state.proxies[0].url,'https://audio.xmcdn.com/b.m4a');
  state.payload='free';
  assert.equal((await plugin.getContent(content)).media.mimeType,null);
  assert.equal(state.proxies[1].url,'https://mobile.ximalaya.com/mobile/redirect/free/play/1');
  state.payload='paid';
  const {media}=await plugin.getContent(content);
  assert.equal(media.resourcePolicy,'sessionOnly');
  assert.equal(media.mimeType,'audio/mpeg');
  assert.doesNotMatch(JSON.stringify(media),/synthetic_session|12345678|buy_key|sign=/);
  const download=new URL(state.proxies[2].url);
  assert.equal(download.origin+download.pathname,'https://audio.xmcdn.com/download/1.2.3/group1/book.mp3');
  assert.equal(download.searchParams.get('uid'),'12345678');
  assert.equal(download.searchParams.get('duration'),'60');
  assert.equal(requests.length,7);
  for(const {url,headers,init} of requests){
    assert.equal(init.sensitive,true);
    assert.equal(init.redirect,'error');
    assert.equal(headers.get('cookie'),requests[0].headers.get('cookie'));
    assert.match(headers.get('cookie'),/synthetic_session/);
    const base=url.pathname.endsWith('/baseInfo'),payment=url.hostname==='mpaywsa.ximalaya.com';
    assert.equal(headers.get('user-agent'),base||payment?'ting_3.4.10.3(Android,30)':'Mozilla/5.0');
    if(base) {
      assert.equal(init.method,'POST');
      assert.match(headers.get('x-tk'),/^TAC[A-Za-z0-9_-]+$/);
      assert.deepEqual(JSON.parse(init.body),{data:responses.request});
    } else if(payment) {
      assert.equal(init.method,'GET');
      assert.equal(url.pathname+url.search,'/mobile/track/pay/1/ts-1800000000000?device=android');
      assert.equal(headers.has('x-tk'),false);
    } else assert.equal(headers.get('referer'),'https://www.ximalaya.com/');
  }
  assert.ok(state.proxies.every(r=>!new Headers(r.headers).has('cookie')&&!new Headers(r.headers).has('x-tk')));
  for(extra of [{ret:403},{isAuthorized:false},{isTrial:true},{albumId:32},{domain:'https://example.org'},{duration:0}]){
    await assert.rejects(plugin.getContent(content),/权限|完整音频/);
  }
  assert.equal(state.proxies.length,3);
  assert.equal(requests.some(r=>r.url.pathname.endsWith('/track/1')),false);
});

test('授权接口不可用时只尝试独立匿名公开整集，失败保留原始授权提示',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  const fetch=ctx.http.fetch;
  const anonymous=[];
  let extra;
  ctx.http.fetch=async(url,init)=>{
    if(url.endsWith('/baseInfo')) return Response.json({ret:726});
    if(url.includes('/mobile/track/1')){
      anonymous.push(new Headers(init.headers));
      if(extra===null) throw new Error('匿名请求失败');
      return Response.json({ret:0,albumId:31,trackId:1,isPaid:false,isAuthorized:false,isFree:true,
        playUrl64:'http://audio.xmcdn.com/a.mp3',...extra});
    }
    return fetch(url,init);
  };
  await plugin.getContent(content);
  assert.equal(state.proxies[0].url,'https://audio.xmcdn.com/a.mp3');
  for(extra of [null,{isPaid:true,isAuthorized:true},{isTrial:true},{isDeleted:true},{isPublic:false},{isFree:false,isAuthorized:true},
      {isFree:false,isAuthorized:false},{albumId:44},{ret:924},{playUrl64:'https://example.org/1.mp3'}]){
    await assert.rejects(plugin.getContent(content),/有权限的账号/);
  }
  assert.equal(anonymous.length,11);
  assert.ok(anonymous.every(h=>!h.has('cookie')&&!h.has('x-tk')));
  assert.equal(state.proxies.length,1);
});

test('退出后即使在途授权成功也不登记音频或发起匿名回退',async t=>{
  const {ctx,state}=await setup(t);
  await login();
  const fetch=ctx.http.fetch;
  const started=Promise.withResolvers(),resume=Promise.withResolvers();
  let anonymous=0;
  ctx.http.fetch=async(url,init)=>{
    if(url.endsWith('/baseInfo')) {started.resolve(); await resume.promise;}
    if(url.includes('/mobile/track/1')) anonymous++;
    return fetch(url,init);
  };
  const pending=plugin.getContent(content);
  await started.promise;
  await dialog('submit',{},'member-logout');
  resume.resolve();
  await assert.rejects(pending,/登录状态已变化/);
  assert.equal(anonymous,0);
  assert.equal(state.proxies.length,0);
});
