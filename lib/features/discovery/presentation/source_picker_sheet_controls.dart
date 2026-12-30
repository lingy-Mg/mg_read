/// Header, secondary actions and filters for the discovery source picker.
///
/// These controls own only visual and interaction state supplied by the sheet;
/// source selection and persistence stay with the parent library.
part of 'source_picker_sheet.dart';

class _SourcePickerHeader extends StatelessWidget {
  const _SourcePickerHeader({
    required this.compact,
    required this.filters,
    required this.sourceCount,
    required this.selectedSourceLabel,
    required this.searchExpanded,
    required this.query,
    required this.searchController,
    required this.onToggleSearch,
    required this.onMenuSelected,
    required this.onQueryChanged,
    required this.onClearQuery,
    required this.onClose,
  });

  final int sourceCount;
  final bool compact;
  final _PickerKinds? filters;
  final String selectedSourceLabel;
  final bool searchExpanded;
  final String query;
  final TextEditingController searchController;
  final VoidCallback onToggleSearch;
  final ValueChanged<DiscoverySourcePickerResult> onMenuSelected;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClearQuery;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final tabs = filters;
    return Semantics(
      container: true,
      header: true,
      explicitChildNodes: true,
      label: sourceCount == 0 ? '切换数据源' : '切换数据源，当前为$selectedSourceLabel',
      child: DecoratedBox(
        key: const Key('discovery-source-picker-header'),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: tokens.divider, width: .5)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.compact, AppSpacing.compact, AppSpacing.compact, AppSpacing.unit),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 分类能与三个操作并排时，直接作为标题栏。输入框始终留在首行，键盘改变高度时保留焦点。
              final inline =
                  tabs != null &&
                  !searchExpanded &&
                  (compact || tabs.fitsWidth(context, constraints.maxWidth - 3 * AppSpacing.minimumTouchTarget));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!compact)
                    Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: AppSpacing.unit),
                        decoration: BoxDecoration(color: tokens.divider, borderRadius: AppRadii.pill),
                      ),
                    ),
                  Row(
                    key: const Key('discovery-source-picker-toolbar'),
                    children: [
                      if (searchExpanded) _searchToggle(back: true),
                      Expanded(
                        child: searchExpanded
                            ? _searchField(context)
                            : inline
                            ? tabs
                            : Padding(
                                padding: const EdgeInsets.only(left: AppSpacing.compact),
                                child: ExcludeSemantics(
                                  child: Text(
                                    '切换数据源',
                                    key: const Key('discovery-source-picker-title'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                ),
                              ),
                      ),
                      if (sourceCount > 0) ...[if (!searchExpanded) _searchToggle(back: false), _moreMenu(context)],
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
                  if (tabs != null && !inline && !compact) tabs,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _searchToggle({required bool back}) => MotionIconButtonSurface(
    child: IconButton(
      key: const Key('discovery-source-picker-search-toggle'),
      tooltip: back ? '退出搜索' : '搜索数据源',
      onPressed: onToggleSearch,
      icon: Icon(back ? Icons.arrow_back_rounded : Icons.search_rounded, size: 22),
    ),
  );

  Widget _searchField(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return MotionTextField(
      key: const Key('discovery-source-picker-search'),
      controller: searchController,
      autofocus: true,
      onChanged: onQueryChanged,
      textInputAction: TextInputAction.search,
      style: theme.textTheme.bodyLarge,
      decoration: InputDecoration(
        isDense: true,
        constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
        hintText: '搜索数据源',
        hintStyle: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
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
        fillColor: tokens.mutedSurface,
        enabledBorder: const OutlineInputBorder(borderRadius: AppRadii.control, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadii.control,
          borderSide: BorderSide(color: tokens.focusRing, width: 1.4),
        ),
      ),
    );
  }

  Widget _moreMenu(BuildContext context) => MotionPopupMenuSurface(
    child: PopupMenuButton<DiscoverySourcePickerResult>(
      key: const Key('discovery-source-picker-more'),
      tooltip: '更多数据源操作',
      position: PopupMenuPosition.under,
      offset: const Offset(0, AppSpacing.comfortable),
      popUpAnimationStyle: AppMotion.overlayStyle(context),
      icon: Icon(Icons.more_horiz_rounded, size: 22, color: AppThemeTokens.of(context).mutedText),
      onSelected: onMenuSelected,
      itemBuilder: (_) => const [
        PopupMenuItem<DiscoverySourcePickerResult>(
          key: Key('discovery-source-picker-manage'),
          value: DiscoverySourceManagementRequested(),
          child: AppMenuLabel(Icons.tune_rounded, '管理与添加数据源'),
        ),
        PopupMenuItem<DiscoverySourcePickerResult>(
          key: Key('discovery-source-picker-debug'),
          value: DiscoverySourceDebugRequested(),
          child: AppMenuLabel(Icons.monitor_heart_outlined, '检测全部数据源'),
        ),
      ],
    ),
  );
}

/// 只显示目录里存在的类型；搜索时保留各分类入口，便于切换。
class _PickerKinds extends StatelessWidget {
  const _PickerKinds({required this.kinds, required this.matches, required this.selected, required this.onChanged});

  final Set<PluginContentKind> kinds;
  final List<PluginSourceDescriptor> matches;
  final PluginContentKind? selected;
  final ValueChanged<PluginContentKind?> onChanged;

  // 每项预留两个汉字、计数与两侧内边距。更窄的横屏仍可左右滚动。
  bool fitsWidth(BuildContext context, double width) {
    final scaler = MediaQuery.textScalerOf(context);
    final digits = matches.length.toString().length;
    final itemWidth =
        2 * scaler.scale(AppTypography.itemTitle) +
        digits * scaler.scale(AppTypography.caption) * .6 +
        2 * AppSpacing.compact +
        AppSpacing.unit;
    return itemWidth * (kinds.length + 1) <= width;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    Widget tab(PluginContentKind? kind) {
      final active = selected == kind;
      final count = kind == null ? matches.length : matches.where((s) => s.contentKinds.contains(kind)).length;
      final label = kind?.label ?? '全部';
      final color = active ? tokens.accent : tokens.mutedText;
      return Semantics(
        selected: active,
        button: true,
        child: InkWell(
          key: ValueKey('source-kind-${kind?.code ?? 'all'}'),
          onTap: () => onChanged(kind),
          borderRadius: AppRadii.pill,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
            child: Center(
              child: Ink(
                decoration: BoxDecoration(color: active ? tokens.accentSoft : Colors.transparent, borderRadius: AppRadii.pill),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: color,
                        fontWeight: active ? AppTypography.heading : AppTypography.medium,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.unit),
                    Text(
                      '$count',
                      style: theme.textTheme.bodySmall?.copyWith(color: color, fontWeight: AppTypography.medium),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: MotionMaterial(
        type: MaterialType.transparency,
        child: Row(
          children: [
            tab(null),
            for (final kind in const [PluginContentKind.novel, PluginContentKind.manga, PluginContentKind.audio, PluginContentKind.video])
              if (kinds.contains(kind)) tab(kind),
          ],
        ),
      ),
    );
  }
}
