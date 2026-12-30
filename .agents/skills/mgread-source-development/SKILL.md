---
name: mgread-source-development
description: 制作、修复、迁移和验证 MgRead 小说、漫画、音频、视频及混合数据源。用于单文件、Node 工程、原生插件、Source API、发现、账号与站内书架、听时结算、资源代理和 WebView 交互或宿主。排除无关的本地书架、阅读器和播放器改动。
---

# MgRead 数据源开发

按任务选一条。先看目标入口、局部规则、公开类型和直接测试。用根目录 `tools/read_ai_section.ps1` 取命中节，
无锚点先列标题。已有答案即停，出现具体缺口再补，勿逐项读取。

## 从任务切入

- **制作**　[选择开发形式](references/source-plugin-contract.md#选择开发形式)。按单个条目判断内容类型。
- **修复**　导入失败、仍是旧版先查[文件与激活](references/source-plugin-contract.md#识别文件与激活版本)。其他问题查[首个断点](references/source-repair-workflow.md#先定位首个断点)。
- **官网不可用**　制作、修复或复查时，按[官网故障与恢复](references/source-repair-workflow.md#官网故障与恢复)暂标错误、跟踪复查并在持续失败时提醒移除。
- **验收**　[检查命令](references/source-testing-workflow.md) · [全链路通过标准](references/source-testing-workflow.md#全链路通过标准) · [批量检查](references/source-batch-audit.md)
- **生命周期**　[迁移](references/source-migration-workflow.md#先做可行性审计) · [退役](references/source-retirement-workflow.md#确认精确目标)

文件形态不明时可运行 `python .agents/skills/mgread-source-development/scripts/inspect_source.py <本地路径>`。
仅读声明，`unknown` 需核对原始材料。

## 只查当前差异

- **内容**　[小说、漫画、音频、视频或直播](references/content-validation-matrix.md)按类型选节。[混合源与私有目录](references/content-validation-matrix.md#混合内容与私有目录)按类型分别取证。
- **资源**　[分组、播放或计费](references/media-source-contract.md) · [图片解码与拼接](references/source-image-proxy.md#链路)
- **发现**　[输入框或粘贴链接](references/discovery-composition.md#输入式发现) · [列表与分类](references/discovery-composition.md#组合原则) · [跨层组件](references/discovery-contract.md#跨层修改清单)
- **身份**　先核实访问条件。需要登录或私人内容时按[账号](references/source-account.md)处理身份、个人栏目、受限入口与退出。
- **网页**　按[站点行为](references/webview-recipes.md#从网站行为选择调用方式)选择 HTTP、会话或页面。仅按需查[网页证据](references/real-page-browser-probing.md#探测流程)、[页面方法](references/webview-api.md)或[平台宿主](references/webview-host-development.md)。
- **原生**　按[原生契约](../../../packages/mg_read_source_api/native-source-contract.md)走 SDK 和真实宿主，独立于 Node 验收。

来源只返回真实数据和稳定身份。禁止读写、记录或导出浏览器会话的 Cookie、验证令牌，禁止伪造 UA。
同页多步共用一次 `withPage`，点击和输入用原生操作，人工验证交给前台用户，后台不抢占页面。

按改动选直接测试。公共契约、testkit 或跨源逻辑变化再扩至受影响来源和全源模式。
分列固定 Node 快速检查、主程序 EXE 实际检查、设备结果与缺项。视频须有 `playback.video` 首帧与进度证据。
已失败明确报失败。适用项未验时至多报 `partial`。
