/// TV 数据源视图：固定工具栏、独立滚动分类与列表、单一任务进度。窄窗分类横向排在列表上方。
/// 业务状态和 IO 由管理页持有；搜索弹窗持有临时输入，确认后才应用查询。
/// 空库隐藏筛选；短屏保留可滚动内容，不把导入日志展开成焦点障碍。
part of 'plugin_runtime_status_page.dart';

class _TvDataSourceContent extends StatelessWidget {
  const _TvDataSourceContent({
    required this.sources,
    required this.visibleCount,
    required this.sourceBuilder,
    required this.sourceIndex,
    required this.listScroll,
    required this.filter,
    required this.onFilter,
    required this.statusFilter,
    required this.onStatusFilter,
    required this.query,
    required this.onQuery,
    required this.onReset,
    required this.addFocus,
    required this.categoryFocus,
    required this.categoryScroll,
    required this.onAdd,
    required this.progress,
    required this.onRetry,
  });

  final List<DataSourceManagementRowData> sources;
  final int visibleCount;
  final IndexedWidgetBuilder sourceBuilder;
  final ChildIndexGetter sourceIndex;
  final ScrollController listScroll;
  final _DataSourceFilter filter;
  final ValueChanged<_DataSourceFilter> onFilter;
  final _DataSourceStatusFilter statusFilter;
  final ValueChanged<_DataSourceStatusFilter> onStatusFilter;
  final String query;
  final ValueChanged<String> onQuery;
  final VoidCallback onReset;
  final FocusNode addFocus;
  final FocusNode categoryFocus;
  final ScrollController categoryScroll;
  final VoidCallback? onAdd;
  final Widget? progress;
  final VoidCallback? onRetry;

  Future<void> _search(BuildContext context) async {
    final value = await showSourceManagementDialog<String>(
      context: context,
      builder: (_) => _TvSourceSearchDialog(query: query),
    );
    if (context.mounted && value != null) onQuery(value);
  }

