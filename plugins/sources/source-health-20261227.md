# 数据源可用性检查（2026-12-27）

Windows 正式版抽检 103 个正式 Node 数据源，71 个通过、5 个需输入或登录、27 个失败。失败项包含 1 个需要用户配置的 WebDAV 源。未删除或停用任何插件。

## 验证范围

- 由 Git 跟踪目录和 Runtime 的 readPluginProject 建立清单。41 个小说、23 个漫画或图集、9 个有声、28 个视频、2 个多类型。103 个初始维护标记均为可用，元数据、版本锁、类型检查、离线测试和打包通过。逐个核对了单文件版本、插件 ID 和构建内容。
- 固定 Node 26.10.0 逐源快测，首轮通过 57、失败 29、部分通过 7、需应用内页面 9、超时 1。修复与有界复核后通过 65、失败 24、部分通过 4、需应用内页面 9、超时 1。超时项另跑来源自己的在线测试。
- Windows x64 Release 0.15.40+564 于 17:54 启动全源自检，首轮 65 个通过、36 个失败、2 个需交互。检查期间部分工程正在更新，首轮含插件加载失败。对修改项和部分异常用同一正式版逐源复核，表中采用最终插件版本的结果。未重编根应用。
- 两种检查均通过 62 个。正式版只汇总封面和内容资源，不能证明每张图、每条线路或所有章节可用。9 个正式版通过的源仍有快测缺项，见下表。未测试 Android、私人账号、会员访问及长时播放。
- Node 抽查封面 604 个页面，594 个取得有效图片前缀，10 个没有可用图片登记。漫画页图 121/123，音频 22/22，视频或 HLS 27/41。统计只含实际进入该步骤的样本。Windows 正式版进入播放验证的 14 个源中 13 个通过，麦田影院通过 3/6。播放器按首帧和播放进度判定。
- 原生测试源 aisishuwu-native 按本地约定只验证，8 项 Rust 测试通过，未作版本更新。另有一个哔哩哔哩听书单文件示例，公开搜索返回 HTTP 412。它们均未计入 103 个正式来源。
- 分发目录内的包子漫画为同一插件的旧安装包，已从 1.0.4 更新为工程版 1.0.11。旧包声明 Node 24 且 Windows 换行转换破坏字节校验。现在以原始字节保存。

## 本次更新

13 个插件均提升了补丁版本。8 个更新源在正式版通过，2 个修复了多线路目录但播放仍有失败，3 个 UAA 接口明确要求登录。UAA 有声内置令牌的过期日期为 2023-06-05（UTC），已移除。没有添加账号或替代凭据。

275 听书网首页已改为搜索码和专辑排行，旧书籍和搜索路径实测返回 404。新接口按专辑和曲目编号读取，首个样本目录共 1,293 集。保留旧收藏读取入口，未将旧编号直接映射到新专辑。若原链接失效，需要重新搜索收藏。MD 视频的多线路修正通过离线回归，正式版抽到单线路。

