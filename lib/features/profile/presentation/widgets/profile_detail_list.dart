/// 设置使用数量有限的固定条目。TV 一次挂载全部焦点目标，避免短屏和大字号下
/// 第一个操作在 ListView 缓存范围外，导致方向键无法进入。长许可列表仍独立懒加载。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

class ProfileDetailList extends StatelessWidget {
  const ProfileDetailList({
    required this.padding,
    required this.children,
    this.keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.manual,
    this.document = false,
    super.key,
  });

  final EdgeInsetsGeometry padding;
  final List<Widget> children;
  final ScrollViewKeyboardDismissBehavior keyboardDismissBehavior;
  final bool document;

  @override
  Widget build(BuildContext context) {
    if (!TvModeScope.isEnabled(context)) {
      return ListView(padding: padding, keyboardDismissBehavior: keyboardDismissBehavior, children: children);
    }
    final column = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    return SingleChildScrollView(
      keyboardDismissBehavior: keyboardDismissBehavior,
      padding: padding,
      child: document ? _DocumentBody(child: column) : column,
    );
  }
}

/// 静态正文没有可遍历的操作。方向键按视口阅读，回到开头后再向上可返回标题栏。
class _DocumentBody extends StatelessWidget {
  const _DocumentBody({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final position = Scrollable.of(context).position;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        // A mouse selection can focus the read-only license text inside this document.
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final step = position.viewportDimension * .75;
        final next = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.pageDown => position.pixels + step,
          LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.pageUp => position.pixels - step,
          LogicalKeyboardKey.home => position.minScrollExtent,
          LogicalKeyboardKey.end => position.maxScrollExtent,
          _ => null,
        }?.clamp(position.minScrollExtent, position.maxScrollExtent);
        if (next == null || (next == position.pixels && event.logicalKey == LogicalKeyboardKey.arrowUp)) return KeyEventResult.ignored;
        final duration = AppMotion.effectiveDuration(context, AppMotion.contentChange);
        if (duration == Duration.zero) {
          position.jumpTo(next);
        } else {
          position.animateTo(next, duration: duration, curve: AppMotion.standardCurve);
        }
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}
