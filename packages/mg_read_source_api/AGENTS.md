# MgRead Source API

只定义编译期公开类型。`MgReadPluginContext`、`PluginWebViewApi` 和 `PluginWebViewPage` 只在 [index.d.ts](index.d.ts) 声明。
JS 来源通过 `@mgread/source-api` 的 `import type` 引用，不复制类型。
原生来源按[原生契约](native-source-contract.md)直接使用 [ABI](../mg_read_native_runtime/abi/lib.rs)，
不经 JS，公开语义与 Flutter `PluginRuntime` 一致。

按改动只选相关一节。[账号、表单与音频计量](AI-topics.md#账号表单与音频计量) · [WebView 与网络](AI-topics.md#webview-与网络) ·
[目录、来源状态与媒体策略](AI-topics.md#目录来源状态与媒体策略)

## 验证

- 使用 [Node Runtime 固定工具链](../mg_read_node_runtime/AGENTS.md#固定工具链与验证)。已安装该包开发依赖后，
  在本目录执行 `node ../mg_read_node_runtime/node_modules/typescript/bin/tsc -p tsconfig.json` 检查 [公开类型用例](test/usage.ts)。
- 公共字段变化须同步 Node Runtime 实现和校验、受影响来源的 typecheck、直接测试和
  [数据源技能](../../.agents/skills/mgread-source-development/SKILL.md)对应文档。
