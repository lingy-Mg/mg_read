---
name: mgread-source-development
description: Build, migrate, repair, retire, audit or test MgRead 数据源插件 and public Source API, discovery and resource contracts. Use for 数据源账号、网页登录、短信验证、手动 Cookie 登录、多账号切换、会员音频、听时确认与结算、个人中心栏目、站内书架、底栏入口、插件升级后登录丢失, ctx.webview, browser sessions, 动态正文, 原生点击和输入, hidden/headless WebView, concurrent downloads and prefetch, or Windows WebView2 and Android provider work. Exclude unrelated reader UI, local bookshelf, player and plugin management.
---

# MgRead 数据源开发

处理真实来源及其公开 Source 边界。先按仓库 `AGENTS.md` 定位目标文件、最近规则、公开类型和直接测试；
本技能只补充来源特有且会改变决策的约束。

## 先选择一个主场景

| 当前任务 | 只读这个主参考 |
| --- | --- |
| 新建或修改单个来源、项目结构、缓存、资源代理、artifact、开发加载 | [source-plugin-contract.md](references/source-plugin-contract.md) |
| 需要登录的来源、网页验证后登录、会员中心、手动 Cookie、多账号、「我的」栏目、站内书架与收藏、底栏、升级后保留登录 | [source-account.md](references/source-account.md) |
| 会员音频、听时确认、播放器计时与扣时对账 | [media-source-contract.md](references/media-source-contract.md) |
| 封面或正文图片需要来源专用解码、重排或实时拼接 | [source-image-proxy.md](references/source-image-proxy.md) |
| 修复失效来源、搜索/分页/解析或资源链路 | [source-repair-workflow.md](references/source-repair-workflow.md) |
| 批量健康检查、同类来源整顿、全源回归、简介审计 | [source-batch-audit.md](references/source-batch-audit.md) |
| 从旧格式或第三方仓库迁移来源 | [source-migration-workflow.md](references/source-migration-workflow.md) |
| 删除、退役或停止发布来源 | [source-retirement-workflow.md](references/source-retirement-workflow.md) |
| 设计或执行快速检查、主程序 CLI 实际检查、全链路验收 | [source-testing-workflow.md](references/source-testing-workflow.md) |
| 修改通用 Source API、资源契约、安装/开发加载或 Runtime 来源生命周期 | [source-plugin-contract.md](references/source-plugin-contract.md) |
| 修改发现公开类型、Runtime/Facade 解码或 Flutter 宿主渲染 | [discovery-contract.md](references/discovery-contract.md) |
| 插件要用网页会话、脚本、动态正文、原生点击/输入、无头页面，或修改 `ctx.webview` 公开 API | [webview-api.md](references/webview-api.md) |
| 设计网页读取流程，排查偶发失败、重入、预存与下载争用，或验证 WebView 插件 | [webview-recipes.md](references/webview-recipes.md) |
| 修改 Windows/Android WebView provider 或平台状态机 | [webview-host-development.md](references/webview-host-development.md) |

## 只在命中条件时增加一个参考

- 新建、迁移或修复时先核实哪些入口要求登录。站点要求账号或提供个人内容时，即使需求只提发现或播放，也按[当前源账号](references/source-account.md)打通「我的」、身份核实、受限入口与退出。访客验证、公开页面可见和会员权益分别判断。
- 官网要求普通浏览器会话、页面渲染或用户操作，先按
  [WebView 选型与实战](references/webview-recipes.md) 区分 HTTP、隐藏读取、原生输入和人工处理。
  实现时查 [公开接口和可编译示例](references/webview-api.md)。已有可用的静态接口无需引入页面。
- 需要确认当前网页路由、DOM、选择器、脚本渲染或验证页：
  [real-page-browser-probing.md](references/real-page-browser-probing.md)
- 需要验证封面、小说正文、漫画页图、音频、视频或 HLS：
  [content-validation-matrix.md](references/content-validation-matrix.md)
- 只调整来源首页区块、组件或封面方向：
  [discovery-composition.md](references/discovery-composition.md)
- 实现音频/视频目录、分组、播放资源或刷新语义：
  [media-source-contract.md](references/media-source-contract.md)

只有公开边界真实跨域时才继续增加参考。找到所有者、契约和验证入口后停止扩读，不默认加载全部参考、
同类来源或平台实现。

## 共同边界

- 按来源复杂度选择开发方式。简单来源直接写一个可导入的 `.mgplugin.js`，编辑后即可检查和分享；
  需要拆模块或管理依赖的来源使用完整 JS 项目，发布时将全部第三方依赖打成单个 JS，仅 Node.js 内置模块可外置。
  压缩包也只承载单个 JS 入口、元数据与图标。不得恢复 Runtime npm 依赖管理，
  不得新增依赖引用扫描、动态导入检查或模块拦截器；完整规则见项目契约参考。
- 独立原生模式用 `mgread-native-abi`、Rust Runtime 和按平台编译的 DLL/SO；参考 `aisishuwu-native`。
  它与 Node 来源分别验收，原生代码不得通过 JS 或 Node 执行 I/O。
- Node 来源只依赖 `@mgread/source-api` 的公开 `MgReadPluginContext`；不得复制 Context/WebView 类型，也不得依赖
  Runtime 私有端口、wire、PID、主应用数据库、宿主路径或原生对象。
- 来源拥有真实数据和稳定不透明的 `id/target/cursor/chapterId`；Runtime 负责校验，Flutter 负责组件实现、
  主题、尺寸、导航和交互。不得伪造缺失字段、热门词、简介或线上证据。
- 普通封面、漫画页图和音视频登记经来源校验的资源描述，由 Runtime 数据面处理。来源专用的图片解码与拼接
  使用代理 URL 和可选 `getResource`；Flutter 请求时 Runtime 再转给来源，具体边界见图片代理参考。音视频仍不进入来源字节回调。
- 浏览器会话不得让来源读取、记录、导出或手写 Cookie、验证令牌和伪造 UA。需要同一页面的多步操作使用一次
  `ctx.webview.withPage`，回调内只用传入的页面执行页面命令，避免排队等待自己。脚本可用于定位、滚动和读取，
  点击、编辑、按键使用公开原生操作。前台验证交给用户，后台不弹窗、不抢占可见页面。
- 本技能中“快速检查”仅指仓库固定 Node 直接调用 `mgread-source-test.mjs`；“实际检查”仅指当前真实
  MgRead 主程序 EXE 的 `--source-check` / `--source-check-all` CLI。不得用 Node、`flutter test`、mock、Runtime 私有端口
  或单独构建成功冒充实际检查。视频来源的实际检查还必须出现 `playback.video`，由生产 MediaKit 表面取得首帧并
  确认播放进度前进；只有资源或 HLS 前缀可达不能算 App 可播放。
- 离线测试、快速检查、实际检查、artifact、Windows/Android 实机是不同证据。只有完成发现根页、发现子列表、
  搜索、详情、完整目录、按类型正文/媒体抽样与所有适用资源组后，才能称为全链路通过。

## 收尾

按主参考定义的范围运行直接测试；公开契约、testkit 或跨来源共用逻辑变化时扩大到受影响来源和全源模式。
涉及账号时单列登录、重启与升级、切源和退出结果。公共内容检查不证明私人页面或登录恢复可用。
交付时将“快速检查”与“实际检查”分成两组结果，再分列发现各表面封面、搜索封面、详情封面、目录、正文、
漫画页图、音频、视频/HLS、外部阻塞和未执行项。任何适用项未验证都只能报 `partial`，不得写“全链路通过”。
只提交本次拥有的明确文件。
