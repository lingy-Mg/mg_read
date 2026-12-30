# mg_read_audio_player 增量规则

根 `AGENTS.md` 始终适用。本 package 独立维护音频播放，不导入小说阅读器或视频播放器。

- 公共入口只从 `lib/mg_read_audio_player.dart` 导出不可变 `Audio*` 模型、宿主契约、控制器和
  `AudioPlayerView`；`lib/src/` 其余实现保持私有。

仅在任务涉及下列约束时读取对应小节，不要全文加载。

- [宿主接入与后台会话](AI-topics.md#宿主接入与后台会话)
- [进度保存与续播](AI-topics.md#进度保存与续播)
- [资源加载与章末切换](AI-topics.md#资源加载与章末切换)
- [播放界面与动效](AI-topics.md#播放界面与动效)

## 验证

测试时按[引擎、进度、续播或界面](AI-topics.md#验证)选直接用例。
