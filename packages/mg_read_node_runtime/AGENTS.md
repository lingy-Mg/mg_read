# mg_read_node_runtime 增量规则

本包负责 Node Core、内部协议与插件生命周期。仅改 Runtime 时不扩展到应用 UI、Reader、模板或真实来源。

- Node Core、安装、artifact、协议或插件调用从目标实现、[公开入口](src/index.ts)、fixture 和直接测试开始。
  来源可见的类型见 [source API](../mg_read_source_api/AGENTS.md)。
- Flutter Facade 任务按[同级 package 指引](../mgread_plugin_runtime/AGENTS.md)查公开入口和相邻测试。
- Node/Javet/ABI 升级只读[版本矩阵](docs/runtime-version-matrix.md)的当前选择、平台和待验证部分。
- WebView 宿主查目标平台实现、公开 provider 类型和直接 contract。仅当来源公开能力变化时查 `mgread-source-development` 的对应参考。

## 按任务读取

局部问题以代码与测试为准。涉及以下约束时只取命中的一节，不预加载整篇、其他平台或来源。

- [Package 所有权](AI-topics.md#package-所有权) · [安装、批次与更新](AI-topics.md#安装批次与更新) · [桌面与 Android 打包](AI-topics.md#桌面与-android-打包)
- [账号、表单与音频计量](AI-topics.md#账号表单与音频计量) · [发现与响应预算](AI-topics.md#发现与响应预算)
- [浏览器任务与网络](AI-topics.md#浏览器任务与网络) · [视频资源处理](AI-topics.md#视频资源处理)

## 固定工具链与验证

将本包下对应目录的绝对路径放在当前进程 `PATH` 最前，禁止回退全局 Node/npm。
Windows 用 `tools/node-v26.10.0-win-x64` 和 `npm.cmd`，macOS arm64 用 `tools/node-v26.10.0-darwin-arm64/bin` 和 `npm`。
本包构建和测试查[固定工具链与验证](AI-topics.md#固定工具链与验证)。
