# MgRead source API

本 package 只保存数据源编译期可见的公开声明，不实现 Runtime、校验或宿主行为。
JS 来源的 `MgReadPluginContext`、`PluginWebViewApi` 和 `PluginWebViewPage` 只由 [index.d.ts](index.d.ts)
声明。来源通过 `@mgread/source-api` 的 `import type` 引用，禁止在来源目录复制 Context 或 WebView 子集。

原生来源遵循[原生契约](native-source-contract.md)，直接消费 [ABI crate](../mg_read_native_runtime/abi/lib.rs)。
不复制 Node Context，也不通过 JS 适配器执行。公开内容语义仍与 Flutter `PluginRuntime` 保持一致。

## 账号、表单与音频计量

声明账号时导出 `PluginAccountModule`，可通过 `PluginBottomItem` 声明账号页面。网页模式 `PluginWebsiteAccount`
只在 `getState/getPage` 回调内按清单 ID 调用 `ctx.account.session.fetch`。表单模式 `PluginFormAccount`
由来源管理自己的登录态，`getState` 返回一个当前可用的表单，不能申请网页会话或在状态检查时启动验证。

`PluginAccountProfile` 只描述身份和详情，`getState().entries` 按 `PluginAccountEntry` 声明登录后的个人栏目。
栏目与 `navigation.bottom` 独立，指向同一个 `target` 时复用页面。显式空数组表示不展示栏目。
保留旧来源的 `categoryCollection` 兼容路径，不能与 `entries` 混用。

通用表单的组件、提交、回复与网页回调契约由 `PluginDiscoveryFormDialogComponent`、`PluginDialogSubmission`、
`PluginDialogReply` 和 `PluginDialogApi` 定义。来源通过 `ctx.dialog` 判断宿主支持，带登录态的请求声明
`sensitive: true`。表单数据不进入搜索、发现导航、持久化或诊断。

零字段动作可声明 `toggleValue` 与 `direct`。前台任务仅供表单账号使用，支持时
`ctx.dialog.accountForeground` 为 true。登录后由 `getState` 按需返回 `foregroundIntervalSeconds`，
由宿主通过 `onForeground({signal})` 通知来源，取消后不得继续启动新请求。

单个无附加动作的密码输入用 `ctx.dialog.maxPasswordLength ?? 1024` 协商。只有当前身份变化的成功回复带
`accountChanged: true`。可选 `audioUsage` 导出按 `PluginAudioUsageHandler` 处理确认后的计量事件。
`PluginAudioContentRequest.playbackSession` 只由交互播放器提供，`PluginAudioUsageOffer` 与 media 同级。

## WebView 与网络

页面回调 `withPage` 的句柄只在回调内有效。兼容旧宿主的来源通过方法存在性判断选择原有路径，
不得在新接口抛错后重新执行旧路径。`browser.session.fetch` 由宿主管理 HTTPS 会话，无页面导航。
`network: "source"` 仅供 `withPage` 的隐藏匿名阅读任务使用。Android 跟随显式来源 HTTP 网络配置，
桌面沿用默认页面网络。来源不能提供代理端点，不能同时申请可见页面、原生输入或原始 CDP。

## 目录、来源状态与媒体策略

`PluginChaptersRequest` 定义可选视频整组加载；源导出 `deferredGroups = true` 后由 Node Runtime 协商
`supportsDeferredGroups`。未协商时保持完整目录；缺省 deferred 等同 false，禁止把普通空组当作待加载。

来源维护状态 `PluginSourceState` 的元数据缺省为 available；disabled/invalid 仅拦截发现、搜索与建议，已缓存内容归主应用所有。

`PluginHlsAdFilter` 为可选的声明式 VOD 差异分析策略。Runtime 在清单数据面做统计筛选和有界 TS 时钟复核；不增加媒体字节回调，不允许来源提交任意匹配代码。旧宿主可忽略该可选描述，只有包含对应 Runtime 支持的宿主才会实际过滤。

## 验证

- 使用 [Node Runtime 固定工具链](../mg_read_node_runtime/AGENTS.md#固定工具链与验证)。已安装该包开发依赖后，
  在本目录执行 `node ../mg_read_node_runtime/node_modules/typescript/bin/tsc -p tsconfig.json` 检查 [公开类型用例](test/usage.ts)。
- 公共字段变化须同步 Node Runtime 实现和校验、受影响来源的 typecheck、直接测试和
  [数据源技能](../../.agents/skills/mgread-source-development/SKILL.md)对应文档。
