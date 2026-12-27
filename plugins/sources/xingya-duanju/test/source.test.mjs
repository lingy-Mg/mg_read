import assert from'node:assert/strict';import test from'node:test';import*as plugin from'../dist/index.mjs';test('Xingya source logs in directly, keeps theater IDs and proxies media',async()=>{const proxied=[];await plugin.activate({log:{info(){},warn(){}},resource:{proxy(v){proxied.push(v);return`http://127.0.0.1/r/${proxied.length}`;}},http:{async fetch(input,init){const url=String(input);if(url.includes('/account/login')){assert.equal(init?.proxyMode,'direct');return Response.json({data:{token:'token'}});}assert.equal(init?.proxyMode,undefined);if(url.includes('/classes'))return Response.json({data:{list:[{id:1,class_name:'推荐'}]}});if(url.includes('/home_page'))return Response.json({data:{list:[{theater:{id:10,title:'测试短剧',cover_url:'https://img.example/c.jpg',total:1}}]}});if(url.includes('/detail'))return Response.json({data:{id:10,title:'测试短剧',cover_url:'https://img.example/c.jpg',theaters:[{id:99,num:1,son_video_url:'https://media.example/1.mp4'}]}});return Response.json({data:{}});}}});const listing=await plugin.discover({target:'channel:1',cursor:null,collectionId:null,pageSize:5}),item=listing.document.components[0].children[0].items[0].content;assert.equal(item.id,'theater:10');const chapters=await plugin.getChapters({id:item.id});assert.equal(chapters.items[0].id,'theater:10:99');const content=await plugin.getContent({id:item.id,chapterId:chapters.items[0].id});assert.equal(content.media.resourceType,'video');assert.equal(proxied.at(-1).url,'https://media.example/1.mp4');});

test('search can find a featured title even when the search API only returns suggestions', async () => {
  const requests = [];
  await plugin.activate({
    log: { info() {} }, resource: { proxy: v => v.url },
    http: { async fetch(input) {
      const url = new URL(input);
      requests.push(url);
      if (url.pathname.endsWith('/account/login')) return Response.json({ data: { token: 'fixture' } });
      if (url.pathname.endsWith('/classes')) return Response.json({ data: { list: [{id: 7, class_name: '分类'}] } });
      if (url.pathname.endsWith('/home_page')) return Response.json({ data: { list: [
        { theater: { id: 13, title: '云海' } }, { theater: { id: 15, title: '晚风' } },
      ] } });
      if (url.pathname.endsWith('/search')) return Response.json({ data: { theater: { search_data: [{ id: 8, title: '初夏' }] } } });
      throw Error('unexpected request');
    } },
  });
  const found = await plugin.search({ query: '云海', cursor: null, pageSize: 5 });
  assert.deepEqual(found.items.map(x => x.id), ['theater:13', 'theater:8']);
  const first = await plugin.discover({ target: 'channel:7', cursor: null, collectionId: null, pageSize: 1 });
  const list = first.document.components[0].children[0];
  const tail = await plugin.discover({ ...list.continuation, collectionId: list.id, pageSize: 1 });
  assert.equal(tail.items[0].content.id, 'theater:15');
  assert.equal(tail.continuation, null);
  assert.equal(requests.at(-1).searchParams.get('page_num'), '1');
});
