---
name: mgread-source-development
description: 开发、迁移、修复、审计、验证或退役 MgRead 数据源插件。适用于单文件 .mgplugin.js、Node 项目、原生来源、Source API、发现页与资源代理、数据源账号、个人中心与站内书架、底栏、网页登录和短信验证、手动 Cookie 登录、多账号、升级后登录丢失、会员音频与听时结算、ctx.webview、浏览器会话、隐藏或无头 WebView、动态正文、原生点击和输入、后台预存与并发下载、Windows WebView2 和 Android WebView 宿主。与来源无关的阅读器、本地书架、播放器或插件管理不适用。
---

# MgRead 数据源开发

先定位源码、最近规则、公开类型和直接测试。缺什么就选一行，按标题只读命中小节。
已有答案即停。遇到新问题再补一节，不递归打开链接。

## 按任务选择

- [新建、缓存、打包或 Source API](references/source-plugin-contract.md) · 选实现边界、Artifact 或完成条件
- [原生来源、DLL/SO](../../../packages/mg_read_source_api/native-source-contract.md)
- [搜索、分页、解析或资源失败](references/source-repair-workflow.md#先定位首个断点)
- [迁移旧来源](references/source-migration-workflow.md#先做可行性审计)
- [停发、退役或删除](references/source-retirement-workflow.md#确认精确目标)
- [批量回归、健康或简介审计](references/source-batch-audit.md)
- [检查流程](references/source-testing-workflow.md) · 选快速检查、实际检查、全链路通过标准或判读
- [封面、正文、页图或媒体验证](references/content-validation-matrix.md) · 按内容类型选节
- [账号与站内书架](references/source-account.md) · 选会话、栏目、底栏或升级排查
- [音视频分组、播放、刷新或听时结算](references/media-source-contract.md)
- [图片解码、重排或拼接](references/source-image-proxy.md#链路)
- [单源发现页区块、组件与封面](references/discovery-composition.md#组合原则)
- [跨层发现组件](references/discovery-contract.md#跨层修改清单)
- [核实路由、DOM、选择器或验证页](references/real-page-browser-probing.md#探测流程)
- [网页选型、动态正文、并发与预存](references/webview-recipes.md)
- [WebView API](references/webview-api.md) · 只查目标方法、会话或输入示例
- [WebView 宿主](references/webview-host-development.md) · 选状态机、调度或回归

## 共同边界

- 来源提供真实数据与稳定不透明的 `id/target/cursor/chapterId`，Runtime 校验，Flutter 渲染。禁止编造数据或证据。
- 新建、迁移、修复时核实访问条件。有账号要求或个人内容时按账号契约接入「我的」、身份验证、受限入口与退出。
- 禁止读取、记录、导出或手写浏览器会话的 Cookie 和验证令牌，不伪造 UA。多步操作共用一次 `withPage` 的页面。
  点击、编辑、按键用原生操作，人工验证交给前台用户，后台不弹窗、不抢占页面。

## 验证与交付

按改动选直接测试。公开契约、testkit 或多源共享逻辑变更时扩至受影响来源与全源检查，原生单验。
固定 Node 的 `mgread-source-test.mjs` 为快速检查，实际检查仅认真实主程序 EXE 的 `--source-check` 或 `--source-check-all`。
分列两者、设备结果和未验项，账号另报登录、重启、升级、切源与退出。声称全链路通过前核对「全链路通过标准」，
视频须有 `playback.video` 首帧与进度证据。适用项未验时至多报 `partial`。
