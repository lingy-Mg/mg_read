/// 顶层路由只把当前来源的可见项交给底栏。路由和用户授权由上层处理。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';

@immutable
class AppNavigationExtra {
  const AppNavigationExtra({
    required this.id,
    required this.label,
    required this.icon,
    required this.before,
    required this.selected,
    required this.onTap,
  });
  final String id;
  final String label;
  final IconData icon;
  final AppNavigationDestination before;
  final bool selected;
  final VoidCallback onTap;
}

class AppNavigationExtras extends InheritedWidget {
  const AppNavigationExtras({required this.items, required super.child, super.key});
  final List<AppNavigationExtra> items;
  static List<AppNavigationExtra> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppNavigationExtras>()?.items ?? const [];
  @override
  bool updateShouldNotify(AppNavigationExtras oldWidget) => items != oldWidget.items;
}
