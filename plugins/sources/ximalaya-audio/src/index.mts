/** 账号由插件保存，音频地址和听时确认只属于当前播放器会话。 */
import type { PluginAudioUsageHandler } from '@mgread/source-api';
import { member } from './api.mjs';
export const audioUsage: PluginAudioUsageHandler = event=>member.usage.handle(event);
export { account } from './member-center.mjs';
export { activate } from './api.mjs';
export { search, searchSuggestions, getDetail } from './albums.mjs';
export { discover } from './discovery.mjs';
export { deferredGroups, getChapters, getContent } from './tracks.mjs';
