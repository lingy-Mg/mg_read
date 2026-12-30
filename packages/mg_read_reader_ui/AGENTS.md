# novel_reader_ui 增量规则

根 `AGENTS.md` 适用。

- 唯一公共入口是 `package:novel_reader_ui/novel_reader_ui.dart`；未导出的 `lib/src/` 符号均为私有。

仅在任务涉及下列约束时读取对应小节，不要全文加载。

- [宿主接入、入架与 EPUB](AI-topics.md#宿主接入入架与-epub)
- [界面、动效与 TV 输入](AI-topics.md#界面动效与-tv-输入)
- [正文排版与段评](AI-topics.md#正文排版与段评)
- [语义位置与进度](AI-topics.md#语义位置与进度)
- [小说预加载与导航](AI-topics.md#小说预加载与导航)
- [漫画预加载与解码预算](AI-topics.md#漫画预加载与解码预算)
- [漫画导航与宽度](AI-topics.md#漫画导航与宽度)
- [漫画重试与重载](AI-topics.md#漫画重试与重载)

处理字体或素材时另读 `THIRD_PARTY_NOTICES.md`。不得为背景扫描整个 `lib/src/` 或全部测试。

## 验证

按改动查[直接测试和验证范围](AI-topics.md#验证)。
