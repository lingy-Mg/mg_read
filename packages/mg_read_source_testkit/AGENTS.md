# MgRead 数据源测试库增量规则

本 package 是纯 Node.js 数据源开发测试库，拥有公共契约断言、临时宿主、单源/全源驱动、标准阅读链路和
有界资源探测；不得依赖 Runtime 私有端口、数据库、Cookie、Flutter 或真实插件实现。
公共 API 从 [index.js](index.js) 导出，类型在 [index.d.ts](index.d.ts)，命令入口为 [mgread-source-test.mjs](bin/mgread-source-test.mjs)。

## 匿名宿主与诊断

- 诊断返回阶段、稳定错误码、计数、HTTP 状态和 MIME 类型。
- 检查声明账号的来源时验证 `account.getState/getPage`。匿名测试提供受限的 `ctx.account`，不执行登录，
  不读取网站会话。账号流程由来源模拟和 Runtime 独立资料测试覆盖。
- 匿名测试可以展示表单但不能自动完成验证。`createSourceTestHarness` 提供一次性数据目录，网页弹窗仅允许
  显式注入 `openWebView` 模拟回调，默认返回 `source_dialog_interaction_required`。
- CLI 接受可选函数 `audioUsage`，匿名检查不传 `playbackSession`，不确认听时或执行结算。
- `withPage` 仅模拟有期限的串行回调、重入与句柄失效。`browser.session.fetch` 使用测试传输，
  不证明原生浏览器会话、DOM、交互或站点可用。

## 资源探测与传输

- `proxyMode: direct` 的响应按 fetch 语义流式解压 gzip/deflate/br/zstd；取消读取必须同时关闭解码器与上游连接。
  HEAD、204、205、304 不启动解码器。跨源跳转清除原站身份头，响应解析失败仅拒绝当前请求。
  回归见 `test/direct-http.test.mjs` 的回环 HTTP 用例。
- 通用助手不得替代来源专属选择器、固定内容事实或 live 断言；调用方继续拥有这些判断。
- 普通资源探测只读取首个非空响应块并立即取消。来源专用图片处理器允许有界读取单张图片，再检查处理后的
  MIME 和签名；音视频不能完整读入内存或写入 fixture。

## CLI 与验证

- CLI 只由 Node.js 驱动；外部调用不得依赖 PowerShell 包装脚本。子进程使用当前 Node 旁的 npm CLI 执行来源
  声明的构建脚本，确保仓库固定 Node 工具链继续生效。
- `--source-file` 检查可直接导入的 `.mgplugin.js`。共用文件布局读取元数据，测试用临时 ESM 入口加载，完成后清理。
- 按[固定工具链](../mg_read_node_runtime/AGENTS.md#固定工具链与验证)配置 PATH 后，在本目录运行 `npm test`（Windows 用 `npm.cmd test`）。
  只验证单项时，用 `node --test` 指定 `test/testkit.test.mjs`、`test/direct-http.test.mjs` 或 `test/resource-content-type.test.mjs`。
