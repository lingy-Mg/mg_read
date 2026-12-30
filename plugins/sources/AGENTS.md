# 真实数据源

只处理目标单文件或来源目录，先看该源规则、入口和直接测试。除非用户明确要求改变公开 Source 边界，
不联动 Runtime、Flutter 或模板。来源只拥有请求、解析、稳定身份、fixture 和私有缓存。

- 需要专项流程时，从[技能](../../.agents/skills/mgread-source-development/SKILL.md)选当前问题。新增或改打包查[项目契约](../../.agents/skills/mgread-source-development/references/source-plugin-contract.md#artifact-与开发生命周期)。
- 单文件头、工程 `package.json.mgread` 或原生 `manifest.json` 决定元数据。改元数据升插件 patch，工程同步 lock。
- Node 只用公开 `@mgread/source-api`，不复制类型或访问宿主内部。人工验证返回 `interaction_required`。
  容量沿用生成的 `content-limits` 或 SDK `limits`，不另设更小上限。
- 固定 Node 单文件用 `--source-file`，工程跑声明的 typecheck、离线测试与 `verify`。请求、选择器、分页或解析变化才加已有 `test:live`。
  原生走 [Cargo 与宿主](../../packages/mg_read_native_runtime/AGENTS.md#验证)，不经过 Node。
