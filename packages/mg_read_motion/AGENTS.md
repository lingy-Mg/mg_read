# mg_read_motion 增量规则

根 `AGENTS.md` 适用。本 package 只提供共享 Flutter 动效策略和控件，不拥有设置、IO、路由或播放状态。

- 公开入口为 `lib/mg_read_motion.dart`，只消费 `MediaQuery.disableAnimations`；宿主负责合并系统与应用偏好。
- `motion_scroll.dart` 与 `motion_policy.dart` 属于同一 Dart 库。滚动和滚动条统一读取该库的动效策略。
- 无动画使用静态控件与即时终态，不能冻结整棵业务树；交互、焦点、语义和真实进度必须保留。
- 在本 package 内按行为选择回归。对话框避让和状态保持运行 `flutter test test/motion_dialog_test.dart`，
  其他控件的交互、焦点、语义及动效切换运行 `flutter test test/motion_widgets_test.dart`。
