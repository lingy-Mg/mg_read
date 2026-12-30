/// 数据源管理页持有搜索、筛选和列表位置；Runtime 持有目录与写入状态。
part of 'plugin_runtime_status_page.dart';

class _DataSourceContent extends ConsumerStatefulWidget {
  const _DataSourceContent({
    required this.sources,
    required this.onSourcePressed,
    required this.onOpenSourceUrl,
    this.onDiscoverSource,
    this.onSearchSource,
    this.onRetry,
  });

  final List<DataSourceManagementRowData> sources;
  final ValueChanged<String> onSourcePressed;
  final ValueChanged<DataSourceManagementRowData> onOpenSourceUrl;
  final ValueChanged<String>? onDiscoverSource;
  final ValueChanged<String>? onSearchSource;
  final VoidCallback? onRetry;

  @override
  ConsumerState<_DataSourceContent> createState() => _DataSourceContentState();
}

class _DataSourceContentState extends ConsumerState<_DataSourceContent> {
  final _searchController = TextEditingController();
  final _addFocus = FocusNode(debugLabel: 'Add data source');
  final _tvCategoryFocus = FocusNode(debugLabel: 'All data sources');
  final _tvCategoryScroll = ScrollController();
  final _tvListScroll = ScrollController();
  bool _tvEntryFocused = false;
  _DataSourceFilters _filters = const _DataSourceFilters();
  String _query = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tvEntryFocused || !TvModeScope.isEnabled(context)) return;
    _tvEntryFocused = true;
    _focusTvEntry();
  }

  void _focusTvEntry() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      if (_tvCategoryScroll.hasClients) _tvCategoryScroll.jumpTo(0);
      requestTvFocus(widget.sources.isEmpty ? _addFocus : _tvCategoryFocus);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _addFocus.dispose();
    _tvCategoryFocus.dispose();
    _tvCategoryScroll.dispose();
    _tvListScroll.dispose();
    super.dispose();
  }

  void _showMessage(String message, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showMotionSnackBar(context, SnackBar(content: Text(message), action: action));
  }

  Future<void> _setSourceEnabled(DataSourceManagementRowData source, bool enabled, {bool offerUndo = true}) async {
    if (ref.read(pluginRuntimeSourceManagementBusyProvider) || source.isDevelopment) return;
    final isTv = TvModeScope.isEnabled(context);
    try {
      await ref.read(pluginRuntimeSourceActionProvider.notifier).setEnabled(pluginId: source.id, enabled: enabled);
      if (!mounted) return;
      final current = ref.read(pluginRuntimeConnectionProvider).asData?.value;
      final updated = current == null
          ? null
          : pluginManagementSourcesFromConnection(current).where((item) => item.id == source.id).firstOrNull;
      if (isTv && updated != null && !_filters.status.matches(updated)) _focusTvEntry();
      _showMessage(
        '已${enabled ? '启用' : '停用'}“${source.name}”。',
        action: offerUndo && !isTv
            ? SnackBarAction(
                label: '撤销',
                onPressed: () {
                  if (!mounted) return;
                  final latest = ref
                      .read(pluginRuntimeConnectionProvider)
                      .asData
                      ?.value
                      .plugins
                      .where((item) => item.id == source.id)
                      .firstOrNull;
                  if (latest?.enabled != enabled || ref.read(pluginRuntimeSourceManagementBusyProvider)) {
                    _showMessage('数据源状态已变化或正在处理，请在列表中重新操作。');
                    return;
                  }
                  _setSourceEnabled(source, !enabled, offerUndo: false);
                },
              )
            : null,
      );
    } on Object {
      if (!mounted) return;
      _showMessage('数据源状态更新失败，请稍后重试。');
    }
  }

  void _setQuery(String query) {
    setState(() => _query = query);
    if (_tvListScroll.hasClients) _tvListScroll.jumpTo(0);
  }

  void _setFilters(_DataSourceFilters filters) {
    setState(() => _filters = filters);
    if (_tvListScroll.hasClients) _tvListScroll.jumpTo(0);
  }

  void _reset() {
    _searchController.clear();
    setState(() {
      _query = '';
      _filters = _filters.withoutCriteria;
    });
    if (_tvListScroll.hasClients) _tvListScroll.jumpTo(0);
    if (TvModeScope.isEnabled(context)) _focusTvEntry();
  }

  Future<void> _openFilters() async {
    FocusScope.of(context).unfocus();
    final next = await showSourceManagementSheet<_DataSourceFilters>(
      context: context,
      builder: (_) => _DataSourceFilterSheet(filters: _filters, sources: widget.sources, query: _query),
    );
    if (mounted && next != null) _setFilters(next);
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.sources;
    final pending = ref.watch(pluginRuntimeSourceActionProvider);
    final removal = ref.watch(pluginRuntimeSourceRemovalProgressProvider);
    final importing = ref.watch(pluginRuntimeSourceImportProvider);
    final busy = importing.isImporting || pending.isNotEmpty || removal.isRemoving;
    final showOnline = ref.watch(sourceInstallProgressProvider.select((task) => task.visible && (task.running || !busy)));
    final matchingQuery = sources.where((source) => _matchesSourceQuery(source, _query));
    final visible = matchingQuery.where(_filters.matches).toList(growable: false);
    final VoidCallback? onAdd = busy ? null : _importDataSource;
    final progress = showOnline
        ? const SourceInstallNotice()
        : importing.isImporting
        ? _DataSourceImportProgress(state: importing)
        : removal.isRemoving
        ? _DataSourceRemovalProgress(progress: removal)
        : null;
    final indices = {for (var index = 0; index < visible.length; index++) visible[index].id: index};
    int? sourceIndex(Key key) => key is ValueKey<String> ? indices[key.value] : null;
    Widget sourceRow(BuildContext context, int index) {
      final source = visible[index];
      return DataSourceManagementRow(
        key: ValueKey(source.id),
        compact: !_filters.showDescriptions,
        dense: _shortSourcePage(context),
        source: source,
        isPending: pending.contains(source.id),
        writesLocked: busy,
        first: index == 0,
        last: index == visible.length - 1,
        onPressed: () {
          if (!TvModeScope.isEnabled(context)) FocusScope.of(context).unfocus();
          widget.onSourcePressed(source.id);
        },
        onDiscover: widget.onDiscoverSource == null ? null : () => widget.onDiscoverSource!(source.id),
        onSearch: widget.onSearchSource == null ? null : () => widget.onSearchSource!(source.id),
        onOpenSourceUrl: source.website == null ? null : () => widget.onOpenSourceUrl(source),
        onChanged: (enabled) => _setSourceEnabled(source, enabled),
      );
    }

    if (TvModeScope.isEnabled(context)) {
      return _TvDataSourceContent(
        sources: sources,
        visibleCount: visible.length,
        sourceBuilder: sourceRow,
        sourceIndex: sourceIndex,
        listScroll: _tvListScroll,
        filter: _filters.kind,
        onFilter: (value) => _setFilters(_filters.copyWith(kind: value)),
        statusFilter: _filters.status,
        onStatusFilter: (value) => _setFilters(_filters.copyWith(status: value)),
        query: _query,
        onQuery: _setQuery,
        onReset: _reset,
        addFocus: _addFocus,
        categoryFocus: _tvCategoryFocus,
        categoryScroll: _tvCategoryScroll,
        onAdd: onAdd,
        onRetry: widget.onRetry,
        progress: progress,
      );
    }
    final bottom = MediaQuery.paddingOf(context).bottom;
    const gutter = EdgeInsets.symmetric(horizontal: AppSpacing.comfortable);
    final hasCriteria = _filters.activeCount > 0 || _query.trim().isNotEmpty;
    final list = CustomScrollView(
      key: const PageStorageKey('data-source-management-content'),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: gutter,
          sliver: SliverToBoxAdapter(
            child: _SourceQuickActions(
              onLocal: onAdd,
              onOnline: busy ? null : () => _importDataSource(online: true),
              onUpdate: busy || sources.isEmpty ? null : () => checkSourceUpdates(context, ref),
              showUpdate: sources.isNotEmpty,
            ),
          ),
        ),
        if (sources.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _DataSourceEmptyState(
              icon: Icons.layers_outlined,
              title: importing.isImporting ? '正在添加数据源' : '还没有数据源',
              description: importing.isImporting
                  ? '完成后，已安装的数据源会显示在这里。'
                  : supportsSourceCollectionImport
                  ? '点「在线安装」挑选数据源，或从本地文件导入。启用后就能在发现和搜索中使用。'
                  : '从本地文件导入，启用后就能在发现和搜索中使用。',
            ),
          )
        else ...[
          SliverPadding(
            padding: gutter,
            sliver: SliverToBoxAdapter(
              child: _DataSourceListControls(
                total: sources.length,
                counts: {
                  for (final status in _DataSourceStatusFilter.values)
                    status: matchingQuery.where(_filters.kind.matches).where(status.matches).length,
                },
                visible: visible.length,
                filtered: hasCriteria,
                filters: _filters,
                controller: _searchController,
                query: _query,
                onQuery: _setQuery,
                onClearQuery: () {
                  _searchController.clear();
                  _setQuery('');
                },
                onFilters: _openFilters,
                onStatus: (status) => _setFilters(_filters.copyWith(status: status)),
                onClearKind: () => _setFilters(_filters.copyWith(kind: _DataSourceFilter.all)),
              ),
            ),
          ),
          if (visible.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _DataSourceEmptyState(
                icon: Icons.search_off_rounded,
                title: '没有符合条件的数据源',
                description: '试试其他关键词，或清除筛选查看全部。',
                action: TextButton(onPressed: _reset, child: const Text('清除筛选')),
              ),
            )
          else
            SliverPadding(
              padding: gutter.copyWith(bottom: AppSpacing.section + bottom),
              sliver: SliverList.builder(itemCount: visible.length, findChildIndexCallback: sourceIndex, itemBuilder: sourceRow),
            ),
        ],
      ],
    );
    return Column(
      children: [
        if (progress != null || widget.onRetry != null)
          Padding(
            padding: gutter,
            child: _DataSourceNotice(
              progress: progress,
              onRetry: progress == null ? widget.onRetry : null,
              logs: importing.isImporting && !showOnline ? importing.logs : const [],
            ),
          ),
        Expanded(
          child: MotionRefreshIndicator(
            onRefresh: () async {
              if (ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
              // 错误由上层的 connection.when 负责，已有列表在刷新时仍可浏览。
              try {
                ref.invalidate(pluginRuntimeConnectionProvider);
                await ref.read(pluginRuntimeConnectionProvider.future);
              } on Object {
                return;
              }
            },
            child: list,
          ),
        ),
      ],
    );
  }
}

