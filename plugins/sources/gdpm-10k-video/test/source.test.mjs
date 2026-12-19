import assert from'node:assert/strict';import test from'node:test';import*as plugin from'../dist/index.mjs';test('10K native APIs preserve IDs and proxy cover and media',async()=>{const resources=[];await plugin.activate({log:{info(){},warn(){}},resource:{proxy(v){resources.push(v);return`http://127.0.0.1/resource/${resources.length}`;}},http:{async fetch(input){const url=new URL(String(input));assert.equal(url.origin,'https://kpvmnw.com');if(url.pathname.endsWith('/navigation'))return Response.json({code:1,data:[{type:1,id:4,name:'网曝黑料'}]});if(url.pathname.endsWith('/videoInfo'))return Response.json({code:1,data:{id:123400,vod_name:'示例视频',vod_pic:'/cover.jpg',vod_duration:'正片',vod_play_url:'https://media.example/a.m3u8',rss_category_id:4}});return Response.json({code:1,data:{video:[{id:123400,vod_name:'示例视频',vod_pic:'/cover.jpg'}],total:1}});}}});const root=await plugin.discover({target:null,cursor:null,collectionId:null,pageSize:5});const target=root.document.components[0].children[0].categories[0].target;const list=await plugin.discover({target,cursor:null,collectionId:null,pageSize:5});const id=list.document.components[0].children[0].items[0].content.id;assert.equal(id,'video:MTIzNDAw');const detail=await plugin.getDetail({id});assert.equal(detail.title,'示例视频');const chapters=await plugin.getChapters({id});const content=await plugin.getContent({id,chapterId:chapters.items[0].id});assert.equal(content.media.resourceType,'hls');assert.ok(resources.some(v=>v.kind==='image'));assert.equal(resources.find(v=>v.kind==='hls').url,'https://media.example/a.m3u8');});

test('navigation keeps all 34 live categories within the host limit and the last target opens', async () => {
  const data = Array.from({length: 34}, (_, i) => ({type: 1, id: i + 1, name: '分类' + (i + 1)}));
  await plugin.activate({log: {info() {}}, http: {async fetch(input) {
    const url = new URL(input);
    if (url.pathname.endsWith('/navigation')) return Response.json({code: 1, data});
    assert.equal(url.searchParams.get('id'), '34');
    return Response.json({code: 1, data: {video: [], total: 0}});
  }}});
  const initial = {target: null, cursor: null, collectionId: null, pageSize: 20};
  const root = await plugin.discover(initial);
  const groups = root.document.components[0].children;
  assert.deepEqual(groups.map(g => g.categories.length), [32, 2]);
  assert.notEqual(groups[0].id, groups[1].id);
  const categories = groups.flatMap(g => g.categories);
  assert.deepEqual(categories.map(c => c.title), data.map(d => d.name));
  const last = await plugin.discover({...initial, target: categories.at(-1).target});
  assert.equal(last.document.components[0].title, '分类34');
});
