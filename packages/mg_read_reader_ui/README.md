# novel_reader_ui

MgRead 独立维护的小说与漫画阅读器 package。它提供阅读会话、文本/漫画语义位置、工具栏、设置和宿主回调，
内容获取、持久化、路由、下载与账号能力由宿主负责。

## 接入

```dart
import 'package:novel_reader_ui/novel_reader_ui.dart';
```

只使用 [`lib/novel_reader_ui.dart`](lib/novel_reader_ui.dart) 导出的公开类型，不导入 `lib/src/`。完整运行示例见
[`example/`](example/)，版本兼容变化见 [CHANGELOG](CHANGELOG.md)。

## 支持边界

- 文本与漫画阅读相互独立，但共享宿主提供的生命周期与能力注册方式。
- 文本位置使用章节、段落和字符偏移；漫画位置使用章节、图片和图片内比例。
- package 不发业务网络请求，不打开宿主数据库，也不拥有书架、下载、账号、支付或 DRM。
- 当前首要平台是 Android，Windows 为第二平台；其他平台能力以公开类型和实际测试为准。

开发和 AI 规则只在 [AGENTS.md](AGENTS.md) 维护。

## EPUB 接入范围

EPUB 由宿主解析并区分正文类型：纯文字复用 `TextReaderView` 与文本数据、状态契约；纯图片复用
`ComicReaderView` 与漫画数据、状态契约。工具栏、目录、阅读设置、进度和书签均使用已有实现，
不提供独立 EPUB 阅读 UI。独立封面属于元数据，不计入正文混排。

图文混排 EPUB 暂不支持。宿主必须明确拒绝此类导入，不能静默去图或去文字后降级。package 不解析 ZIP、
访问宿主路径或执行书籍脚本；图片仍由漫画数据源按稳定图片 ID 按需提供。

图片 ID 跨会话稳定的源可通过 `ComicReaderPreciseProgressDataSource` 声明精确进度能力，保存和恢复图片 ID 与图片内比例。
阅读器在图片逐张加载时校正位置。未声明该能力的源保存章首进度。

宿主可实现 `ComicReaderImageReloadDataSource`，让长按图片的「重新加载」和失败单图的重试重新获取字节。
实现 `ComicReaderChapterReloadDataSource` 后，阅读器的「更多」会提供当前章节重载。宿主刷新清单并清掉该章图片缓存，
阅读器从当前位置开始继续下载本章全部图片。每次进入阅读器都新建状态 Store 的宿主可通过
`ComicReaderProgressQueueProvider` 共享同一库的进度写入队列。
