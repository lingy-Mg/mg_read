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
    final tabs = searchExpanded ? null : filters;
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
              final inline = tabs != null && (compact || tabs.fitsWidth(context, constraints.maxWidth - 3 * AppSpacing.minimumTouchTarget));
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
                      if (sourceCount > 0) ...[_searchToggle(), _moreMenu(context)],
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

  Widget _searchToggle() {
    const key = Key('discovery-source-picker-search-toggle');
    if (searchExpanded) {
      return Tooltip(
        message: '退出搜索',
        child: TextButton(
          key: key,
          onPressed: onToggleSearch,
          style: TextButton.styleFrom(
            minimumSize: const Size.square(AppSpacing.minimumTouchTarget),
            padding: const EdgeInsets.symmetric(horizontal: 5),
          ),
          child: const Text('取消'),
        ),
      );
    }
    return MotionIconButtonSurface(
      child: IconButton(key: key, tooltip: '搜索数据源', onPressed: onToggleSearch, icon: const Icon(Icons.search_rounded, size: 22)),
    );
  }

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
        hintText: '搜索全部数据源',
        prefixIcon: Icon(Icons.search_rounded, size: 19, color: tokens.mutedText),
        prefixIconConstraints: const BoxConstraints(minWidth: 34),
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

/// 只展示目录中可用的类型，搜索时让出整行左侧空间。
class _PickerKinds extends StatelessWidget {
  const _PickerKinds({
    required this.kinds,
    required this.matches,
    required this.selected,
    required this.hasFavorites,
    required this.favoritesOnly,
    required this.onFavorites,
    required this.onChanged,
  });

  final Set<PluginContentKind> kinds;
  final List<PluginSourceDescriptor> matches;
  final PluginContentKind? selected;
  final bool hasFavorites;
  final bool favoritesOnly;
  final VoidCallback onFavorites;
  final ValueChanged<PluginContentKind?> onChanged;

  static const _compactPadding = 6.0;
  static const _compactGap = 2.0;

  // 常规字号宁可左右滑动分类，也不让标题重复占一行。放大字体时预留第二行。
  bool fitsWidth(BuildContext context, double width) =>
      MediaQuery.textScalerOf(context).scale(AppTypography.body) <= AppTypography.itemTitle ||
      _requiredWidth(context, compact: hasFavorites) <= width;

  double _requiredWidth(BuildContext context, {required bool compact}) {
    final scaler = MediaQuery.textScalerOf(context);
    final label = 2 * scaler.scale(compact ? AppTypography.body : AppTypography.itemTitle);
    final count = matches.length.toString().length * scaler.scale(AppTypography.caption) * .6;
    final plain = (label + 2 * AppSpacing.compact).clamp(AppSpacing.minimumTouchTarget, double.infinity).toDouble();
    final counted = label + count + (compact ? 2 * _compactPadding + _compactGap : 2 * AppSpacing.compact + AppSpacing.unit);
    final categories = kinds.length > 1 ? kinds.length : 0;
    return counted + categories * (compact ? plain : counted) + (hasFavorites ? plain : 0);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = _requiredWidth(context, compact: false) > constraints.maxWidth;
      final overflow = _requiredWidth(context, compact: compact) > constraints.maxWidth;
      final strip = _buildTabs(context, compact: compact, overflow: overflow);
      if (!overflow) return strip;
      // 淡出边缘作为横向滑动提示，为最后一项留出完整的显示区域。
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) =>
            const LinearGradient(colors: [Colors.white, Colors.white, Colors.transparent], stops: [0, .87, 1]).createShader(rect),
        child: strip,
      );
    },
  );

  Widget _buildTabs(BuildContext context, {required bool compact, required bool overflow}) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    Widget tab(PluginContentKind? kind, {bool favorites = false}) {
      final active = favorites ? favoritesOnly : !favoritesOnly && selected == kind;
      final showCount = !favorites && (!compact || kind == null);
      final count = kind == null ? matches.length : matches.where((s) => s.contentKinds.contains(kind)).length;
      final label = favorites ? '常用' : kind?.label ?? '全部';
      final color = active ? tokens.accent : tokens.mutedText;
      return Builder(
        builder: (tabContext) => Semantics(
          selected: active,
          button: true,
          child: InkWell(
            key: ValueKey('source-kind-${favorites ? 'favorites' : kind?.code ?? 'all'}'),
            onTap: () {
              unawaited(Scrollable.ensureVisible(tabContext, alignment: .5));
              favorites ? onFavorites() : onChanged(kind);
            },
            borderRadius: AppRadii.pill,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: AppSpacing.minimumTouchTarget, minHeight: AppSpacing.minimumTouchTarget),
              child: Center(
                child: Ink(
                  decoration: BoxDecoration(color: active ? tokens.accentSoft : Colors.transparent, borderRadius: AppRadii.pill),
                  padding: EdgeInsets.symmetric(horizontal: compact && showCount ? _compactPadding : AppSpacing.compact, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        semanticsLabel: kind != null && !showCount ? '$label，$count 个数据源' : null,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: compact ? AppTypography.body : AppTypography.itemTitle,
                          color: color,
                          fontWeight: active ? AppTypography.heading : AppTypography.medium,
                        ),
                      ),
                      if (showCount) ...[
                        SizedBox(width: compact ? _compactGap : AppSpacing.unit),
                        Text(
                          '$count',
                          style: theme.textTheme.bodySmall?.copyWith(color: color, fontWeight: AppTypography.medium),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      key: const PageStorageKey('source-picker-kind-strip'),
      padding: EdgeInsets.only(right: overflow ? 32 : 0),
      scrollDirection: Axis.horizontal,
      child: MotionMaterial(
        type: MaterialType.transparency,
        child: Row(
          children: [
            tab(null),
            if (hasFavorites) tab(null, favorites: true),
            if (kinds.length > 1)
              for (final kind in const [PluginContentKind.novel, PluginContentKind.manga, PluginContentKind.audio, PluginContentKind.video])
                if (kinds.contains(kind)) tab(kind),
          ],
        ),
      ),
    );
  }
}
