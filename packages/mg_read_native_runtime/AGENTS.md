# 原生数据源 Runtime

本 package 拥有 Rust worker、安装目录、C ABI 和静态链接的来源 SDK，不依赖 Node、V8 或 Flutter 业务状态。

## 初始化与传输

[abi/lib.rs](abi/lib.rs) 是唯一 ABI 定义；`sdk/` 属于插件二进制，拥有上游 HTTP、缓存和资源 HTTP 服务。
宿主不提供 HTTP/storage 回调，不搬运媒体字节。每个动态库在一个 worker 中只有一个实例。
只有已启用来源的首次内容调用可以加载动态库；导入、列表、冷启动只检查元数据。
ABI 仅 mg_source_init_v3；成功后内容、资源与关闭均走插件 HTTP。独立请求支持异步并发，断连取消对应上游，无 cancel RPC。
Windows App 用 `--stdio` 启动管理管道，Android 和独立验收工具仍用认证回环 HTTP。两种管理传输共用同一 Rust 分发器。

## 安装与 worker 生命周期

空安装检查只依赖缺失的 `catalog.json` 或其空对象，待卸载条目继续由 `Catalog::open` 处理。
导入、启停与卸载在目录互斥锁内由 `Catalog::commit_change` 写盘成功后才发布内存快照。
写入失败只回收本次导入新建的版本，保留已有归档和用户数据。初始化崩溃标记仍由加载流程管理。
资源沿用 Node 自包含 payload；统一 Facade 在下载前按引擎/来源解析当前端口，不设置内存令牌表或闲置 TTL。
启停、更新、卸载、缓存清理及代理变更由 Facade 关闭准入、确认旧进程退出后冷重启；动态库始终固定在旧 worker 中。
旧 ABI 不兼容，重新导入 abi:3 归档。初始化失败禁用来源；初始化期间崩溃由持久化 loading 标记隔离。
来源主页 `sourceUrl` 是可缺省的展示元数据；旧归档与已有安装缺省时不阻断导入或执行，显式提供的 URL 仍验证。

## 验证

- 在本目录、[SDK](sdk/Cargo.toml) 和[参考来源](../../plugins/sources/aisishuwu-native/Cargo.toml)各自的 crate 目录执行 `cargo test --locked`。
- 真实 DLL worker 走 [acceptance.py](tools/acceptance.py)，`--live` 另行访问真实来源。
  Dart Facade 见[宿主验证](../mgread_plugin_runtime/AGENTS.md#验证)。
- 协议测试不能替代 Windows/Android App、图片和播放器验收，Android 仍需真实私有 Service 退出证据。
