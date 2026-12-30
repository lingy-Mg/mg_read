# 数据源测试库

纯 Node 测试库，负责契约、临时宿主、单源与全源流程、标准阅读链路及有界资源探测。
不依赖 Runtime 私有端口、数据库、Cookie、Flutter 或真实插件实现。入口为 [API](index.js)、[类型](index.d.ts) 和 [CLI](bin/mgread-source-test.mjs)。

按改动只选相关一节。[匿名宿主与诊断](AI-topics.md#匿名宿主与诊断) · [资源探测与传输](AI-topics.md#资源探测与传输) ·
[CLI 与单文件](AI-topics.md#cli-与单文件)

## CLI 与验证

- 按[固定工具链](../mg_read_node_runtime/AGENTS.md#固定工具链与验证)配置 PATH 后，在本目录运行 `npm test`（Windows 用 `npm.cmd test`）。
  只验证单项时，用 `node --test` 指定 `test/testkit.test.mjs`、`test/direct-http.test.mjs` 或 `test/resource-content-type.test.mjs`。
