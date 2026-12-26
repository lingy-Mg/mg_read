/** Offline contract for the actual installer, catalog, source API and browser host. */
import assert from "node:assert/strict";
import { mkdtemp, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { PluginInstaller, PluginManager } from "../dist/index.js";
import { parseDiscoverParams } from "../dist/plugin-content-request.js";

const id = "org.test.account";
const site = "https://reader.example/";
const metadata = {
  id, displayName: "阅读站", version: "1.0.0", pluginApi: 1, sourceUrl: site, contentKinds: ["novel"],
  account: { version: 1, loginUrl: site, reads: [{id: "me", method: "GET", url: site + "me"}] },
  navigation: {bottom: [{id: "shelf", label: "云书架", icon: "books", insertBefore: "profile",
    visibleWhen: "active", page: {kind: "account", target: "shelf"}}]},
};
const entry = `
let ctx;
export function activate(c) { ctx=c }
export function discover(){ return ctx.account.session.fetch({id:'me'}); }
export function search(){} export function getChapters(){} export function getContent(){} export function getDetail(){}
export const account = {
  async getState() {
    const {body} = await ctx.account.session.fetch({id:"me"});
    ctx.log.info(body);
    return {status:"signedIn",components:[{type:"profileCard",id:"user",name:body,subtitle:null,badge:null,avatarUrl:null,details:[]}],
      entries:[{id:"saved",label:"我的收藏",icon:"star",target:"favorites",count:0}]};
  },
  async getPage({target}) {
    if (target === 'invalid') return ctx.account.session.fetch({id:'undeclared'});
    return {kind:'document',document:{components:[{type:"text",text:"private-content",id:"shelf"}]}};
  }
};`;

test("form accounts share discover actions without a website identity or implicit browser permissions",async t=>{
  const root=await mkdtemp(join(tmpdir(),"mgread-form-"));
  const file=join(root,"source.mgplugin.js");
  t.after(()=>rm(root,{recursive:true,force:true}));
  const installer = new PluginInstaller(root);
  const config = {...metadata,account:{version:1,mode:"form"}};
  const encode = data => '/* @mgread-source-v1\n'+JSON.stringify(data)+'\n*/\n'+`
    let active=false, entries=[];
    export function activate(ctx){if(ctx.account || !ctx.dialog)throw new Error();}
    export function search(){} export function getChapters(){} export function getContent(){} export function getDetail(){}
    export function discover({dialog}){
      active = dialog.id !== 'logout';
      entries = dialog.id === 'invalid'
        ? [{id:'bad/path',label:'不应显示',target:'bad'}]
        : dialog.id === 'duplicate'
        ? [{id:'one',label:'甲',target:'first'},{id:'two',label:'乙',target:'first'}]
        : dialog.id === 'empty' ? [] : [{id:'member',label:'会员中心',target:'center',icon:'star'}];
      return {kind:'document',document:{components:[]},dialogReply:{state:'done',message:'已完成',retryAfterSeconds:0}};
    }
    export const account={
      async getState(){return {status:active?'signedIn':'signedOut',entries,components:[{
        type:'formDialog',id:active?'logout':'login',label:'账号',title:'确认',fields:[],description:null,requestLabel:null,submitLabel:'完成'
      }]};},
      async getPage(){return {kind:'document',document:{components:[{id:'a',type:'text',text:'账户页'}]}};}
    };
  `;
  await writeFile(file,encode({...config,account:{...config.account,reads:metadata.account.reads}}));
  await assert.rejects(installer.installArtifact(file));
  await writeFile(file,encode(config));
  await installer.installArtifact(file);
  const manager=new PluginManager(root);
  t.after(()=>manager.close());
  const invoke = params => manager.discover(id,parseDiscoverParams({
    pluginId:id,target:null,pageSize:20,cursor:null,collectionId:null,...params,
  }).request,new AbortController().signal,String(Date.now()+5000));
  assert.equal((await manager.listInstalled())[0].account.mode,"form");
  assert.equal((await invoke({accountAction:"state"})).document.components[0].id,"login");
  await assert.rejects(invoke({accountAction:"login"}),e=>e.code==="unsupported");
  await assert.rejects(invoke({accountAction:"page",target:"shelf"}),e=>e.code==="interaction_required");
  await invoke({dialog:{id:"login",action:"submit",values:{}}});
  const mine = await invoke({accountAction:"state"});
  assert.equal(mine.accountStatus,"signedIn");
  assert.equal(mine.document.components[1].categories[0].target, "center");
  assert.equal((await invoke({accountAction:"page",target:"shelf"})).document.components[0].text,"账户页");
  await invoke({dialog:{id:"empty",action:"submit",values:{}}});
  assert.deepEqual((await invoke({accountAction:"state"})).document.components[1].categories,[]);
  for (const id of ["invalid","duplicate"]) {
    await invoke({dialog:{id,action:"submit",values:{}}});
    await assert.rejects(invoke({accountAction:"state"}),e=>e.code==="plugin_invalid_response");
  }
  await invoke({dialog:{id:"logout",action:"submit",values:{}}});
  assert.equal((await invoke({accountAction:"state"})).accountStatus,"signedOut");
});

test("account sessions survive restarts, reject unscoped requests and use a fresh profile after logout",async t=>{
  const root=await mkdtemp(join(tmpdir(),"mgread-account-"));
  const file=join(root,"source.mgplugin.js");
  t.after(()=>rm(root,{recursive:true,force:true}));
  const encode = data => '/* @mgread-source-v1\n'+JSON.stringify(data)+'\n*/\n'+entry;
  const installer = new PluginInstaller(root);
  await writeFile(file,encode({...metadata,account:{...metadata.account,loginUrl:'https://unrelated.example/'}}));
  await assert.rejects(installer.installArtifact(file));
  await writeFile(file,encode(metadata));
  await installer.installArtifact(file);
  const calls=[], events=[];
  const create=()=>new PluginManager(root,{debugLogEnabled:()=>true,events:e=>events.push(e),
    browserSession:{async request(r) {
      calls.push(r);
      if (r.operation==="request") return {version:1,status:200,headers:{},body:"private-name",finalUrl:r.url};
      return {};
    }}});
  let manager=create();
  t.after(()=>manager.close());
  const invoke = (accountAction,target=null)=>{
    const {request} = parseDiscoverParams({pluginId:id,target,pageSize:20,collectionId:null,cursor:null,
      ...(accountAction ? {accountAction} : {})});
    return manager.discover(id,request,new AbortController().signal,String(Date.now()+10000));
  };
  assert.equal((await manager.listInstalled())[0].navigation.bottom[0].label, "云书架");
  assert.equal((await invoke("state")).accountStatus,"signedOut");
  await assert.rejects(invoke("page","shelf"),e=>e.code==="interaction_required");
  await assert.rejects(invoke(null),e=>e.code==="invalid_request");
  assert.equal(calls.length,0);
  await invoke("login");
  assert.equal(calls.find(c=>c.operation==="page.navigate").url,site);
  const profile=calls[0].pluginId;
  assert.notEqual(profile,id);
  const mine = await invoke("state");
  assert.equal(mine.document.components[0].name,"private-name");
  assert.deepEqual(mine.document.components[1].categories[0], {
    id:"saved",title:"我的收藏",icon:"star",target:"favorites",count:0,url:null,
  });
  assert.equal((await invoke("page","shelf")).document.components[0].text,"private-content");
  await assert.rejects(invoke("page","invalid"),e=>e.code==="invalid_request");
  assert.ok(calls.every(c=>c.pluginId===profile));
  assert.ok(!JSON.stringify(events).includes("private-"));
  await invoke("close");
  assert.equal(calls.at(-1).operation, "page.hide");
  await manager.close();
  manager=create();
  assert.equal((await manager.listInstalled())[0].account.loginUrl,site);
  assert.equal((await invoke("state")).accountStatus,"signedIn");
  assert.equal(calls.at(-1).pluginId,profile);
  await invoke("logout");
  assert.equal(calls.at(-1).operation, "page.close");
  assert.equal(calls.at(-1).clearAccount, true);
  assert.equal((await invoke("state")).accountStatus,"signedOut");
  await invoke("login");
  assert.notEqual(calls.at(-1).pluginId,profile);
});
