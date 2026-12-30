# mg_read_video_player 增量规则

根 `AGENTS.md` 适用。

- 仅负责视频会话、MediaKit 适配、视频画面与控制层；不得依赖小说阅读器或音频 package。
- 唯一公共入口是 `lib/mg_read_video_player.dart`，宿主不得深层导入 `lib/src/`。

仅在任务涉及下列约束时读取对应小节，不要全文加载。

- [宿主接入与资源释放](AI-topics.md#宿主接入与资源释放)
- [控件、弹层与动效](AI-topics.md#控件弹层与动效)
- [普通模式输入与手势](AI-topics.md#普通模式输入与手势)
- [分组、切集与进度](AI-topics.md#分组切集与进度)
- [会话接管与预存](AI-topics.md#会话接管与预存)
- [TV 模式、焦点与返回](AI-topics.md#tv-模式焦点与返回)
- [Android 解码与输出](AI-topics.md#android-解码与输出)

## 验证

按改动查[测试入口](AI-topics.md#验证)。
