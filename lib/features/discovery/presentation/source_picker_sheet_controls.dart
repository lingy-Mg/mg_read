/// Header and persistent actions for the discovery source picker.
///
/// These controls own only visual and interaction state supplied by the sheet;
/// source selection and persistence stay with the parent library.
part of 'source_picker_sheet.dart';

class _SourcePickerHeader extends StatelessWidget {
  const _SourcePickerHeader({
    required this.searchOnly,
    required this.sourceCount,
    required this.selectedSourceLabel,
    required this.searchExpanded,
    required this.query,
    required this.searchController,
    required this.onToggleSearch,
    required this.onDebug,
    required this.onQueryChanged,
    required this.onClearQuery,
    required this.onClose,
  });

  final int sourceCount;
  final bool searchOnly;
  final String selectedSourceLabel;
  final bool searchExpanded;
  final String query;
  final TextEditingController searchController;
  final VoidCallback onToggleSearch;
  final VoidCallback? onDebug;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClearQuery;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final controlSurface = isDark
        ? Color.alphaBlend(Colors.white.withValues(alpha: 0.025), tokens.mutedSurface)
        : tokens.mutedSurface.withValues(alpha: 0.78);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isDark ? tokens.surface : theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: tokens.divider, width: .5)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 4),
        child: Column(
          children: <Widget>[
            if (!searchOnly) ...[
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: tokens.divider, borderRadius: AppRadii.pill),
              ),
              const SizedBox(height: 3),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '选择数据源',
                          key: const Key('discovery-source-picker-title'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$sourceCount 个数据源 · 当前：$selectedSourceLabel',
                          key: const Key('discovery-source-picker-summary'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                        ),
                      ],
                    ),
                  ),
                  MotionIconButtonSurface(
                    child: IconButton(
                      key: const Key('discovery-source-picker-debug'),
                      tooltip: '检测全部数据源',
                      onPressed: onDebug,
                      icon: const Icon(Icons.monitor_heart_outlined, size: 22),
                    ),
                  ),
                  MotionIconButtonSurface(
                    child: IconButton(
                      key: const Key('discovery-source-picker-search-toggle'),
                      tooltip: searchExpanded ? '收起搜索' : '搜索数据源',
                      onPressed: onToggleSearch,
                      icon: Icon(searchExpanded ? Icons.search_off_rounded : Icons.search_rounded, size: 22),
                    ),
                  ),
                  MotionIconButtonSurface(
                    child: IconButton(
                      key: const Key('discovery-source-picker-close'),
                      tooltip: '关闭',
                      onPressed: onClose,
                      icon: CircleAvatar(
                        radius: 16,
                        backgroundColor: tokens.mutedSurface,
                        foregroundColor: theme.colorScheme.onSurface,
                        child: const Icon(Icons.close_rounded, size: 19),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (searchExpanded) ...<Widget>[
              if (!searchOnly) const SizedBox(height: 4),
              SizedBox(
                key: const Key('discovery-source-picker-search-box'),
                height: 46,
                child: TvTextInputNavigation(
                  child: MotionTextField(
                    key: const Key('discovery-source-picker-search'),
                    controller: searchController,
                    onChanged: onQueryChanged,
                    textInputAction: TextInputAction.search,
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
                      hintText: '搜索数据源名称或功能',
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
                      prefixIcon: Icon(Icons.search_rounded, color: tokens.mutedText, size: 20),
                      prefixIconConstraints: const BoxConstraints(minWidth: 44),
                      suffixIcon: query.isEmpty
                          ? null
                          : MotionIconButtonSurface(
                              child: IconButton(
                                key: const Key('discovery-source-picker-search-clear'),
                                tooltip: '清除搜索',
                                onPressed: onClearQuery,
                                icon: Icon(Icons.cancel_rounded, size: 18, color: tokens.mutedText),
                              ),
                            ),
                      filled: true,
                      fillColor: controlSurface,
                      border: OutlineInputBorder(
                        borderRadius: AppRadii.control,
                        borderSide: BorderSide(color: tokens.divider),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: AppRadii.control,
                        borderSide: BorderSide(color: tokens.divider),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: AppRadii.control,
                        borderSide: BorderSide(color: tokens.focusRing, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 只显示目录里存在的类型；搜索时保留各分类入口，便于切换。
class _PickerKinds extends StatelessWidget {
  const _PickerKinds({required this.kinds, required this.matches, required this.selected, required this.onChanged});

  final Set<PluginContentKind> kinds;
  final List<PluginSourceDescriptor> matches;
  final PluginContentKind? selected;
  final ValueChanged<PluginContentKind?> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    Widget tab(PluginContentKind? kind) {
      final active = selected == kind;
      final count = kind == null ? matches.length : matches.where((s) => s.contentKinds.contains(kind)).length;
      final color = active ? tokens.accent : tokens.mutedText;
      return Semantics(
        selected: active,
        button: true,
        child: InkWell(
          key: ValueKey('source-kind-${kind?.code ?? 'all'}'),
          onTap: () => onChanged(kind),
          child: Container(
            constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(width: 2, color: active ? color : Colors.transparent)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  kind?.label ?? '全部',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: color,
                    fontWeight: active ? AppTypography.medium : AppTypography.regular,
                  ),
                ),
                const SizedBox(width: 4),
                Text('$count', style: theme.textTheme.bodySmall?.copyWith(color: color)),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          tab(null),
          for (final kind in const [PluginContentKind.novel, PluginContentKind.manga, PluginContentKind.audio, PluginContentKind.video])
            if (kinds.contains(kind)) tab(kind),
        ],
      ),
    );
  }
}

class _SourcePickerFooter extends StatelessWidget {
  const _SourcePickerFooter({required this.onManagePressed, required this.onAddPressed});

  final VoidCallback onManagePressed;
  final VoidCallback onAddPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(top: BorderSide(color: tokens.divider)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(AppSpacing.comfortable, AppSpacing.compact, AppSpacing.comfortable, AppSpacing.compact),
        child: Row(
          children: <Widget>[
            Expanded(
              child: SizedBox(
                height: AppSpacing.minimumTouchTarget,
                child: OutlinedButton.icon(
                  key: const Key('discovery-source-picker-manage'),
                  onPressed: onManagePressed,
                  icon: const Icon(Icons.tune_rounded, size: 19),
                  label: const Text('管理数据源'),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: tokens.divider),
                    shape: const RoundedRectangleBorder(borderRadius: AppRadii.control),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.compact),
            Expanded(
              child: SizedBox(
                height: AppSpacing.minimumTouchTarget,
                child: FilledButton.icon(
                  key: const Key('discovery-source-picker-add'),
                  onPressed: onAddPressed,
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text('添加数据源'),
                  style: FilledButton.styleFrom(shape: const RoundedRectangleBorder(borderRadius: AppRadii.control)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
