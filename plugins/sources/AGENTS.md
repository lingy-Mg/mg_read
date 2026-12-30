# 真实数据源增量规则

[根规则](../../AGENTS.md)始终适用。先读目标来源入口、该目录已有的增量规则、公开类型和直接测试。
开发、修复、迁移、退役或验证时，按[数据源技能](../../.agents/skills/mgread-source-development/SKILL.md)选一份首选参考。

本目录只拥有各来源的请求、解析、稳定身份、fixture 和私有缓存；来源名称、版本、能力和
artifact 模式以单文件源码头、完整 Node 项目的 `package.json.mgread` 或原生来源构建生成的 `manifest.json` 为准。

来源容量使用根 `tools/content_limits.json` 生成的本地 `content-limits` 模块（原生来源使用 SDK `limits`）；
不要重新添加比公开内容预算更低的目录、正文、资源描述或缓存私有上限。网站实际分页和展示投影数量仍由来源拥有。

每个 Node 来源都必须在单文件源码头或 `package.json.mgread` 提供 `sourceUrl`。使用绝对 HTTP(S) URL，不含凭据、
查询或片段，Runtime 统一规范化主机、默认端口和路径尾斜线。修改来源元数据时提升插件 patch 版本，工程同步更新 lock 根版本。

- 简单来源可直接在本目录根创建 `名称.mgplugin.js`，以 `@mgread-source-v1` 文件头声明元数据，直接导入及发布。
  需要拆分模块或管理第三方依赖时使用完整 Node 项目，构建输出单个 JS，并内联全部第三方 npm 包，仅 Node.js 内置模块可外置。
  来源 `engines.node` 统一声明 `>=24`，不另设版本白名单；构建与验证仍使用仓库固定 Node/npm。
  `.mgplugin.js` 和 `.mgplugin` 压缩包共用此要求；后者只包装单个 JS、元数据与图标，不恢复 npm 依赖。
  开发用 package/lock/node_modules 留在项目中，不进入 artifact 或 Runtime generation。
  禁止新增依赖引用扫描、动态导入检查或自定义 loader；通过构建配置落实 bundle 和禁用 splitting。
- 独立原生来源使用 `mgread-native-abi` crate 的公开 ABI，Windows DLL/Android SO 分目标构建，在
  `engine=native` 归档分发；参考 `aisishuwu-native`。原生构建与验证使用 Cargo/原生工具，不经过 Node Context。
- 普通来源修复只修改目标单文件或来源目录，不联动 Runtime、Flutter 或模板，除非用户明确要求改变公开 Source 边界。
- 新增或整理测试时优先复用 `@mgread/source-testkit` 的公共契约、临时宿主、标准阅读链路和有界资源探测；
  来源专属选择器、固定内容事实与 live 断言仍留在来源目录。
- Fixture 由来源测试自行定义；live smoke 验证实际来源链路。
- 受保护来源只使用公开宿主能力并返回 `interaction_required`。`page.cdp` 按共享
  `@mgread/source-api` 声明使用；Android 当前返回 `unsupported`。
- Windows 使用仓库固定 Node。直接开发的单文件用 `mgread-source-test.mjs --source-file` 检查。工程使用固定 Node/npm，
  运行目标 package 声明的 typecheck、离线测试和 `verify`。只有请求、选择器、分页或解析变化才增加明确存在的 `test:live`。

来源可声明 `mgread.sourceState=available|disabled|invalid` 与可选 `sourceStateReason`；维护标记随插件版本发布，恢复时改回 available。
