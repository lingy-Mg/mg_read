/**
 * 星芽短剧原生数据源。
 *
 * 职责：实现匿名设备登录并直接读取星芽分类、检索、详情和分集视频。
 * 生命周期：activate 清空进程内 token；token 仅在当前插件会话复用，不写系统存储。
 * IO：登录和业务请求走 ctx.http；封面与视频仅经 ctx.resource.proxy 输出。
 * 稳定标识：作品使用 theater_parent ID，章节使用 theater ID 或集数。
 */
import{createCipheriv,createHash}from'node:crypto';import type{MgReadPluginContext}from'@mgread/source-api';type Json=Record<string,unknown>;type Context=MgReadPluginContext;type Channel={id:string;title:string};const root='https://app.whjzjx.cn/',loginUrl='https://u.shytkjgs.com/user/v3/account/login',agent='okhttp/4.10.0',baseHeaders={'User-Agent':agent,platform:'1',version_name:'3.9.2'};let context:Context|undefined,tokenPromise:Promise<string>|undefined,channelsPromise:Promise<Channel[]>|undefined;
export async function activate(next:Context){context=next;tokenPromise=undefined;channelsPromise=undefined;next.log.info('source_activated');}

const upstreamSize = 24;
async function channelPage(id: string, page: number) {
  const response = await getJson(`cloud/v2/theater/home_page?theater_class_id=${encodeURIComponent(id)}&class2_ids=0&type=1&page_num=${page}&page_size=${upstreamSize}`);
  return records(object(response.data).list);
}

export async function search(request: { query: string; cursor: string | null; pageSize: number }) {
  const query = request.query.trim();
  if (!query) return frozen({ items: [], nextCursor: null, totalCount: 0 });
  if (request.cursor !== null) throw new Error('Cursor is invalid.');
  const response = await postJson('v3/search', { text: query });
  const theater = object(object(response.data).theater);
  const results = summaries(records(theater.search_data));
  // The search service can return unrelated recommendations even for an exact
  // title. Also search the live featured feed, independent of discovery history.
  if (!results.some(item => item.title === query)) {
    const matches = await featuredMatches(query).catch(() => []);
    const ids = new Set(matches.map(item => item.id));
    results.splice(0, results.length, ...matches, ...results.filter(item => !ids.has(item.id)));
  }
  const items = results.slice(0, clamp(request.pageSize));
  return frozen({ items, nextCursor: null, totalCount: items.length });
}

async function featuredMatches(query: string) {
  const channel = (await loadChannels())[0];
  if (!channel) return [];
  const matches = (await channelPage(channel.id, 1)).filter(row => {
    const item = isObject(row.theater) ? row.theater : row;
    return text(item.title) === query;
  });
  return summaries(matches);
}
export async function searchSuggestions(_request:{cursor:string|null;pageSize:number}){return frozen({items:[],nextCursor:null});}
export async function discover(request:{target:string|null;cursor:string|null;collectionId:string|null;pageSize:number}){if(request.target===null){const channels=await loadChannels();return frozen({kind:'document'as const,document:{components:[{type:'section',id:'xingya-channels',title:'星芽短剧',subtitle:'云端短剧分类',icon:'video',children:[{type:'categoryCollection',id:'xingya-channel-list',layout:'chips',categories:channels.map(channel=>({id:channel.id,title:channel.title,target:`channel:${channel.id}`,count:null,url:null,icon:'video'}))}]}]}});}const channels=await loadChannels(),channel=channels.find(value=>request.target===`channel:${value.id}`);if(!channel)throw new Error('Discovery target is invalid.');
  // Keep the unconsumed portion of a server page when the UI asks for fewer than 24.
  const match = request.cursor === null ? null : /^(.+):(\d+):(\d+)$/u.exec(request.cursor);
  if (match && match[1] !== request.target) throw new Error('Cursor is invalid.');
  const page = match ? Number(match[2]) : cursorPage(request.cursor, request.target);
  const offset = match ? Number(match[3]) : 0;
  if (!Number.isSafeInteger(page) || page < 1 || offset >= upstreamSize) throw new Error('Cursor is invalid.');
  const values = await channelPage(channel.id, page);
  const all = summaries(values);
  const contents = all.slice(offset, offset + clamp(request.pageSize));
  const end = offset + contents.length;
  const collectionId = `xingya:${channel.id}`;
  const items = contents.map(content => frozen({content,rank:null,metric:null,recommendation:null}));
  const cursor = end < all.length ? `${request.target}:${page}:${end}` :
    values.length >= upstreamSize ? `${request.target}:${page + 1}:0` : null;
  const continuation = cursor ? frozen({ target: request.target, cursor }) : null;
  if(request.collectionId!==null){if(request.collectionId!==collectionId)throw new Error('Discovery collection is invalid.');return frozen({kind:'append'as const,collectionId,items,continuation});}return frozen({kind:'document'as const,document:{components:[{type:'section',id:`${collectionId}:section`,title:channel.title,subtitle:null,icon:'video',children:[{type:'contentCollection',id:collectionId,layout:'coverGrid',items,continuation}]}]}});}
