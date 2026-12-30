# 音频与视频来源

## 事实入口

- Runtime 内容类型与校验：`plugin-content-types.ts`、`plugin-content-validation.ts`
- 媒体代理见[资源请求与响应](../../../../packages/mg_read_node_runtime/src/source-resource-proxy.ts)，
  HLS 预热与调度见[资源协调器](../../../../packages/mg_read_node_runtime/src/source-resource-coordinator.ts)。
- Flutter 宿主：`packages/mg_read_audio_player/lib/mg_read_audio_player.dart`、
  `packages/mg_read_video_player/lib/mg_read_video_player.dart`
- 先看目标来源入口和直接 contract/fixture 测试。需要对照时再选一个同媒体类型真实来源。

## 按听时收听

只有来源明确支持按时授权时才启用。先核对[公开类型](../../../../packages/mg_read_source_api/index.d.ts)和来源的余额、授权、报告及对账语义。普通免费、会员已授权和已购音频沿用原流程。

1. 导出 `audioUsage: PluginAudioUsageHandler`。新 Runtime 向该源目录传入 `supportsAudioUsage: true`，仅交互播放器在 `getContent` 请求中提供 `playbackSession`。没有协商时不交付需要扣时的资源。目录未确定权限可用 `isLocked: null`，逐集重新核对身份、试听标记和服务端授权。
2. 完成只读余额和单集授权检查后，在 `sessionOnly` 音频响应中与 `media` 同级返回 `audioUsage: {scope, notice, remainingMs}`。同账号、同专辑、同次播放共用随机不透明 scope。session 与 scope 都为 16 至 128 个字母、数字、下划线或连字符。余额单位为毫秒，未知填 null，notice 为 1 至 512 字符的单行提示。不得把账号凭据放进这些字段。
3. 用户确认后宿主发 `open`。插件以 `session + scope` 绑定已验证身份，按序处理 `sample / settle / close`。事件中的 `playedMs` 为从零开始的累计值，已按倍速折算。仅取相邻差值，拒绝倒退、错会话和未确认的报告。返回 `{status: "ok" | "stop", remainingMs, message}`，成功可用 null 消息，停止时说明原因。
4. 播放器排除暂停、缓冲、拖动和预取，约每 5 秒记录，约每 120 秒及暂停、切集、关闭时结算。不要根据下载量、媒体长度或请求次数扣时。按账号持久化未结毫秒数，先记录待扣数和扣前余额再请求。结果不明先对账，无法确认时要求停止，禁止盲目重发。参考[听时台账](../../../../plugins/sources/ximalaya-audio/src/usage-ledger.mts)和[播放器计时](../../../../lib/features/media/application/source_audio_usage.dart)。
5. 连播预取到需要听时的首集时，等当前集结束再询问。用户拒绝后结束连播，避免自动重试反复弹窗。用户主动点播时可以重新询问。余额不足时用 `source_access_blocked` 返回简短的公开原因。
6. 用模拟服务和可控时钟覆盖拒绝、预取、倍速、暂停、余额耗尽、重复回调、扣时结果丢失和换号。匿名 CLI 检查只验证可选导出及公开内容。接入私有账号和实际扣费须单独说明是否实测。

## 类型与所有权

| 维度 | 音频 | 视频 |
| --- | --- | --- |
| contentKind | `audio` | `video` |
| 目录 | 有序章节/曲目及分组 | 已加载选集及中性 `groups[]` |
| 宿主选择 | 队列与当前章节 | `groupId + episodeId` |

音频和视频分别实现、分别验证。视频 group 可表示季、线路或版本，Runtime/UI 不写死语义。
分组 ID 稳定且唯一，`order` 从 0 连续排列。本次已加载的 episode ID 与扁平 `items` 一一对应，
同一集的不同线路不能共用一个 episode ID。宿主投影不能丢失分组。

[Runtime 目录校验](../../../../packages/mg_read_node_runtime/src/plugin-content-validation.ts)兼容省略分组的旧结果。
[testkit 的 validateMediaGroups](../../../../packages/mg_read_source_testkit/src/flow.js)对音频和视频都要求非空分组。
制作时保留真实目录关系，单一曲目列表也可作为一组。遇到 `source_media_groups_invalid` 先比对目录与分组，勿伪造线路。

## 按需加载分组

视频源可选导出 `deferredGroups = true`。新 Node Runtime 仅向声明该能力的源传入
`supportsDeferredGroups: true`；未协商时仍返回旧的完整目录。初次返回默认分组的完整章节，其他分组可用
`deferred: true, episodes: []` 表示待加载；缺省/false 仍表示完整非空分组。`getChapters` 可选 `groupId`
请求目标分组全部章节，返回完整分组索引和该组元数据；可选 `refresh: true` 绕过来源目录缓存。
不使用占位章节、不做组内分页、不提前解析视频资源。稳定分组 ID 不依赖排序；旧的小目录行为须有回归。
宿主缓存共享于详情/播放器且有容量和过期边界，失败不缓存、并发单飞、刷新拒绝旧结果；续播先加载保存的分组。
按[延迟目录用例](../../../../plugins/sources/juzi-tv/test/deferred-catalog.test.mjs)核对初始目录、切换整组和旧调用兼容。
全量验收核对各延迟分组是否实际取回，普通 UI 和书架预取不得自动补全。

## 播放资源

- `getContent` 返回 `text: null`、空 pages 和一个 Runtime proxy media。
- `audio`、`video`、`hls` 是不同资源类型。大文件与 Range 由 Runtime 流式转发；HLS manifest、variant、key
  和 segment URI 都留在代理数据面。
- 插件不整体读取媒体、不 `arrayBuffer()`、不 Base64 化或缓存媒体主体。
- 只有来源能确认过期边界时使用 `refreshable + expiresAt`，否则用 `sessionOnly`。失效后由宿主重新调用 `getContent`。

## 点播清单过滤

- 来源可在 HLS 资源描述中提供 `PluginHlsAdFilter`。Runtime 对完整 VOD 清单学习主分片族，计算路径、命名模式、长度、字符组成、时长差异和直方图阈值；候选必须是被主序列包围的短异类区间，并由三次各不超过 64 KiB 的 TS 前缀证明正片时钟可直接接续、插入流时钟不同。编号可识别时还要求前后连续。最多抽查四个区间、共用六秒探测期限；失败或不支持的状态保留原内容。
- 此策略在主/子清单代理之间继承，二进制资源不继承；不存在域名、路径或注释黑名单。testkit 的媒体前缀可达只能证明资源可达，不能证明实际执行了过滤；过滤验收需包含生产 Runtime 代理和实际播放证据。

## 媒体验证

按[内容类型](content-validation-matrix.md)分别验证音频、视频/HLS 和封面。按[项目形态](source-plugin-contract.md#完成条件)
选择离线和构建检查。请求链变化再运行 live smoke，播放器宿主变化另跑相邻 package 测试。真实播放、Windows
WebView2 和 Android WebView 分开取证。
