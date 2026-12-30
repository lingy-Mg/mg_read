# mgread_plugin_runtime 增量规则

本包负责 Flutter Facade、Supervisor 与平台宿主。主应用仅调用版本化 `PluginRuntime.invoke`，不接触宿主内部细节。

- Facade 与 Supervisor 从[公开入口](lib/mgread_plugin_runtime.dart)、目标 part 和相邻测试开始。
- Android Javet、私有 Node 进程或 WebView 查所选后端的 Kotlin、Dart Supervisor、公开 provider 类型和直接 contract。
- Windows WebView2/Job 查目标 C++ 或 Dart host、reverse-wire fixture 和直接测试。
- Node.js Core、安装、artifact 或内部协议变化时，按 [Node Runtime 指引](../mg_read_node_runtime/AGENTS.md)查公开类型与直接测试。

## 按任务读取

局部问题以代码与测试为准。涉及以下约束时只取命中的一节，禁止整篇加载。

- [Package 所有权](AI-topics.md#package-所有权) · [运行后端与资源归属](AI-topics.md#运行后端与资源归属) · [导入与延迟更新](AI-topics.md#导入与延迟更新)
- [账号、表单与音频计量](AI-topics.md#账号表单与音频计量) · [发现与响应预算](AI-topics.md#发现与响应预算)
- [WebView 页面调度与隐藏输入](AI-topics.md#webview-页面调度与隐藏输入) · [Android Javet 生命周期与回归](AI-topics.md#android-javet-生命周期与回归)

## 验证

在本包运行目标 Flutter 测试。跨宿主、双引擎或平台改动查[验证](AI-topics.md#验证)。
仅在需要真实站点回归时查 [WebView 联网验收](AI-topics.md#webview-联网验收)。
`test/` 默认相对本包。主应用测试、`integration_test/`、`tools/` 和 Windows 构建命令从仓库根目录执行。