export async function getDetail(request:{id:string}){const id=contentId(request.id),data=await detail(id),item=summary(data,id);return frozen({...item,aliases:[],catalogUrl:`${root}v2/theater_parent/detail?theater_parent_id=${encodeURIComponent(id)}`,chapterCount:records(data.theaters).length});}
export async function getChapters(request:{id:string}){const id=contentId(request.id),episodes=records((await detail(id)).theaters),items=episodes.map((value,index)=>chapter(id,value,index));return frozen({items,groups:items.length?[frozen({id:`group:${id}:main`,title:'默认线路',order:0,episodes:items})]:[]});}
export async function getContent(request:{id:string;chapterId:string}){const id=contentId(request.id),native=chapterNative(request.chapterId,id),episodes=records((await detail(id)).theaters),episode=episodes.find((value,index)=>episodeId(value,index)===native),upstream=text(episode?.son_video_url);if(!safeUrl(upstream))throw new Error('Video address is unavailable.');const mediaHeaders={'User-Agent':'Mozilla/5.0'};return frozen({chapterId:request.chapterId,contentKind:'video',title:episode?`第${text(first(episode.num,episode.episode_num))||native}集`:null,updatedAt:null,text:null,pages:[],media:{url:requireContext().resource.proxy({kind:'video',url:upstream,headers:mediaHeaders}),resourceType:'video',resourcePolicy:'sessionOnly',expiresAt:null,mimeType:/\.m3u8(?:$|[?#])/iu.test(upstream)?'application/vnd.apple.mpegurl':'video/mp4',headers:mediaHeaders}});}
async function loadChannels(){if(!channelsPromise)channelsPromise=(async()=>{const response=await getJson('cloud/v2/theater/classes'),values=records(object(response.data).list),result=values.filter(value=>!text(value.show_type).includes('Bookstore')).map(value=>({id:text(value.id),title:text(value.class_name)})).filter(value=>value.id&&value.title);return result.length?result:[{id:'1',title:'推荐'}];})();return channelsPromise;}async function detail(id:string){const response=await getJson(`v2/theater_parent/detail?theater_parent_id=${encodeURIComponent(id)}`),data=object(response.data);if(text(data.id)===''&&text(data.title)==='')throw new Error('Video detail is unavailable.');return data;}
async function getJson(path:string){const response=await requireContext().http.fetch(new URL(path,root).toString(),{headers:await authorizedHeaders()});return parseResponse(response);}async function postJson(path:string,body:unknown){const response=await requireContext().http.fetch(new URL(path,root).toString(),{method:'POST',headers:{...await authorizedHeaders(),'Content-Type':'application/json'},body:JSON.stringify(body)});return parseResponse(response);}async function parseResponse(response:Response){if(!response.ok)throw new Error('Source request failed.');let value:unknown;try{value=JSON.parse(await response.text());}catch{throw new Error('Source response is invalid.');}if(!isObject(value))throw new Error('Source response is invalid.');return value;}async function authorizedHeaders(){return{...baseHeaders,Authorization:await getToken()};}
async function getToken(){if(!tokenPromise)tokenPromise=(async()=>{const now=Date.now(),device=createHash('md5').update(String(now)).digest('hex'),plain=JSON.stringify({first_install_time:now,last_update_time:now,install_first_open:true,package_name:'com.jz.xydj',device,timestamp:now}),cipher=createCipheriv('aes-128-ecb',Buffer.from('B@ecf920Od8A4df7'),null),body=Buffer.concat([cipher.update(plain,'utf8'),cipher.final()]).toString('base64'),response=await requireContext().http.fetch(loginUrl,{method:'POST',proxyMode:'direct',headers:{...baseHeaders,'Content-Type':'application/json; charset=utf-8'},body});if(!response.ok)throw new Error('Source login failed.');const value=object(JSON.parse(await response.text())as unknown),token=text(object(value.data).token);if(!token)throw new Error('Source login did not return a token.');return token;})();try{return await tokenPromise;}catch(error){tokenPromise=undefined;throw error;}}
function summaries(values:Json[]){const result=new Map<string,ReturnType<typeof summary>>();for(const raw of values){const value=isObject(raw.theater)?raw.theater:raw,id=sourceId(value.id);if(id&&text(value.title))result.set(id,summary(value,id));}return[...result.values()];}function summary(value:Json,id:string){const finished=value.finish===true||Number(value.finish)===1,total=nonNegative(value.total);return frozen({id:`theater:${id}`,title:text(value.title)||id,contentKind:'video',coverOrientation:'portrait',author:null,url:`${root}v2/theater_parent/detail?theater_parent_id=${encodeURIComponent(id)}`,coverUrl:proxyImage(text(value.cover_url)),description:nullable(first(value.introduction,value.description)),language:'zh-CN',status:finished?'completed':'ongoing',access:'unknown',wordCount:null,chapterCount:total,publishedAt:null,updatedAt:null,latestChapter:total===null?null:{id:`theater:${id}:latest`,title:`共${total}集`,url:null,updatedAt:null},categories:stringList(value.desc_tags),tags:[],attributes:[]});}function chapter(id:string,value:Json,index:number){const native=episodeId(value,index),number=text(first(value.num,value.episode_num))||String(index+1);return frozen({id:`theater:${id}:${native}`,title:`第${number}集`,order:index,url:null,volumeTitle:'默认线路',wordCount:null,updatedAt:null,isLocked:false,attributes:[]});}function episodeId(value:Json,index:number){const id=text(first(value.id,value.theater_id,value.num,value.episode_num));return /^[\w-]+$/u.test(id)?id:String(index+1);}
function sourceId(value:unknown){const id=text(value);return /^[\w-]+$/u.test(id)?id:null;}function contentId(id:string){const value=/^theater:([\w-]+)$/u.exec(id)?.[1];if(!value)throw new Error('Content ID is invalid.');return value;}function chapterNative(id:string,content:string){const value=new RegExp(`^theater:${content}:([\\w-]+)$`,'u').exec(id)?.[1];if(!value)throw new Error('Chapter ID is invalid.');return value;}function proxyImage(url:string){return safeUrl(url)?requireContext().resource.proxy({kind:'image',url,headers:{Referer:root}}):null;}function safeUrl(value:string){try{return['http:','https:'].includes(new URL(value).protocol);}catch{return false;}}function cursorPage(cursor:string|null,target:string){if(cursor===null)return 1;const page=Number(cursor.startsWith(`${target}:`)?cursor.slice(target.length+1):'');if(!Number.isSafeInteger(page)||page<2)throw new Error('Cursor is invalid.');return page;}function nonNegative(value:unknown){const number=Number(value);return Number.isSafeInteger(number)&&number>=0?number:null;}function stringList(value:unknown){return Array.isArray(value)?value.map(text).filter(Boolean):[];}function object(value:unknown):Json{return isObject(value)?value:{};}function records(value:unknown):Json[]{return Array.isArray(value)?value.filter(isObject):[];}function first(...values:unknown[]){return values.find(value=>value!==null&&value!==undefined&&value!=='')??'';}function isObject(value:unknown):value is Json{return value!==null&&typeof value==='object'&&!Array.isArray(value);}function text(value:unknown){return typeof value==='string'?value.trim():typeof value==='number'?String(value):'';}function nullable(value:unknown){return text(value)||null;}function clamp(value:number){return Math.max(1,Math.min(50,Math.floor(value)));}function frozen<T>(value:T):T{return Object.freeze(value);}function requireContext(){if(!context)throw new Error('Source is not activated.');return context;}
