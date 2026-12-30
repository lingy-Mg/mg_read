---
name: mgread-source-development
description: 开发、迁移、修复、审计、验证或退役 MgRead 数据源插件。适用于单文件 .mgplugin.js、Node 项目、原生来源、Source API、发现页与资源代理、数据源账号、个人中心与站内书架、底栏、网页登录和短信验证、手动 Cookie 登录、多账号、升级后登录丢失、会员音频与听时结算、ctx.webview、浏览器会话、隐藏或无头 WebView、动态正文、原生点击和输入、后台预存与并发下载、Windows WebView2 和 Android WebView 宿主。与来源无关的阅读器、本地书架、播放器或插件管理不适用。
---

# MgRead 数据源开发

按[根规则](../../../AGENTS.md)定位目标文件、最近规则、公开类型和直接测试。
修改真实来源时先看[来源共享规则](../../../plugins/sources/AGENTS.md)，再看目标目录已有的增量规则。
先选下表中与当前任务最贴近的一行。进入账号、页面探测、内容抽样等步骤或跨越公开边界时，
按需补读对应参考。找到所有者、契约和验证入口后停止，不默认加载全部参考、同类来源或平台实现。

## 先选择一个主场景

| 当前任务 | 首选参考 |
| --- | --- |
| 新建或修改单个来源、缓存、资源代理、Source API、打包、安装或开发加载 | [单来源开发与项目契约](references/source-plugin-contract.md) |
| 原生来源、Rust SDK、DLL/SO 和 ABI | [原生来源公开边界](../../../packages/mg_read_source_api/native-source-contract.md) |
| 定位搜索、分页、解析或资源链路的首个失败阶段 | [失效来源修复](references/source-repair-workflow.md) |
| 迁移旧格式或第三方仓库来源 | [旧来源迁移](references/source-migration-workflow.md) |
| 停止发布、退役或删除指定来源 | [来源退役与删除](references/source-retirement-workflow.md) |
| 同类来源整顿、全源回归、健康或简介审计 | [批量检测与整顿](references/source-batch-audit.md) |
| 运行 Node 快速检查、主程序 EXE 实际检查，判读报告 | [检查命令与结果](references/source-testing-workflow.md) |
| 抽样验证封面、正文、漫画页图、音频、视频或 HLS | [按内容类型验证](references/content-validation-matrix.md) |
| 登录、会员中心、多账号、「我的」、站内书架与收藏、底栏、升级后保留登录 | [当前源账号](references/source-account.md) |
| 音视频目录、分组、播放与刷新、会员音频、听时确认与结算 | [音频与视频来源](references/media-source-contract.md) |
| 封面或正文图片需要来源专用解码、重排或拼接 | [来源专用图片代理](references/source-image-proxy.md) |
| 只调整来源首页区块、组件或封面方向 | [来源发现组合](references/discovery-composition.md) |
| 修改发现公开类型、Runtime/Facade 解码或 Flutter 宿主渲染 | [跨层发现契约](references/discovery-contract.md) |
| 确认当前网页路由、DOM、选择器、脚本渲染或验证页 | [真实网页浏览器探测](references/real-page-browser-probing.md) |
| 选择网页读取方式，排查间歇失败、重入、预存与下载争用，验证 WebView 插件 | [WebView 选型与实战](references/webview-recipes.md) |
| 使用或修改 `ctx.webview`、浏览器会话、动态正文、原生点击与输入、无头页面 | [WebView 接口与示例](references/webview-api.md) |
| 修改 Windows/Android WebView provider 或平台状态机 | [WebView 宿主开发](references/webview-host-development.md) |

## 共同边界

- 简单来源直接写可导入的 `.mgplugin.js`。需要拆模块或管理依赖时使用完整 Node 项目，按来源共享规则
  打包为单个 JS。原生来源走 Rust Runtime 与公开 ABI，不能通过 JS 或 Node 执行 I/O。
- Node 来源只依赖 `@mgread/source-api` 的公开 `MgReadPluginContext`；不得复制 Context/WebView 类型，也不得依赖
  Runtime 私有端口、wire、PID、主应用数据库、宿主路径或原生对象。
- 来源拥有真实数据和稳定不透明的 `id/target/cursor/chapterId`；Runtime 负责校验，Flutter 负责组件实现、
  主题、尺寸、导航和交互。不得伪造缺失字段、热门词、简介或线上证据。
- 新建、迁移或修复时先核实哪些入口要求登录。站点要求账号或提供个人内容时，即使需求只提发现或播放，
  也按账号契约打通「我的」、身份核实、受限入口与退出。分别判断访客验证、公开页面可见性和会员权益。
- 普通封面、漫画页图和音视频登记经来源校验的资源描述，由 Runtime 数据面处理。来源专用的图片解码与拼接
  使用代理 URL 和可选 `getResource`；Flutter 请求时 Runtime 再转给来源，具体边界见图片代理参考。音视频仍不进入来源字节回调。
- 已有可用的静态接口无需引入页面。来源不得读取、记录、导出或手写浏览器会话的 Cookie 和验证令牌，也不得伪造 UA。
  多步操作共用页面时只调用一次 `ctx.webview.withPage`，回调内只用传入的页面执行页面命令，避免排队等待自己。
  脚本可用于定位、滚动和读取，点击、编辑、按键使用公开原生操作。
  前台验证交给用户，后台不弹窗、不抢占可见页面。

## 验证与交付

- 本技能中“快速检查”仅指仓库固定 Node 直接调用 `mgread-source-test.mjs`；“实际检查”仅指当前真实
  MgRead 主程序 EXE 的 `--source-check` / `--source-check-all` CLI。不得用 Node、`flutter test`、mock、Runtime 私有端口
  或单独构建成功冒充实际检查。视频来源的实际检查还必须出现 `playback.video`，由生产 MediaKit 表面取得首帧并
  确认播放进度前进；只有资源或 HLS 前缀可达不能算 App 可播放。
- 离线测试、快速检查、实际检查、artifact、Windows/Android 实机是不同证据。只有完成发现根页、发现子列表、
  搜索、详情、完整目录、按类型正文/媒体抽样与所有适用资源组后，才能称为全链路通过。

按主参考和来源形态运行直接测试。Node 全源检查覆盖工程和单文件，原生来源按 SDK、打包与真实宿主另验。
公开契约、testkit 或跨来源共用逻辑变化时扩大到受影响来源和全源模式。
涉及账号时单列登录、重启与升级、切源和退出结果。公共内容检查不证明私人页面或登录恢复可用。
交付时将“快速检查”与“实际检查”分成两组结果，再分列发现各表面封面、搜索封面、详情封面、目录、正文、
漫画页图、音频、视频/HLS、外部阻塞和未执行项。任何适用项未验证都只能报 `partial`，不得写“全链路通过”。
只提交本次拥有的明确文件。
