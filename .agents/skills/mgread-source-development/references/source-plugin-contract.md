# 单来源开发与项目契约

## 适用范围

用于新建来源、修改单个来源能力，或处理项目结构、缓存、资源代理、artifact、安装和开发加载。先读取
`plugins/sources/AGENTS.md`、目标来源的源码头或 `package.json`、直接测试和一个最接近的真实来源。

事实入口：

- 唯一宿主 Context 声明：`packages/mg_read_source_api/index.d.ts`
- Runtime Context 与内容校验：`packages/mg_read_node_runtime/src/plugin-manager-contract.ts`、
  `plugin-content-types.ts`、`plugin-content-validation.ts`
- 项目与 artifact：`plugin-package.ts`、`plugin-single-file.ts`、`plugin-archive.ts`

不要从本参考推断当前字段或版本；共享类型、Runtime 校验和测试是事实来源。

## 实现边界

- 个人中心见 `PluginAccountModule`、`PluginAccountProfile`、`PluginAccountEntry` 和 `PluginBottomItem`。
  在 `getState().components` 中提供真实资料。昵称、头像、简介、状态由宿主排版，详情项收在账号菜单。
  登录后的 `entries` 依次声明 `id/label/target` 和可选 `icon/count`，空数组隐藏快捷入口。
  `target` 与底栏相同时共用一个页面，其他目标进入个人子页。只在点击时执行 `getPage`。
  旧版 `categoryCollection` 与 `entries` 互斥。没有栏目声明时保留旧底栏入口。
- 网站登录见 `PluginWebsiteAccount` 和番茄小说来源。
  在 `account.loginUrl` 声明与 `sourceUrl` 同源的 HTTPS 网页，将只读地址注册到 `account.reads`。
  网站自行处理短信、验证码和密码。账号模块的 `getState()` 返回登录状态和资料组件，
  `getPage(request)` 返回 `document` 或 `append`。只在这两个回调内按 ID 使用
  `ctx.account.session.fetch({id})`。未登录的私有页用 `ctx.errors.raise('interaction_required')`。
  `navigation.bottom` 可声明至多两个账号页，当前源切走后入口与私有视图一并撤下。
  匿名发现与自动检查不可发码或登录。旧入口只在 `ctx.account` 不存在时保留。
- 短信表单账号见 `PluginFormAccount` 和喜马拉雅来源。状态中保留当前的 `formDialog`，
  由宿主触发登录或通过账号菜单触发退出。状态检查不能发码或弹出验证窗口。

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

小说返回 `text`，漫画返回有序 `pages`，音频/视频返回资源描述。封面和内容资源先校验协议、origin、路径和
必要 headers，再交给 `ctx.resource.proxy`；loopback URL 中的描述是可逆编码，不提供加密或认证。图片若需来源
专用解码或拼接，改读 [source-image-proxy.md](source-image-proxy.md)，通过代理 URL 和可选 `getResource` 在读取时处理。

若当前来源涉及发现组合或媒体，只增加入口中对应的条件参考。网页动态渲染或需要同一浏览器会话时，
按 [WebView 实战](webview-recipes.md) 选型，使用[公开接口](webview-api.md)。
直接安装的 JS 与打包项目都从来源 Context 获取这些能力，不能复制宿主代码或自行实现输入。实现后按
[content-validation-matrix.md](content-validation-matrix.md)选择该 `contentKind` 的验证，不把“返回非空对象”
当成内容可用。

## Artifact 与开发生命周期

- **简单来源**直接创建并维护 `名称.mgplugin.js`，可参考真实实现 `plugins/examples/bilibili-audio.mgplugin.js`。
  首行写 `/* @mgread-source-v1`，随后写 JSON，单独一行 `*/` 结束元数据，下面是标准 ESM 导出。
  元数据填写 `id`、`displayName`、插件 `version`、`pluginApi`（当前为 1）、`sourceUrl` 和 `contentKinds`，
  按需填写 `description`、`r18`、维护状态和 `icon`。图标声明形如 `"icon": { "mediaType": "image/png", "encoding": "base64" }`，
  数据放在最后的 `/* @mgread-source-icon` 注释里，支持 PNG、JPEG、WebP，解码后最多 256 KiB。
  文件可直接导入、导出和分享。保持插件 ID 稳定，发布修改时升插件版本。使用 Node 内置模块、公开宿主能力和文件内的逻辑。
  纳入仓库发布时把单文件放到 `plugins/sources` 根目录，合集和在线目录直接使用该文件。
- **复杂来源**可用完整 JS 项目拆分模块、管理依赖、组织测试，然后把执行代码构建为一个兼容固定后端版本的 ESM JS。
  `single-file` 发布 `.mgplugin.js`；`archive` 发布 `.mgplugin`
  压缩包，内部同样是单个 JS 入口及元数据、图标。压缩包没有 npm 依赖恢复语义。
- 工程打出的 `.mgplugin.js` 使用 `@mgread-plugin-v2` 可读 JSON 注释头，随后是 ESM 代码，可选 Base64 图标位于
  末尾的 `@mgread-plugin-icon` 注释。Runtime 按文件头选择解析器，仍可读取 v1。格式版本独立于插件版本和 Source API。
  共用布局在 `packages/mg_read_node_runtime/src/plugin-single-file-layout.ts`，不要在来源中复制编码器。
- 独立原生模式的 C ABI 由 `packages/mg_read_native_runtime/abi` 定义，`engine=native` 归档包含
  初始化 ABI v3 manifest 与预编译 DLL/SO；来源 SDK 拥有 HTTP 内容/资源调用及断连取消，Rust 宿主拥有安装与共享 worker 生命周期。参考
  `aisishuwu-native`，使用 Cargo 构建及真实 native-only App 验收，既有单 JS 打包要求只适用于 Node 引擎。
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

通用 Source API 或生命周期变化先修改 `packages/mg_read_source_api` 的公开声明，再同步 Runtime 实现与校验、
wire/Facade/Flutter 宿主中真实受影响的边界、直接测试和一个参考来源。不要为单一站点把来源专用字段扩展成
公共协议；稳定的跨模块约束才更新对应核心章节。

## 完成条件

- 单文件直接开发用固定 Node 执行 `node --check <名称.mgplugin.js>`，按需运行直接测试，再用同一个文件导入。
  快速检查使用 `mgread-source-test.mjs --source-file <名称.mgplugin.js>`，可加 `--search-query <真实可搜的关键词>`。
- 完整项目用固定 Node/npm 运行来源声明的 typecheck、fixture/离线测试和 `verify`，构建 artifact 并验证确定性和包内容。
  请求、选择器、分页或解析变化才加 `test:live`。安装语义变化时使用临时 Runtime 数据根做冷安装与激活。
- 按 [source-testing-workflow.md](source-testing-workflow.md)执行适用的 Node/App CLI 验收。
