# 单来源开发与项目契约

## 选择开发形式

先用一条真实条目确认入口、身份、目录和实际内容。只有网址时先观察公开页面或接口，不能从站名猜类型。
用户只给了目标时，根据依赖、现有工程和交付方式自行判断。保留已有工程形态，除非它妨碍目标或用户要求迁移。

| 需求 | 首选实现 | 最早的可验证结果 |
| --- | --- | --- |
| 逻辑可内联，无第三方包，使用公开宿主能力 | [直接写单文件](#直接开发单文件) | 同一文件能导入并从真实入口取到一个样本 |
| 拆模块、使用第三方库、独立构建或大量 fixture | [Node 工程](#工程构建与开发加载) | 由源码构建并通过离线样例，按声明打包 |
| 明确要求原生 ABI 或维护 Rust 来源 | [原生来源](#原生来源) | SDK 与对应平台 worker 可调用 |
| 拿到外部旧规则或其他阅读器脚本 | [迁移审计](source-migration-workflow.md#先做可行性审计) | 确认可复用的数据、稳定身份和不可迁移能力 |

交付一个 JS 文件也可以从工程构建。使用 WebView、登录或提供视频都不能单独决定工程形式。
先打通真实入口 → 详情 → 目录 → 一项内容，再补目标范围内的分页、资源、权限和异常。这个样本只证明该路径。

## 识别文件与激活版本

看实际文件头或归档根元数据。形式不明时可用[离线辨识助手](../scripts/inspect_source.py)读取一个本地目标。
从仓库根执行 `python .agents/skills/mgread-source-development/scripts/inspect_source.py plugins/sources/webdav`。
输出只含形态、声明的内容和账号模式、打包方式与适用的快速检查参数。它不执行来源，也不证明安装或线上可用。

| 输入证据 | 处理方式 |
| --- | --- |
| `/* @mgread-source-v1` | 可编辑的 `.mgplugin.js` 源码，可直接导入或用 `--source-file` |
| 目录下 `package.json` 有 `mgread` | 修改工程源码。仓库已收录工程用 `--source`。即使 `packageMode=single-file` 也按工程检查 |
| `/* @mgread-plugin-v2` 或旧 `// @mgread-plugin-v1` | 已构建的 JS 产物，回工程修改再构建。仅有产物时核对导入和激活，不传给 `--source-file` |
| `.mgplugin` 内有根 `package.json` 及 Node 入口 | Node 归档，查构建与安装。不能当直接单文件运行 |
| `Cargo.toml` 声明 `cdylib` 及 MgRead 原生 SDK 或 ABI 依赖 | 原生工程，检查打包脚本和生成清单，不能推断内容类型 |
| `manifest.json` 声明 `engine=native` 且有目标平台库 | 原生归档，核对 ABI 与目标平台，走原生宿主 |

`quickCheck: null` 表示没有直接推荐的参数。识别 Cargo 需 Python 3.11+，旧环境可直接指定生成清单。
助手只查普通存储或 Deflate ZIP 的根清单，元数据限读 512 KiB。`unknown` 返回码为 1，不等于插件损坏。
证据冲突或无法识别时保留原件，先查[单文件读取器](../../../../packages/mg_read_node_runtime/src/plugin-single-file.ts)或原生清单。
不要靠改后缀或直接编辑产物绕过校验。只有发布文件时明确缺少可重建的源码，仍可诊断元数据和安装问题。

“导入后还是旧版”先比对插件 ID、渠道、启用状态、待激活与实际运行版本。同 ID 的开发项目可能遮住已安装版。
区分冷启动激活失败回退、开发构建未成功和来源标记为 `disabled/invalid`。保留原安装和用户数据，勿先清缓存或重装。

## 适用范围

用于新建来源、修改单个来源能力，或处理项目结构、缓存、资源代理、artifact、安装和开发加载。先读取
[来源共享规则](../../../../plugins/sources/AGENTS.md)、目标来源的源码头或 `package.json` 和直接测试。
需要对照时再选一个最接近的真实来源。原生来源先看[原生公开契约](../../../../packages/mg_read_source_api/native-source-contract.md)。

事实入口：

- Node 宿主 Context 只在[公开类型](../../../../packages/mg_read_source_api/index.d.ts)声明。
- Runtime Context 与内容校验：`packages/mg_read_node_runtime/src/plugin-manager-contract.ts`、
  `plugin-content-types.ts`、`plugin-content-validation.ts`
- 项目与 artifact：`plugin-package.ts`、`plugin-single-file.ts`、`plugin-archive.ts`

不要从本参考推断当前字段或版本；共享类型、Runtime 校验和测试是事实来源。

## 实现边界

- Node 来源只用公开 `MgReadPluginContext`，不依赖 Runtime 私有端口、wire、PID、主程序数据库、宿主路径或原生对象。
- 目录、正文、资源描述与缓存容量使用根 `tools/content_limits.json` 生成的本地 `content-limits` 或原生 SDK `limits`。
  不另设更低的私有上限，站点分页与展示投影仍由来源决定。
- 接入「我的」、会员或站内书架时，按[当前源账号](source-account.md)选择 `PluginWebsiteAccount` 或
  `PluginFormAccount`，通过 `PluginAccountModule` 提供身份与栏目。升级前核对登录网址、读取范围或自管会话的存储兼容性。
- Node 来源使用兼容固定后端版本的 ESM。单文件直接开发时以 `@mgread-source-v1` 文件头为元数据；工程开发时以
  `package.json.mgread` 和包版本为准。
- 在 `.ts`/`.mts` 中从 `@mgread/source-api` 使用 `import type`；来源可以声明自己的内容结果类型，但不能复制
  `MgReadPluginContext`、`PluginWebViewPage`、`PluginWebViewApi` 或其字段子集。
- 模块导入不得访问未注入 Context；`activate(ctx)` 只保存公开上下文，不创建 Worker、子进程、native addon、
  第二 VM 或自定义 loader。
- 标准链路是 `discover/search/getDetail/getChapters/getContent`。必填值存在，未知值显式 `null`，零值不是未知，
  集合始终为数组；稳定 ID 不能用标题、索引或页码代替。
- 来源退化可声明 `mgread.sourceState=disabled|invalid` 和可选 `sourceStateReason`；缺省为 `available`，修复后恢复并升级插件 patch。
  该状态随 artifact 传播，仅限制发现、搜索和建议，不删除主应用内容缓存；不复用 Runtime 安装启停字段。
- 私有缓存按项目声明区分发现/搜索与详情/目录；stale 可读、刷新单飞、失败按 miss。日志记录能力阶段和结果。

## 内容与资源

公开静态接口已够用时无需页面。浏览器脚本只用于定位、滚动和读取，同页命令只用 `withPage` 回调传入的页面。
受保护来源使用公开宿主能力，人工验证返回 `interaction_required`。`page.cdp` 按公开声明使用，Android 返回 `unsupported`。
音视频不进入来源字节回调。

小说返回 `text`，漫画返回有序 `pages`，音频/视频返回资源描述。封面和内容资源先校验协议、origin、路径和
必要 headers，再交给 `ctx.resource.proxy`；loopback URL 中的描述是可逆编码，不提供加密或认证。图片若需来源
专用解码或拼接，改读 [source-image-proxy.md](source-image-proxy.md)，通过代理 URL 和可选 `getResource` 在读取时处理。

若当前来源涉及发现组合或媒体，只增加入口中对应的条件参考。网页动态渲染或需要同一浏览器会话时，
按 [WebView 实战](webview-recipes.md) 选型，使用[公开接口](webview-api.md)。
直接安装的 JS 与打包项目都从来源 Context 获取这些能力，不能复制宿主代码或自行实现输入。实现后按
[content-validation-matrix.md](content-validation-matrix.md)选择该 `contentKind` 的验证，不把“返回非空对象”
当成内容可用。

## Artifact 与开发生命周期

- 每个 Node 来源在单文件头或 `package.json.mgread` 提供绝对 HTTP(S) `sourceUrl`，不含凭据、查询或片段。
  Runtime 规范化主机、默认端口与路径尾斜线。改元数据升插件 patch，工程同步 lock 根版本。
  工程 `engines.node` 声明 `>=24`，不另设版本白名单，构建和验证用仓库固定 Node/npm。
- 按[直接单文件](#直接开发单文件)、[工程构建](#工程构建与开发加载)或[原生来源](#原生来源)只选一节。

## 直接开发单文件

- **简单来源**直接创建并维护 `名称.mgplugin.js`，可参考真实实现 `plugins/examples/bilibili-audio.mgplugin.js`。
  首行写 `/* @mgread-source-v1`，随后写 JSON，单独一行 `*/` 结束元数据，下面是标准 ESM 导出。
  元数据填写 `id`、`displayName`、插件 `version`、`pluginApi`（当前为 1）、`sourceUrl` 和 `contentKinds`，
  按需填写 `description`、`r18`、维护状态和 `icon`。图标声明形如 `"icon": { "mediaType": "image/png", "encoding": "base64" }`，
  数据放在最后的 `/* @mgread-source-icon` 注释里，支持 PNG、JPEG、WebP，解码后最多 256 KiB。
  文件可直接导入、导出和分享。保持插件 ID 稳定，发布修改时升插件版本。使用 Node 内置模块、公开宿主能力和文件内的逻辑。
  纳入仓库发布时把单文件放到 `plugins/sources` 根目录，合集和在线目录直接使用该文件。
- [开发目录扫描](../../../../packages/mg_read_node_runtime/src/development-plugin-registry.ts)选择工程子目录。
  单文件被合集或 testkit 枚举，不代表主程序已加载它。核实真实导入的文件、ID 和版本。

## 工程构建与开发加载

- 完整 JS 项目可拆分模块、管理依赖、组织测试，然后把执行代码构建为一个兼容固定后端版本的 ESM JS。
  `single-file` 发布 `.mgplugin.js`；`archive` 发布 `.mgplugin`
  压缩包，内部同样是单个 JS 入口及元数据、图标。压缩包没有 npm 依赖恢复语义。
- 工程打出的 `.mgplugin.js` 使用 `@mgread-plugin-v2` 可读 JSON 注释头，随后是 ESM 代码，可选 Base64 图标位于
  末尾的 `@mgread-plugin-icon` 注释。Runtime 按文件头选择解析器，仍可读取 v1。格式版本独立于插件版本和 Source API。
  共用布局在 `packages/mg_read_node_runtime/src/plugin-single-file-layout.ts`，不要在来源中复制编码器。
- 开发项目可用 npm 管理构建工具和源码依赖，但构建必须启用 bundle、禁用 splitting，并内联所有使用的
  第三方包；仅 Node.js 内置模块可外置。不得用 external 或 packages: external 绕过打包。
- 产物不得包含源码、lock、本地依赖目录或 `node_modules`；descriptor、图标、大小、SHA-256 和包内容必须可复核。
- 不新增引用扫描、动态 import 检查、依赖白名单扫描或自定义 loader。打包要求由构建配置落实，
  导入、安装、导出、同步、删除不下载、恢复、管理或统计 npm 依赖。
- Windows 的工程开发加载在静默窗口后执行来源声明的 `npm run build`，不加载 TypeScript、不启动 watch、也不自动
  安装依赖。generation 只加载打包后的单个 JS，不复制或链接项目依赖目录。候选 build 与 activate
  都成功后才替换 generation；失败保留旧版本。
- Runtime 启动优先建立已校验元数据快照，来源代码在首次能力调用或传输时单飞加载。诊断来源数量与启动性能时
  测量实际扫描、快照、加载事件和首次调用，不根据目录数猜测。

## 原生来源

原生来源直接使用 `packages/mg_read_native_runtime/abi` 定义的 `mgread-native-abi`，不经 JS 或 Node 执行 I/O。
`engine=native` 归档包含分目标构建的 Windows DLL 和 Android SO，以及 ABI v3 初始化 manifest。
来源 SDK 拥有 HTTP 内容/资源调用及断连取消，Rust 宿主拥有安装与共享 worker 生命周期。参考
[原生测试来源](../../../../plugins/sources/aisishuwu-native/AGENTS.md)。单 JS 打包要求只适用于 Node 引擎。

## 公开接口变更

通用 Source API 或生命周期变化先修改 `packages/mg_read_source_api` 的公开声明，再同步 Runtime 实现与校验、
wire/Facade/Flutter 宿主中真实受影响的边界、直接测试和一个参考来源。不要为单一站点把来源专用字段扩展成
公共协议；稳定的跨模块约束才更新对应核心章节。

## 完成条件

- Node 来源测试优先复用 `@mgread/source-testkit` 的公共契约、临时宿主、标准阅读链路和有界资源探测。
  来源目录自定义 fixture、选择器、固定事实与 live 断言，live smoke 验证真实链路。
- 单文件直接开发用固定 Node 执行 `node --check <名称.mgplugin.js>`，按需运行直接测试，再用同一个文件导入。
  快速检查使用 `mgread-source-test.mjs --source-file <名称.mgplugin.js>`，可加 `--search-query <真实可搜的关键词>`。
- 完整 Node 项目用固定 Node/npm 运行来源声明的 typecheck、fixture/离线测试和 `verify`，构建 artifact 并验证确定性和包内容。
  请求、选择器、分页或解析变化才加 `test:live`。安装语义变化时使用临时 Runtime 数据根做冷安装与激活。
- Node 来源按[检查流程](source-testing-workflow.md)执行适用的快速检查与主程序实际检查。
- 原生来源用 Cargo 构建，按[原生 Runtime 验证](../../../../packages/mg_read_native_runtime/AGENTS.md#验证)检查 SDK、worker 与真实宿主。
  涉及双引擎并存时按[宿主验证](../../../../packages/mgread_plugin_runtime/AGENTS.md#验证)检查正常包，单独的 native-only 结果无法证明并存。
