# MgRead AI 唯一入口

## 先判断任务，再取上下文

1. 先分清问答、审查、修改或验收。范围不明先搜文件名或符号。只读任务取证即停，不加载实施流程。
2. 开发先看目标文件头、最近的 `AGENTS.md`、相关实现、直接测试和公开类型。已提供的规则不重读。
3. 按问题只选一节，遇到具体缺口再补。明确所有者、契约和验证入口即停。
   不遍历链接，不预读整篇专题、其他模块或供人选用的[提示词库](.agents/README.md)。

在仓库根用 `./tools/read_ai_section.ps1 <路径> '标题'`，也可传 `'路径#锚点'`。
只传路径列标题，长节按需加 `-Page 2`。无 PowerShell 时用 `rg -n` 定位并截取相关行。

## 按需分流

- 局部约定看最近规则指向的专题。跨文件或包的边界才查[开发索引](docs/development/README.md)对应的一节。
- 改界面时按[界面改动](.agents/references/development.md#界面改动)一并修复并验证所触及的页面、弹层和控件。
- 数据源开发、修复或验收用[来源技能](.agents/skills/mgread-source-development/SKILL.md)选一个场景。
  Windows 的 Runtime 和来源只用仓库固定 Node。
- Flutter 改动收尾按[Flutter 验证与版本](.agents/references/development.md#flutter-验证与版本)执行。
  只有需要 Android 平台验证时读[设备手册](.agents/references/android-testing.md)。文档按需核对链接和内容，不升版本，不设固定数量。

## 工作边界

- 冲突顺序为用户当前要求 → `docs/core.md` → 最近的 `AGENTS.md` → 公开契约与测试。
- 只用当前工作区，不嵌套 Flutter App。Codex 新任务选已保存 `mg_read` 项目的 `local`。
  未经明确要求不建分支、worktree 或第二份检出。并行或换模型不算授权。
- 不例行读取 Memory、历史、全仓状态或包文档。仅为历史决策、并发归属、Git 诊断或提交精查相关路径。
  保留无关改动，禁止 `reset --hard`、restore/checkout 覆盖、`git add -A`、`git commit -a`。
- 生命周期、IO 和状态所有权就近说明，包内增量写最近规则或专题，跨模块约定写核心规范。新增依赖查官方资料并精确锁版。
- 失败先诊断，不原样重跑。长日志存忽略目录，仅取摘要。必要验证后中文提交自有改动，未经明确要求不推送。