  @override
  Widget build(BuildContext context) =>
      TvSearchShortcuts(onSearch: sources.isEmpty ? null : () => _search(context), child: _content(context));

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final busy = onAdd == null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final showHint = constraints.maxHeight >= 360;
        final narrow = constraints.maxWidth < 520;
        final railWidth = constraints.maxWidth <= 1200
            ? (constraints.maxWidth * .23).clamp(156.0, 224.0)
            : (constraints.maxWidth * .18).clamp(224.0, 320.0);
        return Padding(
          key: const Key('data-source-management-content'),
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      sources.isEmpty ? '我的数据源' : '${sources.length} 个数据源 · ${sources.where((source) => source.enabled).length} 个已启用',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (sources.isNotEmpty) ...[
                    TvFocusable(
                      key: const Key('tv-data-source-search'),
                      label: query.isEmpty ? '搜索数据源' : '修改搜索：$query',
                      selected: query.isNotEmpty,
                      onPressed: () => _search(context),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.search_rounded),
                          if (constraints.maxWidth >= 750) ...[const SizedBox(width: 8), const Text('搜索')],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  TvFocusable(
                    key: const Key('data-source-add'),
                    label: narrow ? '添加数据源' : null,
                    focusNode: addFocus,
                    autofocus: sources.isEmpty,
                    onPressed: onAdd,
                    backgroundColor: onAdd == null ? tokens.surface : tokens.accentSoft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, color: onAdd == null ? tokens.mutedText : null),
                        if (!narrow) ...[
                          const SizedBox(width: 8),
                          Text('添加数据源', style: theme.textTheme.titleMedium?.copyWith(color: onAdd == null ? tokens.mutedText : null)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (progress != null) ...[
                Container(
                  key: const Key('tv-data-source-progress'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: tokens.featureSurface, borderRadius: AppRadii.detailControl),
                  child: progress,
                ),
                const SizedBox(height: 12),
              ],
              if (!busy && onRetry != null) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: TvFocusable(onPressed: onRetry, child: const Text('列表刷新失败 · 重试')),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: sources.isEmpty
                    ? _TvSourceEmpty(busy: busy)
                    : Flex(
                        direction: narrow ? Axis.vertical : Axis.horizontal,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: narrow ? null : railWidth,
                            child: _categories(horizontal: narrow),
                          ),
                          const SizedBox(width: 20, height: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: Text(
                                    '${filter.label} · ${statusFilter.label} · $visibleCount 个${query.isEmpty ? '' : ' · “$query”'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
                                  ),
                                ),
                                Expanded(
                                  child: visibleCount == 0 ? _TvSourceEmpty(onReset: onReset) : LayoutBuilder(builder: _sources),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
              if (showHint) ...[
                const SizedBox(height: 12),
                Text(
                  busy
                      ? '正在处理，请稍候'
                      : sources.isEmpty
                      ? '可从在线仓库安装，或导入本地安装包'
                      : '确认键查看详情   ·   菜单键打开源操作',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _sources(BuildContext context, BoxConstraints bounds) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final titleSize = scaler.scale(text.titleLarge?.fontSize ?? AppTypography.sectionTitle);
    final columns = (bounds.maxWidth / (24 * titleSize)).floor().clamp(1, 3);
    // A single grid keeps the same focused source mounted across column changes.
    // The one-column row fits a 48dp icon or two lines with a 6dp gap, plus both paddings.
    final titleHeight = titleSize * (text.titleLarge?.height ?? 1.25);
    final statusHeight = scaler.scale(text.bodyMedium?.fontSize ?? AppTypography.secondary) * (text.bodyMedium?.height ?? 1.45);
    final rowHeight = columns == 1
        ? (titleHeight.ceilToDouble() + statusHeight.ceilToDouble() + 6).clamp(48.0, double.infinity) + 2 * (12 + 4)
        : (titleHeight + statusHeight + 48).clamp(96.0, double.infinity);
    return GridView.builder(
      controller: listScroll,
      padding: const EdgeInsets.all(4),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: AppSpacing.regular,
        mainAxisExtent: rowHeight,
      ),
      itemCount: visibleCount,
      itemBuilder: sourceBuilder,
      findChildIndexCallback: sourceIndex,
    );
  }

  Widget _categories({required bool horizontal}) {
    final axis = horizontal ? Axis.horizontal : Axis.vertical;
    final gap = horizontal ? const EdgeInsets.only(right: 8) : const EdgeInsets.only(bottom: 8);
    const categories = [
      (_DataSourceFilter.all, Icons.apps_rounded),
      (_DataSourceFilter.video, Icons.movie_outlined),
      (_DataSourceFilter.audio, Icons.headphones_rounded),
      (_DataSourceFilter.novel, Icons.menu_book_rounded),
      (_DataSourceFilter.manga, Icons.auto_stories_outlined),
    ];
    return SingleChildScrollView(
      key: const Key('data-source-filters'),
      controller: categoryScroll,
      scrollDirection: axis,
      padding: const EdgeInsets.all(4),
      child: Flex(
        direction: axis,
        crossAxisAlignment: horizontal ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
        children: [
          for (final (value, icon) in categories)
            Padding(
              padding: gap,
              child: TvFocusable(
                key: Key('data-source-filter-${value.name}'),
                focusNode: value == _DataSourceFilter.all ? categoryFocus : null,
                selected: filter == value,
                onPressed: () => onFilter(value),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 24),
                    const SizedBox(width: 10),
                    Flexible(flex: horizontal ? 0 : 1, child: Text(value.label, maxLines: 1)),
                  ],
                ),
              ),
            ),
          if (horizontal) const SizedBox(height: 32, child: VerticalDivider()) else const Divider(),
          for (final value in _DataSourceStatusFilter.values)
            Padding(
              padding: gap,
              child: TvFocusable(
                key: Key('data-source-status-${value.name}'),
                selected: value == statusFilter,
                onPressed: () => onStatusFilter(value),
                child: Text('${value.label} ${sources.where(value.matches).length}'),
              ),
            ),
        ],
      ),
    );
  }
}

class _TvSourceEmpty extends StatelessWidget {
  const _TvSourceEmpty({this.busy = false, this.onReset});
  final bool busy;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 220;
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!compact) ...[
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(color: tokens.featureSurface, shape: BoxShape.circle),
                    child: Icon(
                      onReset == null ? Icons.video_library_outlined : Icons.search_off_rounded,
                      size: 56,
                      color: tokens.dataSourceAccent,
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
                Text(
                  onReset != null
                      ? '没有匹配的数据源'
                      : busy
                      ? '安装完成后，即可开始浏览'
                      : '还没有数据源',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                if (onReset != null) ...[
                  const SizedBox(height: 16),
                  TvFocusable(key: const Key('tv-source-reset'), onPressed: onReset, child: const Text('清除筛选')),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TvSourceSearchDialog extends StatefulWidget {
  const _TvSourceSearchDialog({required this.query});
  final String query;
  @override
  State<_TvSourceSearchDialog> createState() => _TvSourceSearchDialogState();
}

class _TvSourceSearchDialogState extends State<_TvSourceSearchDialog> {
  late final _controller = TextEditingController(text: widget.query);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _apply() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) => SourceManagementDialog(
    title: const Text('搜索数据源'),
    content: SizedBox(
      width: 480,
      child: TvTextInputNavigation(
        child: MotionTextField(
          key: const Key('data-source-search'),
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _apply(),
          decoration: const InputDecoration(hintText: '搜名称、标识或网址', prefixIcon: Icon(Icons.search_rounded)),
        ),
      ),
    ),
    actions: [
      TvFocusable(key: const Key('tv-source-search-cancel'), onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
      TvFocusable(key: const Key('tv-source-search-clear'), onPressed: () => Navigator.of(context).pop(''), child: const Text('清除')),
      TvFocusable(key: const Key('tv-source-search-apply'), onPressed: _apply, child: const Text('搜索')),
    ],
  );
}
