# 按内容类型制作与验证

## 共同规则

来源的 `contentKinds` 可以多选，单条结果的 `contentKind` 只能是 `novel`、`manga`、`audio`、`video` 之一。
按用户打开后实际得到的内容选择，详情与内容必须一致。`getContent` 回传同一 `chapterId`。
字段互斥与页序见[公开结果校验](../../../../packages/mg_read_node_runtime/src/plugin-content-validation.ts)的 `validateContentResult`。

全链路验收先核对 `discover.root -> discover.target.* -> discover.append.* -> search -> detail -> chapters`，确认
稳定 ID、`contentKind`、目录完整有序且 ID 唯一，再按类型选择样本。target 和 continuation 都必须有界，
但不得找到第一个有内容的子列表就停止。搜索词从当前发现标题或建议派生，并找回同一稳定 ID；固定 ID
只允许作为无法自动发现时的显式诊断输入，不能成为默认通过路径。仅有搜索或链接输入时按[输入式发现](discovery-composition.md#输入式发现)取样。

封面、漫画页图、音频、视频/HLS 是独立资源组，报告必须分别给出 `passed/failed/notRegistered/notTested`。
一个可达封面不能让媒体通过，一条可播媒体也不能证明漫画页图或所有封面有效。所有远程探测都有候选数、
字节数和时间上限；读取足以识别格式的前缀后立即取消，不下载完整媒体或整章图片。

适用资源组由返回内容决定：任一摘要/详情给出封面时封面组适用；漫画 pages 使漫画图片组适用；音频和视频的
media 组始终适用。严格验证只有在内容链路与全部适用组通过时才通过；适用组为 `unverified/notTested` 时必须
报告为部分验证，不能沿用 CLI 的整体 `passed` 标签。

## 混合内容与私有目录

按真实可打开的条目分别实现和取样。目录、分类或连接入口不能直接当作品。新建混合来源时，为每个声明的类型
各选一条记录，从发现或输入经详情、目录取到对应内容。修复单个类型只复现该分支。共用目录、身份或代理改动再覆盖受影响类型。
某个搜索词只命中小说时，音频、视频、漫画仍需各自的证据。缺少某类样本时标出该类未验，不能用首个成功条目代表全源。

例如 [WebDAV](../../../../plugins/sources/webdav/test/source.test.mjs) 用隔离目录检查路径编码、自然排序、文件夹分页与文件分页、
同名条目和不同连接间的身份隔离。先区分未配置、无权限、空目录和解析失败。按实际能力区分匿名访问与需凭据的目录。
使用测试数据验证重连、授权资源和退出后的隔离，日志和 fixture 中不留真实地址、口令或认证头。不能从缺少 `mgread.account` 推断无需配置。

## 封面

将封面拆为 `discover.root`、每个已抽样 `discover.target`、`search` 和 `detail` 表面。每个非空内容表面都记录
内容数、封面 URL 数、成功登记数和有界探测结果；某个表面封面全部失效时，不得被另一表面的可达封面掩盖。

验证来源登记的真实上游 URL、kind、Referer/Accept 等 headers。通过条件是成功响应、图片 MIME、非空前缀且
文件签名与声明格式相容；有解码器时再验证正尺寸。分别记录 `404/403`、挑战页、错误 HTML、空对象和格式伪装，
不能只信扩展名或 `Content-Type`。若 CDN 以 `.png`/`image/png` 返回 JPEG/WebP，先判断站点是否提供有证据的格式
转换参数；普通代理否则记录为上游声明/字节不一致。需要来源专用图片解码时按
[source-image-proxy.md](source-image-proxy.md)验证真实解码输出。内容表面有项但未提供封面时记为
“未登记”而不是“已通过”。

## 小说与图书

按 `novel` 返回正文 `text`、`pages: []`、`media: null`。分清目录分页和单章分页。
合并同章下一页时核实书和章节身份，排除下一章导航、重复页和循环。章节顺序变化后仍须定位原章节。

- 优先选择未锁定、可公开读取的章节；对长目录只抽取去重后的首/中/末可读章节，不顺序抓取全书正文。
- 目录验证完整性、顺序、唯一 chapterId、标题和锁定语义；全部锁定时报告需要权限/无可读样本，不误判为空源。
- 正文必须是非空文本，`contentKind=novel`、chapterId 回传一致，且不能是 HTML 页面、挑战页、JSON 错误或
  导航壳。报告字符数和样本位置，不输出或持久化完整正文。
- 搜索标题可能含书名号、卷标、作者后缀或超长文本时，生成少量有界候选查询；仍以找回同一稳定 ID 为通过，
  不能只接受搜索首项。
- 适配连载与大目录时保持请求有界；首章可读、目录尾部可定位和中间章节可读分别提供证据。
- 依赖网页渲染的正文还要核对当前文档身份、正文是否可见且非空，以及阅读器中的章节顺序。
  [WebView 场景验收](webview-recipes.md)分别覆盖发现首读、目录跳章、预存与整书下载重叠和离线回读。

## 漫画与写真

按 `manga` 返回 `text: null`、非空 `pages`、`media: null`。每页有唯一 ID，`index` 从 0 连续递增。
按真实阅读顺序登记原图，避免把封面、广告、缩略图或占位图混入正文。仅在确需站点解码或拼接时查[图片代理](source-image-proxy.md#链路)。

选择首/中/末可读章节；每章验证 pages 非空、page id/index 唯一有序、URL 经 proxy 登记。至少从两个不同章节
及各自不同页位选择有界图片样本（当实际可读章节/页数足够时），验证图片 MIME、签名和非空前缀；不能只探测封面
或只证明 pages 数组非空。
动态页面只在必须执行脚本时使用最小 WebView，并同时保留解析 fixture。

## 音频与音乐

按 `audio` 返回 `text: null`、`pages: []` 和音频 `media`。专辑、曲目与分组身份分开。
仅当来源按播放时长结算时读取[按听时收听](media-source-contract.md#按听时收听)，用隔离样例覆盖确认、暂停和扣时失败。

验证详情、曲目/章节顺序、锁定语义、扁平 items 与 groups 对应、当前曲目标识和 `media.resourceType=audio`；每个
实际 group/线路至少验证一个样本。对实际媒体登记验证 headers、Range 行为、音频 MIME 或可接受的 octet-stream、
非空媒体前缀；直播首块从帧中间开始时可在有界窗口内确认连续有效帧，不下载完整音频。若地址带签名或会话期限，
稳定 ID 排除临时 token/sign/livekey，刷新后重新调用 `getContent`，并区分 `sessionOnly` 与有证据支持的
`refreshable + expiresAt`。封面仍按独立封面组验证。

## 视频

按 `video` 返回 `text: null`、`pages: []` 和视频 `media`。HLS 是媒体资源类型。
按[分组契约](media-source-contract.md#类型与所有权)保留线路、季或版本。切换线路后内容身份和返回的资源要对应。

验证详情、扁平 episodes 与 `groups[]` 一一对应、`groupId + episodeId` 可稳定回传，且当前选集返回
`media.resourceType=video|hls`。线路标题从真实 tab/group 读取，不能把外层“选择播放源”容器当作线路；每个实际
group/线路至少验证一个样本，任一适用线路 404/错误页面都使视频组失败。直链视频使用有界 Range/前缀探测，接受
来源契约允许的 `206` 或可流式 `200`；检查视频 MIME、octet-stream 与容器签名的一致性，不下载整片。

HLS 至少验证主/媒体 playlist 是文本且以 `#EXTM3U` 开始，URI 能按基址解析；按需有界探测一个 variant、key
或 segment，保持 headers 和取消语义。真实 App CLI 还要对首/中/末及每个实际线路的代表样本执行
`playback.video`：静音打开生产 Runtime URL，等待视频表面首帧、playing 和 position 前进，并报告打开异常、流错误、
Runtime/代理不可用或首帧超时。解析出播放地址、playlist/segment 可达或封面通过都不等于 App 真实可播。

## 直播与 IPTV

电视频道按 `video` 处理，电台音流按 `audio` 处理。频道、线路和媒体格式是不同维度。
参考 [IPTV 的目录和取流](../../../../plugins/sources/zhi35-iptv/src/index.mts)，频道可作为条目，线路可映射为分组。
只有来源实际支持自动选路时才提供自动项。不要以临时直播 URL 作为频道或线路身份。

分别检查频道可见、选线、当前资源获取、换线后旧结果丢弃。区分网络或 IPv6 条件、签名过期、线路失效和播放器失败。
直播不以固定总时长或可拖动为前提。按实际格式取有界样本，视频还需对应线路的 `playback.video` 首帧和进度。
自动选路成功只能证明当前命中的线路。单独列出其他线路的失败或未验原因。

## 自动化实现要求

`mg_read_source_testkit` 应按 detail/content 的 `contentKind` 分派上述策略，并在报告中保留各资源组结果、样本
位置和稳定失败码。公共助手只提供有界抽样、格式识别和报告，不硬编码某个来源选择器、标题、章节数或固定内容。

当前 CLI 若只能证明“至少一个已登记资源可达”，任务还必须用来源 live 测试补齐未独立验证的资源组；不得把
聚合 `resourceStatus=reachable` 解读为封面、漫画图片、音频和视频全部通过。修改 testkit 时运行其离线自测、
小说/漫画/音频/视频各一个健康代表来源、故意失败 fixture 和全源继续执行行为。