| 插件 | 版本 | Node | Windows | 改动与限制 |
| --- | --- | --- | --- | --- |
| [4KHD](./4khd-photo/package.json) | 1.0.6 | 通过 | 通过 | 修复含连接号和卷名的标题检索 |
| [66漫画](./66manhua-cc/package.json) | 1.0.11 | 通过 | 通过 | 改为当前 .ua 地址，按作品 ID 复用榜单封面 |
| [275听书网](./i275-audio/package.json) | 1.0.6 | 通过 | 通过 | 旧站搜索与书籍地址 404，改用专辑 API。旧收藏若无法打开，需重新搜索 |
| [麦田影院](./maitian-video/package.json) | 1.0.3 | 失败 | 失败 | 已修复多线路目录，仍有播放地址返回 HTTP 403 |
| [MD视频](./md-video/package.json) | 1.0.3 | 通过 | 通过 | 修复多线路目录编号，正式版样本只有一条线路 |
| [P5韩漫](./p5hanman/package.json) | 1.0.8 | 通过 | 通过 | 封面与页图改用标准图片代理，保留来源用途和 Referer 限制 |
| [Rehanman](./rehanman-com/package.json) | 1.0.9 | 通过 | 通过 | 更正图片代理类型，按实际字节识别被标为 JPEG 的 WebP |
| [书旗小说](./shuqi-novel/package.json) | 1.0.1 | 通过 | 通过 | 跳过单条缺书名的失效推荐，保留列表顺序与下一页位置 |
| [UAA 有声](./uaa-audio/package.json) | 1.0.5 | 失败 | 需交互 | 已移除过期令牌。接口要求登录，当前插件仅支持公开访问 |
| [UAA 漫画](./uaa-comic/package.json) | 1.0.5 | 失败 | 需交互 | 接口要求登录，当前插件仅支持公开访问 |
| [UAA 视频](./uaa-video/package.json) | 1.0.4 | 失败 | 需交互 | 接口要求登录，当前插件仅支持公开访问 |
| [玩偶网盘](./wanou-wangpan/package.json) | 1.0.7 | 需应用 | 失败 | 已修复分组目录，首集未能取得播放资源，未验证用户网盘登录 |
| [星芽短剧](./xingya-duanju/package.json) | 1.0.3 | 通过 | 通过 | 全名搜索漏片时核对实时推荐，续页保留未展示剧集 |

## 逐源结果

“目录”是正式版抽查作品的条目数。“内容”列出实测的正文字符数、漫画图片数或媒体项数。未到达的步骤用 – 标示。快测和正式版的抽样可能不同。

### 正式版异常（26）

