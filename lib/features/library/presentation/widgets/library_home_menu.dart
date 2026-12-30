/// 首页书架工具面板。窄屏大字号下快捷操作改用纵排，布局选项整体换行。
/// 所有操作由顶部栏统一关闭面板后转发，选中项不重复写入布局偏好。
part of 'library_home_top_bar.dart';

class _MenuHeader extends StatelessWidget {
  const _MenuHeader({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Column(
      children: [
        if (!motionDisabled(context))
          Container(
            width: theme.bottomSheetTheme.dragHandleSize?.width,
            height: theme.bottomSheetTheme.dragHandleSize?.height,
            decoration: BoxDecoration(color: theme.bottomSheetTheme.dragHandleColor, borderRadius: AppRadii.pill),
          ),
        Row(
          children: [
            const SizedBox(width: AppSpacing.unit),
            Expanded(
              child: Semantics(header: true, child: Text('书架工具', style: theme.textTheme.titleLarge)),
            ),
            MotionIconButtonSurface(
              child: IconButton(
                tooltip: '关闭菜单',
                onPressed: onClose,
                style: IconButton.styleFrom(shape: const CircleBorder()),
                icon: DecoratedBox(
                  decoration: BoxDecoration(color: tokens.mutedSurface, shape: BoxShape.circle),
                  child: SizedBox.square(
                    dimension: AppSpacing.page,
                    child: Icon(Icons.close_rounded, color: tokens.mutedText, size: 18),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum _ShelfTool {
  importLocal('本地导入'),
  refresh('刷新书架'),
  history('阅读记录');

  const _ShelfTool(this.label);
  final String label;
}

class _ShelfShortcuts extends StatelessWidget {
  const _ShelfShortcuts({required this.actions});

  final List<(_ShelfTool, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final labelStyle = theme.textTheme.labelLarge;
    final em = MediaQuery.textScalerOf(context).scale(labelStyle?.fontSize ?? AppTypography.action);
    return LayoutBuilder(
      builder: (context, constraints) {
        final cellWidth = (constraints.maxWidth - AppSpacing.compact * (actions.length - 1)) / actions.length;
        final stacked = cellWidth < em * 4 + AppSpacing.comfortable;

        Widget shortcut(_ShelfTool tool, VoidCallback onTap) {
          final ink = switch (tool) {
            _ShelfTool.importLocal => tokens.accent,
            _ShelfTool.refresh => tokens.success,
            _ShelfTool.history => theme.colorScheme.tertiary,
          };
          final icon = _ShelfToolIcon(tool: tool, ink: ink);
          final label = Text(tool.label, style: labelStyle, semanticsLabel: tool == _ShelfTool.importLocal ? '导入本地书籍' : null);
          return Semantics(
            button: true,
            child: MotionMaterial(
              color: Color.alphaBlend(ink.withValues(alpha: theme.brightness == Brightness.dark ? 0.10 : 0.07), tokens.surface),
              borderRadius: AppRadii.card,
              child: InkWell(
                autofocus: tool == actions.first.$1,
                onTap: onTap,
                borderRadius: AppRadii.card,
                child: Padding(
                  padding: stacked ? const EdgeInsets.all(AppSpacing.compact) : const EdgeInsets.symmetric(vertical: AppSpacing.regular),
                  child: stacked
                      ? Row(
                          spacing: AppSpacing.regular,
                          children: [
                            icon,
                            Expanded(child: label),
                          ],
                        )
                      : Column(spacing: AppSpacing.compact, children: [icon, label]),
                ),
              ),
            ),
          );
        }

        return stacked
            ? Column(spacing: AppSpacing.compact, children: [for (final (tool, onTap) in actions) shortcut(tool, onTap)])
            : Row(
                spacing: AppSpacing.compact,
                children: [for (final (tool, onTap) in actions) Expanded(child: shortcut(tool, onTap))],
              );
      },
    );
  }
}

class _ShelfLayoutSelector extends StatelessWidget {
  const _ShelfLayoutSelector({required this.mode, required this.onToggle});

  final LibraryHomeLayoutMode mode;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);

    Widget option(LibraryHomeLayoutMode value, IconData icon, String label) {
      final selected = mode == value;
      final color = selected ? theme.colorScheme.onPrimary : tokens.mutedText;
      return Flexible(
        child: Semantics(
          button: true,
          selected: selected,
          inMutuallyExclusiveGroup: true,
          child: InkWell(
            onTap: selected ? null : onToggle,
            borderRadius: AppRadii.control,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.unit),
                child: Ink(
                  decoration: BoxDecoration(color: selected ? tokens.accent : Colors.transparent, borderRadius: AppRadii.discoveryTile),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacing.unit,
                    children: [
                      Icon(icon, size: 18, color: color),
                      Flexible(
                        child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: color)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.regular,
        runSpacing: AppSpacing.compact,
        children: [
          Text('书架布局', style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
          MotionMaterial(
            color: tokens.mutedSurface,
            borderRadius: AppRadii.control,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                option(LibraryHomeLayoutMode.list, Icons.view_list_rounded, '列表'),
                option(LibraryHomeLayoutMode.card, Icons.grid_view_rounded, '卡片'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuDestination extends StatelessWidget {
  const _MenuDestination({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return MotionListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit),
      minTileHeight: AppSpacing.minimumTouchTarget + AppSpacing.unit,
      horizontalTitleGap: AppSpacing.regular,
      minLeadingWidth: AppSpacing.section,
      leading: Icon(icon, size: AppSpacing.topBarActionIconSize, color: tokens.accent),
      title: Text(label, style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
      trailing: Icon(Icons.chevron_right_rounded, size: 20, color: tokens.mutedText),
      onTap: onTap,
    );
  }
}
