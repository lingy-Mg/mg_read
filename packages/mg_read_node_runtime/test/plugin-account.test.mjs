/** Offline contract for the actual installer, catalog, source API and browser host. */
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { chmod, cp, mkdir, mkdtemp, readFile, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { PluginInstaller, PluginManager } from "../dist/index.js";
import { parseDiscoverParams } from "../dist/plugin-content-request.js";
import { readPluginProject } from "../dist/plugin-package.js";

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
    let active=false, entries=[], ticks=0, seconds;
    export function activate(ctx){if(ctx.account || !ctx.dialog)throw new Error();}
    export function search(){} export function getChapters(){} export function getContent(){} export function getDetail(){}
    export function discover({dialog}){
      active = dialog.id !== 'logout';
      seconds = dialog.id === 'fast' ? 60 : 300;
      entries = dialog.id === 'invalid'
        ? [{id:'bad/path',label:'不应显示',target:'bad'}]
        : dialog.id === 'duplicate'
        ? [{id:'one',label:'甲',target:'first'},{id:'two',label:'乙',target:'first'}]
        : dialog.id === 'empty' ? [] : [{id:'member',label:'会员中心',target:'center',icon:'star'}];
      return {kind:'document',document:{components:[]},dialogReply:{state:'done',message:'已完成',retryAfterSeconds:0}};
    }
    export const account={
      async onForeground({signal}){if(!signal || signal.aborted) throw new Error();ticks++},
      async getState(){return {status:active?'signedIn':'signedOut',entries,foregroundIntervalSeconds:active?seconds:undefined,components:[{
        type:'formDialog',id:active?'logout':'login',label:'账号',title:'确认',fields:[],description:ticks?'ok':null,requestLabel:null,submitLabel:'完成'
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
  await invoke({dialog:{id:"fast",action:"submit",values:{}}});
  await assert.rejects(invoke({accountAction:"state"}),e=>e.code==="plugin_invalid_response");
  await invoke({dialog:{id:"login",action:"submit",values:{}}});
  const selected=await invoke({accountAction:"state"});
  assert.equal(selected.foregroundIntervalSeconds,300);
  assert.equal(selected.document.components[0].description,null);
  await invoke({accountAction:"foreground"});
  assert.equal((await invoke({accountAction:"state"})).document.components[0].description,"ok");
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

// Run updates through the real installer and a fresh manager, retaining only
// files on disk. The fake website lets us check which profile made the request.
async function updateFixture(t) {
  const root = await mkdtemp(join(tmpdir(), "mgread-account-upgrade-"));
  const installer = new PluginInstaller(root);
  const file = join(root, "source.mgplugin.js");
  const calls = [];
  let manager;
  t.after(async () => {
    await manager?.close();
    await rm(root, { recursive: true, force: true });
  });
  async function start(version, account = metadata.account, developmentPluginRoot) {
    await manager?.close();
    if (version) {
      const descriptor = { ...metadata, version, account };
      await writeFile(file, "/* @mgread-source-v1\n" + JSON.stringify(descriptor) + "\n*/\n" +
        entry + "\n// changed implementation " + version);
      await installer.installArtifact(file);
    }
    manager = new PluginManager(root, { developmentPluginRoot, browserSession: { async request(r) {
      calls.push(r);
      if (r.operation !== "request") return {};
      return { version: 1, status: 200, headers: {}, body: "fixture", finalUrl: r.url };
    } } });
    const [installed] = await manager.listInstalled();
    if (version) assert.equal(installed.activeVersion, version);
    calls.length = 0;
  }
  const invoke = accountAction => manager.discover(id, parseDiscoverParams({
    pluginId: id, accountAction, target: null, pageSize: 10, collectionId: null, cursor: null,
  }).request, new AbortController().signal, String(Date.now() + 10000));
  return { root, calls, start, invoke };
}

const me = metadata.account.reads[0];
const shelf = { id: "shelf", method: "GET", url: site + "books" };
const withShelf = { ...metadata.account, reads: [me, shelf] };

test("upgrades reuse only the originally granted website and fixed GETs", async t => {
  const { start, invoke, calls } = await updateFixture(t);
  await start("1.0.0", withShelf);
  await invoke("login");
  const profile = calls[0].pluginId;
  await start("1.0.1", { ...withShelf, reads: [{ ...shelf, id: "saved" }, me] });
  assert.equal((await invoke("state")).accountStatus, "signedIn");
  assert.equal(calls[0].pluginId, profile);
  await start("1.0.2", { ...withShelf, loginUrl: site + "other" });
  assert.equal((await invoke("state")).accountStatus, "signedOut");
  assert.equal(calls.length, 0);
  await start("1.0.3");
  assert.equal((await invoke("state")).accountStatus, "signedIn");
  assert.equal(calls[0].pluginId, profile);
  await start("1.0.4", withShelf);
  assert.equal((await invoke("state")).accountStatus, "signedOut");
  await assert.rejects(invoke("page"), error => error.code === "interaction_required");
  assert.equal(calls.length, 0);
  await invoke("login");
  assert.notEqual(calls[0].pluginId, profile);
  await invoke("logout");
  await start("1.0.5");
  assert.equal((await invoke("state")).accountStatus, "signedOut");
  assert.equal(calls.length, 0);
});

async function writeLegacyGrant(root, oldRoot) {
  const { descriptor: old } = await readPluginProject(oldRoot);
  const bytes = await readFile(join(oldRoot, old.entry));
  const key = createHash("sha256").update(JSON.stringify([id, old.version, old.account])).update(bytes).digest("hex");
  const uuid = "a".repeat(32);
  const file = join(root, "plugin-accounts", id);
  await mkdir(join(root, "plugin-accounts"), { recursive: true });
  await writeFile(file, key + "/" + uuid);
  return "mgaccount_" + uuid;
}

test("an exact v1 grant survives an upgrade before the first v2 launch without granting new access", async t => {
  const { root, start, invoke, calls } = await updateFixture(t);
  await start("1.0.0");
  const oldRoot = join(root, "plugins", id, "versions", "1.0.0");
  const profile = await writeLegacyGrant(root, oldRoot);
  await start("1.0.1", withShelf);
  assert.equal((await invoke("state")).accountStatus, "signedOut");
  assert.equal(calls.length, 0);
  await start("1.0.2");
  assert.equal((await invoke("state")).accountStatus, "signedIn");
  assert.equal(calls[0].pluginId, profile);
  await rm(oldRoot, { recursive: true });
  await start("1.0.3");
  assert.equal((await invoke("state")).accountStatus, "signedIn");
  assert.equal(calls[0].pluginId, profile);
});

test("missing old code cannot establish a legacy grant", async t => {
  const { root, start, invoke, calls } = await updateFixture(t);
  await start("1.0.0");
  const oldRoot = join(root, "plugins", id, "versions", "1.0.0");
  await writeLegacyGrant(root, oldRoot);
  await start("1.0.1");
  await rm(oldRoot, { recursive: true });
  assert.equal((await invoke("state")).accountStatus, "signedOut");
  assert.equal(calls.length, 0);
});

test("a current legacy development grant migrates before a rebuild and stays separate from installed code", async t => {
  const { root, start, invoke, calls } = await updateFixture(t);
  await start("1.0.0");
  const sources = join(root, "sources");
  const project = join(sources, "fixture");
  await cp(join(root, "plugins", id, "versions", "1.0.0"), project, { recursive: true });
  const profile = await writeLegacyGrant(root, project);
  await start(null, undefined, sources);
  assert.equal((await invoke("state")).accountStatus, "signedIn");
  assert.equal(calls[0].pluginId, profile);
  const { descriptor } = await readPluginProject(project);
  // An installed fixture is read-only, a development build output is writable.
  await chmod(join(project, descriptor.entry), 0o600);
  await writeFile(join(project, descriptor.entry), entry + "\n// same-version development rebuild");
  await start(null, undefined, sources);
  assert.equal((await invoke("state")).accountStatus, "signedIn");
  assert.equal(calls[0].pluginId, profile);
  await start();
  assert.equal((await invoke("state")).accountStatus, "signedOut");
  assert.equal(calls.length, 0);
});
