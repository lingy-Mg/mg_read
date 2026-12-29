/// TV 页面只为自己提供的搜索和刷新动作绑定快捷键。按住按键不重复开页或发送请求。
/// 绑定随当前路由的焦点生效，输入框中的普通字符仍由编辑器处理。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../tv_mode_scope.dart';

class TvSearchShortcuts extends StatelessWidget {
  const TvSearchShortcuts({required this.child, this.onSearch, this.onRefresh, super.key});

  final Widget child;
  final VoidCallback? onSearch;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    if (!TvModeScope.isEnabled(context)) return child;
    final active = ModalRoute.isCurrentOf(context) != false;
    return CallbackShortcuts(
      bindings: {
        if (active && onSearch != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyF, control: true, includeRepeats: false): onSearch!,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true, includeRepeats: false): onSearch!,
          const SingleActivator(LogicalKeyboardKey.find, includeRepeats: false): onSearch!,
          const SingleActivator(LogicalKeyboardKey.browserSearch, includeRepeats: false): onSearch!,
        },
        if (active && onRefresh != null) ...{
          const SingleActivator(LogicalKeyboardKey.f5, includeRepeats: false): onRefresh!,
          const SingleActivator(LogicalKeyboardKey.keyR, control: true, includeRepeats: false): onRefresh!,
          const SingleActivator(LogicalKeyboardKey.keyR, meta: true, includeRepeats: false): onRefresh!,
          const SingleActivator(LogicalKeyboardKey.browserRefresh, includeRepeats: false): onRefresh!,
        },
      },
      child: child,
    );
  }
}
