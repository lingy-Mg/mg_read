import assert from'node:assert/strict';import test from'node:test';import*as plugin from'../dist/index.mjs';const listing=`<div class="public-list-box"><a class="public-list-exp" href="/voddetail/12.html" title="测试片"><img data-src="https://img.example/c.jpg"><span class="public-list-prb">全2集</span></a></div>`,detail=`<div class="this-pic-bj" style="background-image:url('https://img.example/c.jpg')"></div><div class="this-desc-title">测试片</div><div class="anthology-tab"><a class="swiper-slide">线路 2</a></div><div class="anthology-list-box"><a href="/vodplay/12-5-1.html">01</a><a href="/vodplay/12-5-2.html">02</a></div>`,play=`<script>var player_data={"encrypt":0,"url":"https:\\/\\/media.example\\/1.m3u8"}</script>`;test('Maitian source parses native line IDs and player data',async()=>{const proxied=[];await plugin.activate({log:{info(){}},resource:{proxy(value){proxied.push(value);return'http://127.0.0.1/r';}},http:{async fetch(input){const url=String(input);return new Response(url.includes('/vodplay/')?play:url.includes('/voddetail/')?detail:listing);}}});const result=await plugin.discover({target:'channel:26',cursor:null,collectionId:null,pageSize:3}),item=result.document.components[0].children[0].items[0].content,chapters=await plugin.getChapters({id:item.id}),content=await plugin.getContent({id:item.id,chapterId:chapters.items[0].id});assert.equal(chapters.items[0].id,'video:12:5:1');assert.equal(content.media.resourceType,'hls');assert.equal(proxied.at(-1).url,'https://media.example/1.m3u8');});

test('flat episode order and per-line order use the same stable IDs', async () => {
  const page = `<div class="anthology-tab"><a class="swiper-slide">A</a><a class="swiper-slide">B</a></div>
    <div class="anthology-list-box"><a href="/vodplay/12-5-1.html">01</a><a href="/vodplay/12-5-2.html">02</a></div>
    <div class="anthology-list-box"><a href="/vodplay/12-8-1.html">01</a></div>`;
  const fetch = async () => new Response(page);
  await plugin.activate({ log: { info() {} }, http: { fetch }, resource: { proxy: v => v.url } });
  const { items, groups } = await plugin.getChapters({ id: 'video:12' });
  assert.deepEqual(items.map(x => x.order), [0, 1, 2]);
  assert.deepEqual(groups.map(g => g.episodes.map(x => x.order)), [[0, 1], [0]]);
  assert.deepEqual(groups.flatMap(g => g.episodes.map(x => x.id)), items.map(x => x.id));
});