enum _DataSourceFilter {
  all('全部'),
  novel('小说'),
  manga('漫画'),
  audio('音频'),
  video('视频');

  const _DataSourceFilter(this.label);
  final String label;
  bool matches(DataSourceManagementRowData source) => this == all || source.contentKinds.contains(name);
}

enum _DataSourceStatusFilter {
  all('全部状态'),
  enabled('已启用'),
  disabled('已停用'),
  attention('待处理'),
  development('开发');

  const _DataSourceStatusFilter(this.label);
  final String label;
  bool matches(DataSourceManagementRowData source) => switch (this) {
    all => true,
    enabled => source.enabled,
    disabled => !source.enabled,
    attention => source.needsAttention,
    development => source.isDevelopment,
  };
}

class _DataSourceFilters {
  const _DataSourceFilters({this.kind = _DataSourceFilter.all, this.status = _DataSourceStatusFilter.all, this.showDescriptions = false});

  final _DataSourceFilter kind;
  final _DataSourceStatusFilter status;
  final bool showDescriptions;

  int get activeCount => (kind == _DataSourceFilter.all ? 0 : 1) + (status == _DataSourceStatusFilter.all ? 0 : 1);
  _DataSourceFilters get withoutCriteria => _DataSourceFilters(showDescriptions: showDescriptions);
  bool matches(DataSourceManagementRowData source) => kind.matches(source) && status.matches(source);

  _DataSourceFilters copyWith({_DataSourceFilter? kind, _DataSourceStatusFilter? status, bool? showDescriptions}) => _DataSourceFilters(
    kind: kind ?? this.kind,
    status: status ?? this.status,
    showDescriptions: showDescriptions ?? this.showDescriptions,
  );
}

bool _matchesSourceQuery(DataSourceManagementRowData source, String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return true;
  return '${source.name} ${source.id} ${source.description} ${source.kindLabel} ${source.sourceUrl ?? ''}'.toLowerCase().contains(
    normalized,
  );
}