| 插件 | 版本 | Node | Windows | 目录 | 内容 | 正式版首错 | 说明 |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| [AI短剧](./ai-duanju/package.json) | 1.0.5 | 失败 | 失败 | – | – | discover plugin_execution_failed | 剧场分类返回 HTTP 403 |
| [久久小说网](./aijjxs-novel/package.json) | 1.0.1 | 失败 | 失败 | – | – | discover plugin_execution_failed | 首页连接超时 |
| [第一版主(7777)v3](./bz777777777-comv3/package.json) | 3.0.7 | 需应用 | 失败 | – | – | discover source_access_blocked | 访问受限，需要应用内交互 |
| [污污漫画](./comicbox-comic/package.json) | 1.0.3 | 失败 | 失败 | – | – | discover plugin_execution_failed | 首页返回 HTTP 403 |
| [第一版主](./diyibanzhu-me/package.json) | 2.0.11 | 需应用 | 失败 | – | – | search plugin_execution_failed | 应用内搜索执行失败，快测需要页面交互 |
| [番薯动漫](./fanshu-anime/package.json) | 1.0.8 | 失败 | 失败 | 7 | 1/1/1 | resource.content resource_unreachable | 抽查的三个视频地址均返回 HTTP 404 |
| [10KAV视频](./gdpm-10k-video/package.json) | 1.0.6 | 失败 | 失败 | 1 | 1 | resource.content resource_unreachable | 视频地址请求失败 |
| [爱下电子书](./ixdzs-novel/package.json) | 1.0.0 | 失败 | 失败 | 796 | – | content.first source_access_blocked | 未取得公开正文，可能需要网站验证 |
| [金牌影院](./jinpai-video/package.json) | 1.1.4 | 需应用 | 失败 | – | – | discover cancelled | 应用内发现页加载被取消，复测相同 |
| [麦田影院](./maitian-video/package.json) | 1.0.3 | 失败 | 失败 | 253 | 1/1/1 | playback.video video_playback_failed | 目录已恢复，正式版 6 个样本有 3 个播放失败 |
| [漫画柜](./manhuagui-com/package.json) | 0.1.5 | 失败 | 失败 | – | – | discover plugin_execution_failed | 更新列表连接被重置 |
| [漫剧小龙](./manju-huolong/package.json) | 1.0.2 | 失败 | 失败 | – | – | discover plugin_execution_failed | 公共接口返回 HTTP 502 |
| [漫剧小猫](./manju-qimao/package.json) | 1.0.3 | 失败 | 失败 | – | – | discover plugin_execution_failed | 公共接口返回 HTTP 502 |
| [漫蛙漫画](./manwa-comic/package.json) | 1.0.6 | 失败 | 失败 | – | – | discover plugin_execution_failed | 首页接口超时 |
| [MiFun](./mifun-video/package.json) | 1.0.9 | 失败 | 失败 | 332 | 1/1/1 | resource.content resource_unreachable | 播放资源 HTTP 403 或 404 |
| [网飞猫](./ncat-video/package.json) | 1.0.4 | 需应用 | 失败 | – | – | discover plugin_execution_failed | 应用内发现页执行失败，复测相同 |
| [蜻蜓电台](./qingting-radio/package.json) | 1.0.4 | 通过 | 失败 | 1 | 1 | resource.content resource_unreachable | 首次搜索为空，复测检出专辑后音频不可达 |
| [全本小说网](./quanben-novel/package.json) | 1.0.0 | 失败 | 失败 | – | – | discover plugin_execution_failed | 首页或发现续页请求失败 |
| [少年小说网](./snxsw-novel/package.json) | 1.0.0 | 失败 | 失败 | – | – | discover plugin_execution_failed | 首页连接被重置 |
| [126小说网](./tatays-novel/package.json) | 1.0.4 | 失败 | 失败 | – | – | search plugin_execution_failed | 搜索 HTTP 403 |
| [UAA 小说](./uaa-novel/package.json) | 1.0.1 | 失败 | 失败 | – | – | discover source_access_blocked | 页面访问受限，需要核实浏览器验证 |
| [玩偶网盘](./wanou-wangpan/package.json) | 1.0.7 | 需应用 | 失败 | 2 | – | content.first plugin_execution_failed | 已修复分组目录，首集未能取得播放资源，未验证用户网盘登录 |
| [乌云影视](./wooyun-video/package.json) | 1.0.4 | 失败 | 失败 | 39 | 1/1/1 | resource.content resource_unreachable | 部分视频地址 HTTP 403 或请求失败 |
| [写真集](./xiezhenji/package.json) | 1.0.9 | 需应用 | 失败 | – | – | detail timeout | 详情页超时，快测需要页面交互 |
| [永乐视频](./yongle-video/package.json) | 1.0.4 | 失败 | 失败 | – | – | discover plugin_execution_failed | 首页返回 HTTP 523 |
| [IPTV 聚合](./zhi35-iptv/package.json) | 1.0.3 | 失败 | 失败 | 6 | 1 | content.middle source_media_resolution_failed | 抽查的 CCTV-1 线路未返回有效 HLS 清单 |

### 需交互或配置（6）

| 插件 | 版本 | Node | Windows | 目录 | 内容 | 正式版首错 | 说明 |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| [哔哩哔哩](./bilibili-audio/package.json) | 1.0.4 | 通过 | 需交互 | – | – | discover source_input_required | 需用户输入关键词或链接，正式版未验证收听 |
| [哔哩哔哩视频](./bilibili-video/package.json) | 1.0.0 | 通过 | 需交互 | – | – | discover source_input_required | 需用户输入关键词或链接，正式版未验证播放 |
| [UAA 有声](./uaa-audio/package.json) | 1.0.5 | 失败 | 需交互 | – | – | discover interaction_required | 已移除过期令牌。接口要求登录，当前插件仅支持公开访问 |
| [UAA 漫画](./uaa-comic/package.json) | 1.0.5 | 失败 | 需交互 | – | – | discover interaction_required | 接口要求登录，当前插件仅支持公开访问 |
| [UAA 视频](./uaa-video/package.json) | 1.0.4 | 失败 | 需交互 | – | – | discover interaction_required | 接口要求登录，当前插件仅支持公开访问 |
| [WebDAV](./webdav/package.json) | 1.0.2 | 需应用 | 失败 | – | – | discover discovery_empty | 需要配置用户自己的 WebDAV 服务，未使用私人凭据 |

### 正式版通过且快测有缺项（9）

