import assert from'node:assert/strict';import test from'node:test';import*as plugin from'../dist/index.mjs';test('UAA comic API skips empty catalog entries and proxies stable chapter pages',async()=>{const resources=[];await plugin.activate({log:{info(){},warn(){}},resource:{proxy(v){resources.push(v);return`http://127.0.0.1/resource/${resources.length}`;}},http:{async fetch(input){const url=String(input);if(url.includes('/catalog/'))return Response.json({result:'success',model:{menus:[{id:'10000002',title:'第一话'}]}});if(url.includes('/chapter?'))return Response.json({result:'success',model:{title:'第一话',images:['https://img.example/1.jpg','https://img.example/2.webp']}});if(url.includes('/intro?'))return Response.json({result:'success',model:{id:'10000001',title:'测试漫画',authors:'作者',coverUrl:'https://img.example/cover.jpg',chapterCount:1}});return Response.json({result:'success',model:{data:[{id:'10000000',title:'暂未上线',chapterCount:0},{id:'10000001',title:'测试漫画',authors:'作者',coverUrl:'https://img.example/cover.jpg',chapterCount:1}],totalPage:1,totalCount:2}});}}});const listing=await plugin.discover({target:'channel:latest',cursor:null,collectionId:null,pageSize:5});const item=listing.document.components[0].children[0].items[0].content;assert.equal(item.id,'manga:10000001');const chapters=await plugin.getChapters({id:item.id});assert.equal(chapters.items[0].id,'manga:10000001:10000002');const content=await plugin.getContent({id:item.id,chapterId:chapters.items[0].id});assert.equal(content.pages.length,2);assert.equal(resources.filter(v=>v.kind==='image').length,3);});
test('marks registered-member chapters locked and surfaces the login gate',async()=>{const raised=[];await plugin.activate({log:{info(){},warn(){}},errors:{raise(error){raised.push(error);throw Object.assign(new Error(error.message),error);}},resource:{proxy(v){return v.url;}},http:{async fetch(input){const url=String(input);if(url.includes('/catalog/'))return Response.json({result:'success',model:{menus:[{id:'10000002',title:'第五话',member:1,vip:0}]}});return Response.json({result:'success',model:{title:'第五话',member:1,vip:0,msg:'请先登录',images:['https://img.example/locked.jpg']}});}}});const chapters=await plugin.getChapters({id:'manga:10000001'});assert.equal(chapters.items[0].isLocked,true);await assert.rejects(()=>plugin.getContent({id:'manga:10000001',chapterId:chapters.items[0].id}),error=>error.code==='source_access_blocked');assert.deepEqual(raised,[{code:'source_access_blocked',message:'请先登录',annotation:'该章节需要登录或会员权限。'}]);});

test('complete ranking arrays finish locally without requesting a duplicate second page',async()=>{
 const pages=[];await plugin.activate({log:{info(){}},resource:{proxy:r=>r.url},http:{fetch:async input=>{pages.push(new URL(input).searchParams.get('page'));return Response.json({result:'success',model:Array.from({length:100},(_,i)=>({id:String(10000000+i),title:'Rank '+i,chapterCount:1}))});}}});
 const first=await plugin.discover({target:'channel:weekly',cursor:null,collectionId:null,pageSize:50});const list=first.document.components[0].children[0];
 const last=await plugin.discover({...list.continuation,collectionId:list.id,pageSize:50});assert.equal(last.items.length,50);assert.equal(last.continuation,null);assert.equal(last.items.at(-1).rank,100);assert.deepEqual(pages,['1','1']);
});

test('login-only responses are reported without embedding a session in requests', async () => {
  await plugin.activate({
    log: { info() {} }, resource: { proxy(v) { return v.url; } },
    errors: { raise(error) { throw Object.assign(new Error(error.message), { code: error.code }); } },
    http: { async fetch(_url, init) {
      assert.equal(new Headers(init?.headers).has('token'), false);
      return Response.json({ result: 'fail', code: 1, msg: '请登录' });
    } },
  });
  await assert.rejects(plugin.search({ query: '测试', cursor: null, pageSize: 2 }),
    { code: 'interaction_required', message: /要求登录/ });
});
