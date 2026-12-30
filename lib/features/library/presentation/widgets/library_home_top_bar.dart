/// 首页顶部操作栏。
///
/// 职责：
/// - 展示首页主题切换与更多操作入口。
/// - 将书架工具收拢到底部菜单，关闭菜单后再转发操作。
///
/// 注意：
/// - 不读取或写入书架数据。
/// - 触控入口保持 48dp 命中区，视觉规格仍来自全局主题。
/// - 菜单遵循安全区与减少动态效果设置，短屏和大字号下允许滚动。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_page_title.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';

part 'library_home_menu.dart';
part 'library_home_menu_icons.dart';

/// 首页的顶层操作。
class LibraryHomeTopBar extends StatelessWidget {
  const LibraryHomeTopBar({
    required this.onRefresh,
    required this.onReadingHistory,
    required this.onManageSources,
    required this.onPrivacyLibrary,
    required this.layoutMode,
    required this.onLayoutModeToggle,
    this.onToggleTheme,
    this.onImportLocal,
    this.title,
    super.key,
  });

  final VoidCallback onRefresh;
  final VoidCallback? onImportLocal;
  final VoidCallback? onToggleTheme;
  final VoidCallback onReadingHistory;
  final VoidCallback onManageSources;
  final VoidCallback onPrivacyLibrary;
  final LibraryHomeLayoutMode layoutMode;
  final VoidCallback onLayoutModeToggle;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final VoidCallback? toggleTheme = onToggleTheme;
    return SizedBox(
      height: AppSpacing.minimumTouchTarget,
      child: Row(
        children: <Widget>[
          if (title case final heading?) Expanded(child: AppPageTitle(title: heading)) else const Spacer(),
          if (AppTheme.darkModeEnabled && toggleTheme != null)
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.compact),
              child: _LibraryTopBarAction(
                key: const Key('theme-mode-toggle'),
                tooltip: theme.brightness == Brightness.dark ? '切换至浅色模式' : '切换至深色模式',
                onPressed: toggleTheme,
                icon: theme.brightness == Brightness.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
          const SizedBox(width: AppSpacing.compact),
          _LibraryTopBarAction(
            key: const Key('library-top-overflow-trigger'),
            tooltip: '更多操作',
            onPressed: () => _showMoreMenu(context),
            icon: Icons.more_vert_rounded,
          ),
        ],
      ),
    );
  }

  Future<void> _showMoreMenu(BuildContext context) async {
    final mode = TvModeScope.maybeOf(context);
    final selected = await showModalBottomSheet<VoidCallback>(
      enableDrag: !motionDisabled(context),
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      sheetAnimationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(context, (sheetContext) => _buildMenu(sheetContext, mode)),
    );
    if (context.mounted) selected?.call();
  }

  Widget _buildMenu(BuildContext context, TvModeScope? mode) {
    void select([VoidCallback? action]) {
      // 关闭动画期间不再处理点击，避免连续点击弹出下一层路由。
      if (ModalRoute.isCurrentOf(context) == true) Navigator.pop<VoidCallback>(context, action);
    }

    final tools = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShelfShortcuts(
          actions: [
            if (onImportLocal case final importLocal?) (_ShelfTool.importLocal, () => select(importLocal)),
            (_ShelfTool.refresh, () => select(onRefresh)),
            (_ShelfTool.history, () => select(onReadingHistory)),
          ],
        ),
        const SizedBox(height: AppSpacing.comfortable),
        _ShelfLayoutSelector(mode: layoutMode, onToggle: () => select(onLayoutModeToggle)),
        const Divider(height: AppSpacing.comfortable, indent: AppSpacing.unit, endIndent: AppSpacing.unit),
        _MenuDestination(label: '管理数据源', icon: Icons.dns_outlined, onTap: () => select(onManageSources)),
        _MenuDestination(label: '隐私书架', icon: Icons.lock_outline_rounded, onTap: () => select(onPrivacyLibrary)),
        if (mode != null) _MenuDestination(label: '切换到 TV 模式', icon: Icons.tv_rounded, onTap: () => select(() => mode.onChanged(true))),
      ],
    );
    return SafeArea(
      key: const Key('library-top-overflow-menu'),
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.comfortable, AppSpacing.regular, AppSpacing.comfortable, AppSpacing.compact),
            child: _MenuHeader(onClose: select),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(AppSpacing.comfortable, 0, AppSpacing.comfortable, AppSpacing.comfortable),
              child: tools,
            ),
          ),
        ],
      ),
    );
  }
}

class _LibraryTopBarAction extends StatelessWidget {
  const _LibraryTopBarAction({required this.tooltip, required this.onPressed, required this.icon, super.key});

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      button: true,
      label: tooltip,
      onTap: onPressed,
      child: MotionTooltip(
        message: tooltip,
        child: MotionMaterial(
          color: Colors.transparent,
          child: InkResponse(
            onTap: onPressed,
            excludeFromSemantics: true,
            radius: AppSpacing.minimumTouchTarget / 2,
            child: SizedBox(
              width: AppSpacing.minimumTouchTarget,
              height: AppSpacing.minimumTouchTarget,
              child: Center(
                child: Icon(icon, size: AppSpacing.topBarActionIconSize, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
