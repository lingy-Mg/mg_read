import test from 'node:test';
import assert from 'node:assert/strict';
import { AsyncLocalStorage } from 'node:async_hooks';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { openWebDialog } from '../dist/plugin-web-dialog.js';
import { parseDiscoverParams } from '../dist/plugin-content-request.js';
import { validateDiscoverResult } from '../dist/plugin-content-discovery.js';
import { invokeLoadedPluginContent } from '../dist/plugin-content-invocation.js';
import { createPluginContext } from '../dist/plugin-manager-context.js';

const source = {id:'org.example.login', displayName:'测试来源', version:'1.0.0'};
const form = {id:'login',type:'formDialog',label:'登录',title:'验证',description:null,submitLabel:'提交',requestLabel:'发送',
  fields:[{id:'phone',kind:'phone',label:'手机号',maxLength:16}]};
const dialog = {id:'login',action:'request',values:{phone:'12345678901'}};
const params = {pluginId:source.id,target:null,cursor:null,collectionId:null,pageSize:20,dialog};
const reply = {kind:'document',document:{components:[]},dialogReply:{state:'stay',message:'完成',retryAfterSeconds:20}};
const check = value=>validateDiscoverResult(source.id,source.displayName,value);

test('dialog payloads validate independently from discovery navigation and ordinary input',()=>{
  const validate = form=>check({kind:'document',document:{components:[form]}});
  assert.deepEqual(validate(form).document.components[0],form);
  const toggle={...form,requestLabel:null,fields:[],toggleValue:false};
  assert.deepEqual(validate(toggle).document.components[0],toggle);
  const direct={...toggle,toggleValue:true,direct:true};
  assert.deepEqual(validate(direct).document.components[0],direct);
  for(const bad of [{...toggle,toggleValue:1},{...toggle,direct:'yes'},{...form,direct:true},{...form,toggleValue:true}]) {
    assert.throws(()=>validate(bad));
  }
  assert.deepEqual(check(reply).dialogReply,reply.dialogReply);
  const password={...form,requestLabel:null,fields:[{id:'secret',label:'凭据',kind:'password',maxLength:16384}]};
  assert.deepEqual(validate(password).document.components[0],password);
  assert.throws(()=>validate({...password,requestLabel:'不适用'}));
  const submit=size=>parseDiscoverParams({...params,dialog:{id:'login',action:'submit',values:{secret:'x'.repeat(size)}}});
  assert.equal(submit(16384).request.dialog.values.secret.length,16384);
  assert.throws(()=>submit(16385));
  assert.throws(()=>check({...reply,dialogReply:{...reply.dialogReply,accountChanged:true}}));
  assert.equal(check({...reply,dialogReply:{...reply.dialogReply,state:'done',accountChanged:true}}).dialogReply.accountChanged,true);
  assert.ok(Object.isFrozen(parseDiscoverParams(params).request.dialog.values));
  for(const fields of [[],[...form.fields,...form.fields],[{...form.fields[0],maxLength:1025}],[{...form.fields[0],kind:'url'}]]) {
    assert.throws(()=>validate({...form,fields}));
  }
  for(const patch of [{target:'private'},{accountAction:'state'},{cursor:'abc',collectionId:'feed'},
    {dialog:{...dialog,action:'cancel'}},{dialog:{...dialog,values:{code:2}}},
    {dialog:{...dialog,values:{field:'x'.repeat(1025)}}}]) assert.throws(()=>parseDiscoverParams({...params,...patch}));
  assert.throws(()=>check({...reply,dialogReply:{...reply.dialogReply,retryAfterSeconds:3601}}));
});

test('visible dialog receives one bounded result only from its own origin, closes on return, cancel, failure and abort',async()=>{
  for(const state of ['done','cancel','error','abort','oversize']){
    const abort = new AbortController();
    const calls=[];
    const provider={async request(req){
      calls.push(req.operation);
      assert.notEqual(req.pluginId,source.id);
      if (req.operation==='page.close') assert.equal(req.clearAccount,true);
      if (req.operation==='page.open') assert.equal(req.visible,true);
      if (req.operation==='page.navigate') {
        const {origin} = new URL(req.url);
        const page=await fetch(req.url);
        assert.equal(page.headers.get('cache-control'),'no-store');
        assert.match(await page.text(),/mgreadDialog/);
        assert.equal((await fetch(req.url)).status,403);
        const post=(origin,value)=>fetch(req.url,{method:'POST',headers:{origin,'content-type':'application/json'},
          body:JSON.stringify({state,value})});
        assert.equal((await post('https://external.example',{})).status,403);
        if (state==='abort') abort.abort();
        else await post(origin,{answer:state==='oversize'?'x'.repeat(33000):'sample'});
      }
      return {};
    }};
    const task=openWebDialog({title:'验证',html:'<!doctype html><p>测试</p>',timeoutMs:5000},
      source,provider,{signal:abort.signal,deadlineUnixMs:String(Date.now()+10000)});
    if (state==='done') assert.deepEqual(await task,{answer:'sample'});
    else if (state==='cancel') assert.equal(await task,null);
    else await assert.rejects(task);
    assert.equal(calls.at(-1),'page.close');
  }
});