| 插件 | 版本 | Node | Windows | 目录 | 内容 | 正式版首错 | 说明 |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| [琦书屋](./7shuwu-novel/package.json) | 1.0.0 | 部分 | 通过 | 2 | 1187/1181 | – | 作品可读，抽样页面缺封面 |
| [爱丽丝书屋](./aisishuwu/package.json) | 0.2.26 | 需应用 | 通过 | 1 | 4147 | – | 需要应用内页面脚本 |
| [包子漫画](./baozimh-com/package.json) | 1.0.11 | 需应用 | 通过 | 333 | 50/50/50 | – | 需要应用内页面脚本 |
| [饿狼小说](./elkoparts-net/package.json) | 0.1.5 | 超时 | 通过 | 4237 | 3741/4889/375 | – | 快测达 16 分钟上限，独立线上阅读测试通过 |
| [晋江文学城（公开阅读）](./jjwxc-novel/package.json) | 1.0.0 | 部分 | 通过 | 103 | 3273/2070/2059 | – | 详情页未登记封面 |
| [看小说网](./kanxiaoshuo-novel/package.json) | 1.0.0 | 部分 | 通过 | 423 | 2769/2901/3469 | – | 续页、搜索、详情缺可用封面 |
| [漫画库](./manhuaku-manga/package.json) | 1.0.0 | 失败 | 通过 | 55 | 145/27/24 | – | 7/9 张页图通过，另两张单独复查连接仍超时 |
| [小黄书](./xchina-photo/package.json) | 1.0.7 | 部分 | 通过 | 1 | 24 | – | 部分分类及续页缺封面 |
| [樱花动漫](./yinghuadongman/package.json) | 0.1.15 | 失败 | 通过 | 9 | 1/1/1 | – | 快测视频请求失败，正式版 5 个播放样本通过 |

### 两种抽检均通过（62）

