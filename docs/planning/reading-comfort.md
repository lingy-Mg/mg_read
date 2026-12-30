# MgRead 阅读与听书小改进

建议首批只改三处。首页和阅读正文保持原样，沿用已有数据、控件和操作。整批不新增常驻按钮、设置项、引导弹窗、后台任务或存储字段。

## 1. 观看与阅读记录沿用书架习惯

在书架选过「模糊封面」的书，打开记录页时也保持模糊。找书时，原来的副标题可以直接告诉读者上次读到哪里。

| 记录 | 副标题示例 | 右侧时间 |
| --- | --- | --- |
| 小说 | 第 38 章 · 作者 · 来源 | 昨天 |
| 漫画 | 第 7 话 · 来源 | 今天 |

- 先补封面。按书架条目 ID 沿用现有模糊设置，同名作品互不影响。首屏、下拉刷新和图片加载完成时都不能闪出原图。取消模糊后，两处一起恢复。
- 章号放在已有单行副标题开头，沿用书架的章序口径。位置缺失、无效或无法确认时保留原文案，音视频保持原样。窄屏下优先看清章号，保留日期和原有点击行为。

在[记录页](../../lib/features/library/presentation/reading_history_page.dart)和[书架展示数据](../../lib/features/library/presentation/library_home_view_data.dart)处理。用[记录页测试](../../test/features/library/presentation/reading_history_page_test.dart)和[展示数据测试](../../test/features/library/presentation/library_home_view_data_test.dart)验证同名书、首章、未知进度和窄屏混排。

## 2. 再点「目录」，找回正在读的那一章

读到第 312 章，翻目录看了第 900 章的章名。此时再点已选中的「目录」，列表回到第 312 章，正文和阅读进度都留在原处。

- 仅在「目录」已选中时响应。切到书签再切回来，或关闭后重开，仍保留原来的目录浏览位置。为已选中的标签提供读屏提示「再次点按，定位当前章」。
- 沿用已有定位逻辑。续段定位到所属章节，首尾章保证可见即可。目录尚未就绪时保持原位，不额外请求正文。

在[标签页](../../packages/mg_read_reader_ui/lib/src/ui/text_reader_library_sheet.dart)复用[目录定位](../../packages/mg_read_reader_ui/lib/src/ui/text_reader_library_catalog.dart)。用[目录测试](../../packages/mg_read_reader_ui/test/reader_catalog_navigation_test.dart)和[切换标签回归测试](../../packages/mg_read_reader_ui/test/reader_windows_semantics_regression_test.dart)分别验证主动定位和保留位置。

## 3. 听漏一句，留在当前页面回听 10 秒

逛书架时，长按或右键点底栏音频封面，在已有菜单里选「回听 10 秒」。单击封面仍展开播放器。

- 只在当前音轨支持回退、且已播放超过 0 秒时显示。按点选时的位置计算，30 秒退到 20 秒，5 秒退到开头，不跨章。
- 播放中继续播放，暂停时保持暂停。菜单打开期间若换章或更换播放会话，忽略旧操作。

在[底栏音频菜单](../../lib/features/media/presentation/source_audio_navigation_player.dart)调用当前播放器的回退操作。用[播放宿主测试](../../test/features/media/presentation/source_audio_playback_host_test.dart)验证时间、播放状态、当前页面和播放器实例。

## 留作备选

首批到此为止。下面两项可按实际反馈单独安排。

| 场景 | 最小改动 | 保留的行为 |
| --- | --- | --- |
| 连续整理几条[小说书签](../../packages/mg_read_reader_ui/lib/src/ui/text_reader_library_bookmarks.dart) | 删成功后只移除该行，停在相邻书签处。删空后显示已有空状态 | 删除失败保留原行，点书签正文仍跳到对应位置 |
| 只想删掉一条[搜索历史](../../lib/features/discovery/presentation/widgets/search_page_sections.dart) | 长按或右键点历史词，选择「删除这条」。其余记录顺序不变，重新打开后仍生效 | 轻点照常搜索，删除不发起搜索，保留原有清空操作 |