test('Android verification uses one cancellable window and never opens an account profile', async () => {
  for (const mode of ['done','dismiss','fail','timeout','cancel']) {
    const caller = new AbortController();
    const calls = [];
    const provider = {async request(req) {
      calls.push(req);
      if (mode === 'dismiss') return {dismissed:true};
      if (mode === 'fail') return {__mgreadBrowserSessionError:'unsupported'};
      if (mode === 'timeout') return {__mgreadBrowserSessionError:'timeout'};
      if (mode === 'cancel') caller.abort();
      else {
        const {origin} = new URL(req.dialogUrl);
        const page = await fetch(req.dialogUrl);
        assert.match(await page.text(),/mgreadDialog/);
        await fetch(req.dialogUrl,{method:'POST',headers:{origin,'content-type':'application/json'},
          body:JSON.stringify({state:'done',value:{answer:42}})});
      }
      if (!req.signal.aborted) await new Promise(resolve => req.signal.addEventListener('abort',resolve,{once:true}));
      return {dismissed:true};
    }};
    const task = openWebDialog({title:'验证',html:'<!doctype html><p>验证</p>',timeoutMs:4000},source,provider,
      {signal:caller.signal,deadlineUnixMs:String(Date.now()+10000)},'android');
    if (mode === 'done') assert.deepEqual(await task,{answer:42});
    else if (mode === 'dismiss') assert.equal(await task,null);
    else await assert.rejects(task,{code:mode === 'fail' ? 'plugin_execution_failed' : 'timeout'});
    assert.equal(calls.length,1);
    assert.match(calls[0].pluginId,/^mgdialog_[a-f0-9]{32}$/);
    assert.match(calls[0].dialogUrl,/^http:\/\/127\.0\.0\.1:\d+\/[a-f0-9]{48}$/);
    assert.equal(calls[0].operation,'page.open');
    assert.equal(calls[0].visible,true);
    assert.equal(calls[0].signal.aborted,true);
  }
});

test('dialog action suppresses debug previews and raw exceptions, web dialogs cannot run during background discovery',async t=>{
  const root = await mkdtemp(join(tmpdir(),'source-dialog-'));
  t.after(()=>rm(root,{force:true,recursive:true}));
  const invocationScope=new AsyncLocalStorage();
  const logs=[];
  const events=event=>logs.push(event);
  const scope = {deadlineUnixMs:String(Date.now()+10000),signal:new AbortController().signal};
  const context=await createPluginContext({descriptor:source,dataRoot:root,events,debugLogEnabled:()=>true,
    invocationScope:()=>invocationScope.getStore(),browserSession:{request(){assert.fail();}},
    http:{async fetch(input,init){assert.equal(init.sensitive,undefined);return new Response('synthetic-sms');}}});
  await invocationScope.run(scope,async()=>{
    assert.throws(()=>context.dialog.openWebView({title:'unwanted',html:'x'}));
    await context.http.fetch('https://service.example',{sensitive:true,headers:{cookie:'synthetic-secret'}});
  });
  const run=discover=>invokeLoadedPluginContent({...scope,events,operation:'discover',pluginId:source.id,
    plugin:{descriptor:source,module:{discover}},snapshot:{enabled:true},debugLogEnabled:()=>true,
    invocationScope,request:parseDiscoverParams(params).request,validate:validateDiscoverResult});
  const result=await run(async({dialog})=>{
    assert.equal(dialog.values.phone,'12345678901');
    context.log.info('synthetic-secret');
    await context.http.fetch('https://service.example',{body:dialog.values.phone});
    return reply;
  });
  assert.equal(result.dialogReply.state,'stay');
  await assert.rejects(run(()=>{throw new Error('synthetic-secret');}),error=>!JSON.stringify(error).includes('synthetic-secret'));
  assert.doesNotMatch(JSON.stringify(logs),/12345678901|synthetic|plugin_log_emitted/);
});