| 插件 | 版本 | Node | Windows | 目录 | 内容 | 正式版首错 | 说明 |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| [墨坛文学网](./22mt-novel/package.json) | 1.0.0 | 通过 | 通过 | 397 | 6419/1215/1211 | – | – |
| [35小说](./35ge-info/package.json) | 1.0.6 | 通过 | 通过 | 4203 | 3608/5159/5229 | – | – |
| [4KHD](./4khd-photo/package.json) | 1.0.6 | 通过 | 通过 | 1 | 9 | – | 修复含连接号和卷名的标题检索 |
| [51小说网](./51ss-novel/package.json) | 1.0.0 | 通过 | 通过 | 1 | 1039 | – | – |
| [66漫画](./66manhua-cc/package.json) | 1.0.11 | 通过 | 通过 | 265 | 1/1/1 | – | 改为当前 .ua 地址，按作品 ID 复用榜单封面 |
| [88小说网](./88xiaoshuo-novel/package.json) | 1.0.0 | 通过 | 通过 | 318 | 2089/2096/1479 | – | – |
| [搬山人小说网](./banshanren-novel/package.json) | 1.0.0 | 通过 | 通过 | 157 | 8339/15955/13735 | – | – |
| [笔趣阁555](./biquge555-novel/package.json) | 1.0.0 | 通过 | 通过 | 691 | 908/2880/8063 | – | – |
| [茶杯狐](./cupfox-video/package.json) | 1.0.3 | 通过 | 通过 | 26 | 1/1/1 | – | – |
| [得奇小说网](./deqi-novel/package.json) | 1.0.3 | 通过 | 通过 | 228 | 2791/4890/6209 | – | – |
| [抖音小说-笔趣阁(移动)](./douyinxiaoshuo-biquge/package.json) | 1.0.6 | 通过 | 通过 | 25 | 2445/2745/2835 | – | – |
| [番茄小说](./fanqie-novel/package.json) | 1.0.9 | 通过 | 通过 | 2763 | 4874/2200/15 | – | – |
| [格格党](./geged-novel/package.json) | 1.0.0 | 通过 | 通过 | 125 | 3395/6290/21 | – | – |
| [昊昊享听](./haohao-audio/package.json) | 1.0.1 | 通过 | 通过 | 1398 | 1/1/1 | – | 首次搜索失败，单源复测通过 |
| [红叶书斋](./hongye-novel/package.json) | 1.0.0 | 通过 | 通过 | 1195 | 91/3205/3284 | – | – |
| [黄色仓库 2](./hsck-video-2/package.json) | 1.0.4 | 通过 | 通过 | 1 | 1 | – | – |
| [黄色仓库 3](./hsck-video-3/package.json) | 1.0.4 | 通过 | 通过 | 1 | 1 | – | – |
| [黄色仓库](./hsck-video/package.json) | 1.0.5 | 通过 | 通过 | 1 | 1 | – | 首次请求中断，一次复测通过 |
| [黄豆短剧](./huangdou-duanju/package.json) | 1.0.4 | 通过 | 通过 | 19 | 1 | – | – |
| [275听书网](./i275-audio/package.json) | 1.0.6 | 通过 | 通过 | 1293 | 1/1/1 | – | 旧站搜索与书籍地址 404，改用专辑 API。旧收藏若无法打开，需重新搜索 |
| [吉米小说网](./jimixs-novel/package.json) | 1.0.0 | 通过 | 通过 | 119 | 4572/4565/1076 | – | – |
| [经典书库](./jingdianbook-novel/package.json) | 1.0.0 | 通过 | 通过 | 12 | 2422/2394/2370 | – | – |
| [漫小肆（久久漫画）](./jjmhw-manga/package.json) | 1.0.0 | 通过 | 通过 | 71 | 279/212/189 | – | – |
| [禁漫天堂](./jmcomic/package.json) | 1.0.5 | 通过 | 通过 | 363 | 125/28/28 | – | – |
| [橘子 TV](./juzi-tv/package.json) | 1.1.5 | 通过 | 通过 | 1 | 1 | – | 首次搜索失败，单源复测通过 |
| [看漫画](./kanman-manga/package.json) | 1.0.0 | 通过 | 通过 | 49 | 61/20/1 | – | – |
| [可阅文学](./kepub-novel/package.json) | 1.0.0 | 通过 | 通过 | 21 | 1089/200/200 | – | – |
| [快看漫画](./kuaikan-manga/package.json) | 1.0.0 | 通过 | 通过 | 113 | 2/2/2 | – | – |
| [开心文学网](./kxdu-novel/package.json) | 1.0.0 | 通过 | 通过 | 12981 | 2817/2312/2028 | – | – |
| [MD视频](./md-video/package.json) | 1.0.3 | 通过 | 通过 | 1 | 1 | – | 修复多线路目录编号，正式版样本只有一条线路 |
| [18MD视频](./md18-video/package.json) | 1.0.5 | 通过 | 通过 | 1 | 1 | – | – |
| [漫画屋](./mhua5-manga/package.json) | 1.0.0 | 通过 | 通过 | 1270 | 10/11/1 | – | – |
| [米读小说](./midu-novel/package.json) | 1.0.4 | 通过 | 通过 | 5115 | 1695/1395/5561 | – | – |
| [努努书坊](./nunubook-novel/package.json) | 1.0.0 | 通过 | 通过 | 755 | 801/3282/6352 | – | – |
| [P5韩漫](./p5hanman/package.json) | 1.0.8 | 通过 | 通过 | 32 | 15/15/15 | – | 封面与页图改用标准图片代理，保留来源用途和 Referer 限制 |
| [七猫小说](./qimao-novel/package.json) | 1.0.0 | 通过 | 通过 | 4670 | 2177/2137/2177 | – | – |
| [去读书](./quduwx-novel/package.json) | 1.0.0 | 通过 | 通过 | 6026 | 3433/2229/270 | – | – |
| [Rehanman](./rehanman-com/package.json) | 1.0.9 | 通过 | 通过 | 7 | 243/190/190 | – | 更正图片代理类型，按实际字节识别被标为 JPEG 的 WebP |
| [Sebo Live](./sebo-live/package.json) | 1.0.3 | 通过 | 通过 | 98 | 1/1/1 | – | – |
| [十音·有声专辑](./shiyin-audio/package.json) | 1.0.1 | 通过 | 通过 | 1398 | 1/1/1 | – | – |
| [速读谷](./shudugu/package.json) | 0.1.12 | 通过 | 通过 | 790 | 8066/6515/1283 | – | – |
| [365小说网](./shukuge-365/package.json) | 1.0.8 | 通过 | 通过 | 412 | 3269/2503/2466 | – | – |
| [书旗小说](./shuqi-novel/package.json) | 1.0.1 | 通过 | 通过 | 1697 | 2583/2711/3249 | – | 跳过单条缺书名的失效推荐，保留列表顺序与下一页位置 |
| [松子漫画](./songzi-manga/package.json) | 1.0.0 | 通过 | 通过 | 600 | 159/52/69 | – | – |
| [TIBIU漫画](./tibiu-manga/package.json) | 1.0.0 | 通过 | 通过 | 69 | 62/55/56 | – | – |
| [听中国听书](./tingchina-audio/package.json) | 1.1.0 | 通过 | 通过 | 1263 | 1/1/1 | – | – |
| [图库漫画](./tuku-manga/package.json) | 1.0.0 | 通过 | 通过 | 523 | 193/20/20 | – | – |
| [绅士漫画（下拉）](./wnacg-comic/package.json) | 1.0.1 | 通过 | 通过 | 1 | 83 | – | – |
| [言情小说阁](./xianqi-novel/package.json) | 1.0.0 | 通过 | 通过 | 1582 | 828/2816/453 | – | – |
| [小微短剧](./xiaowei-duanju/package.json) | 1.0.4 | 通过 | 通过 | 50 | 1/1/1 | – | – |
| [写真集2](./xiezhenji2/package.json) | 1.0.10 | 通过 | 通过 | 1 | 72 | – | – |
| [喜马拉雅](./ximalaya-audio/package.json) | 1.2.0 | 通过 | 通过 | 97 | 1/1/1 | – | – |
| [星芽短剧](./xingya-duanju/package.json) | 1.0.3 | 通过 | 通过 | 35 | 1/1/1 | – | 全名搜索漏片时核对实时推荐，续页保留未展示剧集 |
| [顶点小说](./xsbook-novel/package.json) | 1.0.0 | 通过 | 通过 | 2169 | 2307/4213/5215 | – | – |
| [天悦小说](./xtyxsw-org/package.json) | 1.0.6 | 通过 | 通过 | 101 | 2075/2063/2323 | – | – |
| [VIP中文小说网](./xvipxs-novel/package.json) | 1.0.0 | 通过 | 通过 | 1172 | 1083/154/2497 | – | – |
| [全网直播](./yelive-live/package.json) | 1.0.5 | 通过 | 通过 | 3 | 1/1/1 | – | – |
| [影书小说](./yingsx-novel/package.json) | 1.0.0 | 通过 | 通过 | 1794 | 1675/6193/1140 | – | – |
| [悦听听书](./yueting-audio/package.json) | 1.0.12 | 通过 | 通过 | 1398 | 1/1/1 | – | – |
| [再漫画](./zaimanhua-manga/package.json) | 1.0.0 | 通过 | 通过 | 9 | 13/9/14 | – | – |
| [追书网](./zhuishu-novel/package.json) | 1.0.0 | 通过 | 通过 | 244 | 3659/4662/2027 | – | – |
| [知音漫客](./zymk-manga/package.json) | 1.0.0 | 通过 | 通过 | 82 | 43/33/1 | – | – |

## 复核方法

使用仓库固定 Node 和 npm。在目标工程内执行 `npm run verify`，然后用固定 Node 调用 `packages/mg_read_source_testkit/bin/mgread-source-test.mjs --source <目录名> --report <文件>`。正式版使用 `mg_read.exe --source-check-all --source-check-report=<文件>`，单源复核将选择参数替换为 `--source-check=<插件 ID>`。遇到需要交互的页面保留原状态。
