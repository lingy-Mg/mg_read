/** 喜马拉雅公开专辑。仅使用宿主注入的 HTTP 与资源代理，不保存帐号或播放地址。 */
export { activate } from './api.mjs';
export { search, searchSuggestions, getDetail } from './albums.mjs';
export { discover } from './discovery.mjs';
export { deferredGroups, getChapters, getContent } from './tracks.mjs';
