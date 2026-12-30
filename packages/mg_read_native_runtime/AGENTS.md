# 原生数据源 Runtime

本包拥有 Rust worker、安装目录、C ABI 和静态链接的来源 SDK，不依赖 Node、V8 或 Flutter 业务状态。
[abi/lib.rs](abi/lib.rs) 是唯一 ABI 定义。按任务只读相关一节。

- 动态库加载、SDK 请求、断连或管理管道见[初始化与传输](AI-topics.md#初始化与传输)。
- 导入、启停、卸载、故障隔离或资源归属见[安装与 worker 生命周期](AI-topics.md#安装与-worker-生命周期)。

## 验证

按受影响的 crate 执行 `cargo test --locked`。涉及真实 worker、Dart Facade 或平台验收时查[验证](AI-topics.md#验证)。
