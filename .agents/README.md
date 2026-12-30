# MgRead AI 资料与开发提示词

给 AI 布置任务时，选一段提示词，替换方括号里的内容即可。可以直接说清楚问题、操作步骤和预期结果，
不用粘贴整套规范。执行任务的唯一入口是根 [`AGENTS.md`](../AGENTS.md)。本页供人查找，AI 无需在开工时读取。

## 选一段提示词

| 想做什么 | 可复制的模板 |
| --- | --- |
| 先了解代码或看改动 | [只读定位](prompts/development.md#只读定位) · [代码审查](prompts/development.md#代码审查) |
| 修改主应用 | [开发功能](prompts/development.md#开发功能) · [修复故障](prompts/development.md#修复故障) · [调整界面](prompts/development.md#调整界面) |
| 排查专项问题 | [阅读与播放](prompts/development.md#阅读与播放) · [保存与同步](prompts/development.md#保存与同步) · [性能](prompts/development.md#性能) |
| 维护工程 | [重构](prompts/development.md#重构) · [跨模块改动](prompts/development.md#跨模块改动) · [补测试](prompts/development.md#补测试) · [整理文档](prompts/development.md#整理文档) |
| 开发数据源 | [新增来源](prompts/sources.md#新增来源) · [修复来源](prompts/sources.md#修复来源) · [账号与网页交互](prompts/sources.md#账号与网页交互) · [媒体资源](prompts/sources.md#媒体资源) |
| 维护数据源 | [单源验收](prompts/sources.md#单源验收) · [批量检查](prompts/sources.md#批量检查) · [迁移](prompts/sources.md#迁移) · [退役评估](prompts/sources.md#退役评估) |
| 更新 README 配图 | [主视觉、安卓机型修正和日夜主题原始提示词](../.github/readme/artwork-prompts.txt) · [输入截图](../.github/readme/screenshots/) |

例如，想先知道阅读进度保存在哪里，可以直接发这段。

```text
按根 AGENTS.md 只读排查。用户从书架打开本地 TXT，翻页后退出，再次打开时如何恢复位置？
请沿这条路径列出谁读取、谁保存进度，以及现有测试覆盖到哪一步。附关键文件和函数，不修改或提交。
```

## 按任务读取

简单问答只查对应代码。修改阅读器进度时，可直接选「语义位置与进度」。只有问题涉及宿主持久化时，
再查对应的跨模块约定。验证阶段再选测试和版本说明。链接列出可选资料，无需依次打开。

在仓库根运行[按章节读取工具](../tools/read_ai_section.ps1)。下面三条命令分别演示列出标题、取一个专题、取一段提示词。

```powershell
./tools/read_ai_section.ps1 packages/mg_read_reader_ui/AI-topics.md
./tools/read_ai_section.ps1 packages/mg_read_reader_ui/AI-topics.md '语义位置与进度'
./tools/read_ai_section.ps1 '.agents/prompts/development.md#修复故障'
```

工具遇到下一个标题就停止，子节单独读取。长节分页，看到续读提示后按需加 `-Page 2`。
没有 PowerShell 时，可按标题或关键词定位行号，仅读相邻内容。

## 维护规则和工具

| 要查或更新的内容 | 所在位置 |
| --- | --- |
| 通用工作方式、验证与提交 | [根规则](../AGENTS.md) · [Copilot 兼容入口](../.github/copilot-instructions.md)只指向根规则 |
| 跨模块约定 | 从[开发索引](../docs/development/README.md)定位相关章节 |
| 界面、阅读与播放 | [动效](../packages/mg_read_motion/AGENTS.md) · [阅读器](../packages/mg_read_reader_ui/AGENTS.md) · [音频](../packages/mg_read_audio_player/AGENTS.md) · [视频](../packages/mg_read_video_player/AGENTS.md) · [手机辅助 TV](../lib/features/tv_companion/AGENTS.md) |
| Runtime 和平台宿主 | [Flutter Facade](../packages/mgread_plugin_runtime/AGENTS.md) · [Node](../packages/mg_read_node_runtime/AGENTS.md) · [固定工具链与验证](../packages/mg_read_node_runtime/AGENTS.md#固定工具链与验证) · [原生 Runtime](../packages/mg_read_native_runtime/AGENTS.md) |
| 数据源边界和局部规则 | [Source API](../packages/mg_read_source_api/AGENTS.md) · [测试库](../packages/mg_read_source_testkit/AGENTS.md) · [来源共用规则](../plugins/sources/AGENTS.md) · [各来源的补充说明](#各来源的补充说明) |
| 数据源开发流程和默认提示词 | [技能与专项参考索引](skills/mgread-source-development/SKILL.md) · [技能名称和默认提示词](skills/mgread-source-development/agents/openai.yaml) |
| 界面检查、验证和版本更新 | [界面改动](references/development.md#界面改动) · [Flutter 验证与版本](references/development.md#flutter-验证与版本) · [Android 测试手册](references/android-testing.md)仅在需要 Android 平台验证时读取 |

模板只描述具体需求。通用规则放根入口，模块入口只写适用条件和关键边界。
已有 `AI-topics.md` 的模块把详细规则放在对应小节，从同目录的 `AGENTS.md` 链接过去。

## 各来源的补充说明

这里只索引已有独立 `AGENTS.md` 的来源。其他来源从[共用规则](../plugins/sources/AGENTS.md)和[目标源码](../plugins/sources/)开始。

- 小说 · [久久小说网](../plugins/sources/aijjxs-novel/AGENTS.md) · [爱丽丝书屋](../plugins/sources/aisishuwu/AGENTS.md) ·
  [爱丽丝书屋原生测试版](../plugins/sources/aisishuwu-native/AGENTS.md) · [抖音小说-笔趣阁](../plugins/sources/douyinxiaoshuo-biquge/AGENTS.md) ·
  [爱下电子书](../plugins/sources/ixdzs-novel/AGENTS.md) · [晋江公开阅读](../plugins/sources/jjwxc-novel/AGENTS.md) ·
  [七猫](../plugins/sources/qimao-novel/AGENTS.md) · [全本小说网](../plugins/sources/quanben-novel/AGENTS.md) ·
  [速读谷](../plugins/sources/shudugu/AGENTS.md) · [书旗](../plugins/sources/shuqi-novel/AGENTS.md) ·
  [少年小说网](../plugins/sources/snxsw-novel/AGENTS.md) · [UAA](../plugins/sources/uaa-novel/AGENTS.md)
- 漫画 · [P5 韩漫](../plugins/sources/p5hanman/AGENTS.md) · [WNACG](../plugins/sources/wnacg-comic/AGENTS.md)
- 音频 · [昊昊享听](../plugins/sources/haohao-audio/AGENTS.md) · [十音](../plugins/sources/shiyin-audio/AGENTS.md) · [悦听听书](../plugins/sources/yueting-audio/AGENTS.md)
- 视频 · [哔哩哔哩](../plugins/sources/bilibili-video/AGENTS.md) · [樱花动漫](../plugins/sources/yinghuadongman/AGENTS.md) · [IPTV 聚合](../plugins/sources/zhi35-iptv/AGENTS.md)
