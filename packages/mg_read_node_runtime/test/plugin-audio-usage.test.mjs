/** Real installer and dispatch. Nothing in this test debits a service. */
import assert from 'node:assert/strict';
import {mkdtemp,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import test from 'node:test';
import {PluginInstaller,PluginManager} from '../dist/index.js';
import {parseDiscoverParams,parseContentParams} from '../dist/plugin-content-request.js';
import {validateContentResult} from '../dist/plugin-content-validation.js';

const id='org.test.audio-usage';
const session='play-session-0123456',scope='usage-scope-01234567';
const control={pluginId:id,target:null,cursor:null,collectionId:null,pageSize:1};
const event={session,scope,action:'open',playedMs:0};
const offer={scope,notice:'请确认使用听时',remainingMs:5000};
const content={chapterId:'track',title:null,updatedAt:null,contentKind:'audio',pages:[],text:null,
  media:{resourceType:'audio',url:'http://127.0.0.1:1234/v1/source-resource/abcdefghijklmnop',resourcePolicy:'sessionOnly',
  expiresAt:null,mimeType:null,headers:{}}};

test('audio usage events are private, bounded and disjoint from interactive forms',()=>{
  for(const change of [{scope:'short'},{action:'pay'},{playedMs:1},{playedMs:-1},{playedMs:0.5},{credential:'invalid'}]){
    assert.throws(()=>parseDiscoverParams({...control,audioUsage:{...event,...change}}));
  }
  for(const change of [{target:'x'},{accountAction:'state'},{dialog:{action:'cancel',values:{},id:'a'}}]){
    assert.throws(()=>parseDiscoverParams({...control,...change,audioUsage:event}));
  }
  assert.throws(()=>parseContentParams({pluginId:id,id:'book',chapterId:'track',playbackSession:42}));
  for(const change of [{remainingMs:-1},{notice:'\nunsafe'},{credentials:'invalid'}]){
    assert.throws(()=>validateContentResult(id,'Audio',{...content,audioUsage:{...offer,...change}}));
  }
  assert.throws(()=>validateContentResult(id,'Audio',{...content,contentKind:'video',audioUsage:offer}));
});

test('only the player opts in, events call the dedicated export and never appear in logs',async t=>{
  const root=await mkdtemp(join(tmpdir(),'mg-usage-'));
  t.after(()=>rm(root,{recursive:true,force:true}));
  const metadata={id,displayName:'Audio',version:'1.0.0',pluginApi:1,sourceUrl:'https://example.org/',contentKinds:['audio']};
  const file=join(root,'source.mgplugin.js');
  const entry='/* @mgread-source-v1\n'+JSON.stringify(metadata)+'\n*/\n'+
    'export function activate(){} export function search(){} export function getDetail(){} export function getChapters(){}'+
    'export function discover(){throw Error("form invoked");}'+
    'export function getContent({playbackSession}){return {...'+JSON.stringify(content)+',...(playbackSession?{audioUsage:'+JSON.stringify(offer)+'}:{})}}'+
    'export async function audioUsage(e){return {status:e.playedMs===7?"invalid":"ok",remainingMs:5000-e.playedMs,message:null}}';
  await writeFile(file,entry);
  await new PluginInstaller(root).installArtifact(file);
  const logs=[];
  const manager=new PluginManager(root,{debugLogEnabled:()=>true,events:e=>logs.push(e)});
  t.after(()=>manager.close());
  const call=(method,request)=>manager[method](id,request,new AbortController().signal,String(Date.now()+10000));
  const contentCall=extra=>call('getContent',parseContentParams({pluginId:id,id:'book',chapterId:'track',...extra}).request);
  const send=audioUsage=>call('discover',parseDiscoverParams({...control,audioUsage}).request);
  assert.equal((await contentCall({})).audioUsage,undefined);
  assert.deepEqual((await contentCall({playbackSession:session})).audioUsage,offer);
  assert.equal((await send(event)).audioUsageReply.status,'ok');
  assert.equal((await send({...event,action:'settle',playedMs:1000})).audioUsageReply.remainingMs,4000);
  await assert.rejects(send({...event,action:'sample',playedMs:7}),e=>e.code==='plugin_invalid_response');
  assert.ok(![session,scope,'playedMs'].some(value=>JSON.stringify(logs).includes(value)));
});
