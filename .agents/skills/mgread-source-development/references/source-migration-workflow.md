# 旧来源迁移

## 先做可行性审计

用于把旧插件格式、远程仓库来源或旧脚本迁移到 MgRead 的 Node Source API。目标为 Rust 原生插件时改看
[原生来源公开边界](../../../../packages/mg_read_source_api/native-source-contract.md)。先记录每个来源的原始标识、当前可达性、
内容类型、依赖能力、迁移状态和原因。分类至少包括：已存在、可用 `ctx.http`、可用公开 WebView、需要新增公共
契约、上游不可达、依赖不受支持、重复或明确放弃。

优先最大化可负责迁移的覆盖率，但每个跳过项必须有具体原因。暂时不可达不能自动等同于永远不兼容；需要
凭据、跨来源调用、旧 Runtime 私有 API、浏览器网络拦截、未支持转换或直接媒体缓冲的来源，在公共契约未支持前
不得用来源内旁路迁移。

## 转换边界

- 新项目遵守 [source-plugin-contract.md](source-plugin-contract.md)，只使用 `@mgread/source-api` 和公开
  `ctx.http`、`ctx.browser.session`、`ctx.webview`、`ctx.resource.proxy`、日志/错误能力。
- 旧源依赖浏览器时，先用 [WebView 实战](webview-recipes.md) 重新判断哪些请求需要页面。
  将连续导航、等待和读取迁至同一次 `withPage`。旧 `open` 队列和 `sessionV1` 兼容边界见
  [接口手册](webview-api.md)。把脚本模拟点击和赋值改为公开原生输入，分别验证可见与隐藏权限。
- 保留来源稳定身份与可回传 ID 语义，不把旧框架的内部对象、执行器或宿主状态带入新插件。
- 选择一个相同 `contentKind`、传输方式和 artifact 模式的真实来源作参考；不要复制一个全能模板。
- 若旧源依赖公开契约缺口，先把缺口作为独立跨层任务评估；迁移授权不等于授权扩大 Runtime/Flutter 协议。
- 审计记录是历史事实，不是活动插件注册表；迁移完成或来源退役时分别维护各自所有者。

## 验证与报告

按项目契约用固定 Node 检查单文件语法，工程执行 typecheck 并核对确定性 artifact。每个来源验证离线契约/fixture 和适用 live 链路。按
[content-validation-matrix.md](content-validation-matrix.md)验证实际内容：小说正文、漫画页图、音频、视频/HLS
不能互相替代。再按 [source-testing-workflow.md](source-testing-workflow.md)执行 Node 单源；Windows 环境可用时
执行主程序 EXE 实际检查。

报告总数必须满足 `已存在 + 已迁移 + 跳过 = 审计总数`，并列出每个跳过原因、当前 MgRead 覆盖总数、实际执行的
网络/平台证据和未执行项。系统 Node 或本机代理差异属于环境诊断，不得编码进来源实现。
