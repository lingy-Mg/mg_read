/// 数据源管理的无状态列表控件、概览与任务进度。
/// 仅接收展示数据和显式回调，不执行 IO 或持有业务状态。
part of 'plugin_runtime_status_page.dart';

class _DataSourceImportProgress extends StatelessWidget {
  const _DataSourceImportProgress({required this.state});

  final PluginSourceImportState state;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final double? fraction = state.fraction?.clamp(0, 1).toDouble();
    final String percent = fraction == null ? '处理中' : '${(fraction * 100).round()}%';
    return Semantics(
      liveRegion: true,
      label: '${state.message}，$percent',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(state.message, style: Theme.of(context).textTheme.bodyMedium)),
              Text(percent, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
            ],
          ),
          const SizedBox(height: AppSpacing.unit),
          MotionLinearProgressIndicator(value: fraction, minHeight: 4, backgroundColor: tokens.divider, color: tokens.accent),
        ],
      ),
    );
  }
}

class _DataSourceImportLog extends StatelessWidget {
  const _DataSourceImportLog({required this.logs});

  final List<String> logs;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Container(
      key: const Key('data-source-import-log'),
      constraints: const BoxConstraints(maxHeight: 128),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit),
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.detailControl),
      child: ListView(
        shrinkWrap: true,
        children: logs
            .map(
              (String log) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('· $log', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
              ),
            )
            .toList(growable: false),
      ),
    );
  }
}

class _DataSourceRemovalProgress extends StatelessWidget {
  const _DataSourceRemovalProgress({required this.progress});

  final PluginSourceRemovalProgress progress;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final fraction = progress.fraction;
    final count = progress.totalItems == 0 ? '处理中' : '${progress.completedItems}/${progress.totalItems}';
    return Semantics(
      liveRegion: true,
      label: '${progress.message}，$count',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(progress.message, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
              ),
              Text(count, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
            ],
          ),
          const SizedBox(height: AppSpacing.unit),
          MotionLinearProgressIndicator(value: fraction, minHeight: 4, backgroundColor: tokens.divider, color: tokens.notification),
        ],
      ),
    );
  }
}

class _DataSourceSearchField extends StatelessWidget {
  const _DataSourceSearchField({required this.controller, required this.query, required this.onChanged, required this.onClear});

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return TvTextInputNavigation(
      child: MotionTextField(
        key: const Key('data-source-search'),
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索已安装的数据源',
          prefixIcon: const Icon(Icons.search_rounded, size: 21),
          suffixIcon: query.isEmpty
              ? null
              : MotionIconButtonSurface(
                  child: IconButton(
                    key: const Key('data-source-search-clear'),
                    tooltip: '清除搜索',
                    onPressed: onClear,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
          filled: true,
          fillColor: tokens.mutedSurface,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
          enabledBorder: OutlineInputBorder(borderRadius: AppRadii.detailControl, borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
            borderRadius: AppRadii.detailControl,
            borderSide: BorderSide(color: tokens.accent, width: 1.4),
          ),
        ),
      ),
    );
  }
}

class _DataSourceListControls extends StatelessWidget {
  const _DataSourceListControls({
    required this.total,
    required this.counts,
    required this.visible,
    required this.filtered,
    required this.filters,
    required this.controller,
    required this.query,
    required this.onQuery,
    required this.onClearQuery,
    required this.onFilters,
    required this.onStatus,
    required this.onClearKind,
  });

  final int total;
  final Map<_DataSourceStatusFilter, int> counts;
  final int visible;
  final bool filtered;
  final _DataSourceFilters filters;
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onQuery;
  final VoidCallback onClearQuery;
  final VoidCallback onFilters;
  final ValueChanged<_DataSourceStatusFilter> onStatus;
  final VoidCallback onClearKind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final hasKind = filters.kind != _DataSourceFilter.all;
    final statuses = [
      _DataSourceStatusFilter.all,
      if (counts[_DataSourceStatusFilter.attention]! > 0 || filters.status == _DataSourceStatusFilter.attention)
        _DataSourceStatusFilter.attention,
      _DataSourceStatusFilter.enabled,
      _DataSourceStatusFilter.disabled,
      if (counts[_DataSourceStatusFilter.development]! > 0 || filters.status == _DataSourceStatusFilter.development)
        _DataSourceStatusFilter.development,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.detailControl),
          child: Row(
            children: [
              Expanded(
                child: _DataSourceSearchField(controller: controller, query: query, onChanged: onQuery, onClear: onClearQuery),
              ),
              Container(height: 18, width: 1, color: tokens.divider),
              IconButton(
                key: const Key('data-source-open-filters'),
                tooltip: '筛选与显示',
                onPressed: onFilters,
                color: hasKind || filters.showDescriptions ? tokens.accent : tokens.mutedText,
                icon: Badge(isLabelVisible: hasKind || filters.showDescriptions, child: const Icon(Icons.tune_rounded, size: 20)),
              ),
            ],
          ),
        ),
        SizedBox(height: _shortSourcePage(context) ? AppSpacing.unit : AppSpacing.compact),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final status in statuses)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.comfortable),
                  child: _SourceStatusTab(
                    status: status,
                    count: counts[status]!,
                    selected: filters.status == status,
                    onTap: () => onStatus(status),
                  ),
                ),
            ],
          ),
        ),
        if (filtered && (hasKind || query.trim().isNotEmpty))
          Row(
            children: [
              if (hasKind)
                Flexible(
                  child: TextButton.icon(
                    key: const Key('data-source-remove-kind'),
                    icon: const Icon(Icons.close_rounded, size: 15),
                    onPressed: onClearKind,
                    label: Text(filters.kind.label),
                  ),
                ),
              const Spacer(),
              Text('$visible / $total', style: theme.textTheme.labelMedium?.copyWith(color: tokens.mutedText)),
            ],
          ),
      ],
    );
  }
}

class _SourceStatusTab extends StatelessWidget {
  const _SourceStatusTab({required this.status, required this.selected, required this.count, required this.onTap});
  final _DataSourceStatusFilter status;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final color = selected ? tokens.accent : tokens.mutedText;
    final label = status == _DataSourceStatusFilter.all ? '全部' : status.label;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: Key('data-source-quick-${status.name}'),
        borderRadius: AppRadii.control,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 6),
                Text.rich(
                  TextSpan(
                    text: label,
                    children: [
                      TextSpan(
                        text: ' $count',
                        style: theme.textTheme.labelMedium?.copyWith(color: color),
                      ),
                    ],
                  ),
                  style: theme.textTheme.titleSmall?.copyWith(color: color),
                ),
                const SizedBox(height: 5),
                DecoratedBox(
                  decoration: BoxDecoration(color: selected ? color : Colors.transparent, borderRadius: AppRadii.pill),
                  child: const SizedBox(height: 2.5, width: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DataSourceEmptyState extends StatelessWidget {
  const _DataSourceEmptyState({required this.icon, required this.title, required this.description, this.action});

  final IconData icon;
  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Center(
      child: AppStatusPanel(icon: icon, title: title, description: description, action: action),
    ),
  );
}

class _DataSourceNotice extends StatelessWidget {
  const _DataSourceNotice({this.progress, this.onRetry, this.logs = const []});

  final Widget? progress;
  final VoidCallback? onRetry;
  final List<String> logs;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.compact),
      padding: const EdgeInsets.all(AppSpacing.regular),
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.detailControl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (progress case final progress?)
            Row(
              children: [
                Expanded(child: progress),
                if (logs.isNotEmpty)
                  IconButton(
                    tooltip: '处理记录',
                    onPressed: () => showSourceManagementDialog<void>(
                      context: context,
                      builder: (dialogContext) => SourceManagementDialog(
                        title: const Text('处理记录'),
                        content: SizedBox(width: 360, child: _DataSourceImportLog(logs: logs)),
                        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('关闭'))],
                      ),
                    ),
                    icon: const Icon(Icons.receipt_long_outlined),
                  ),
              ],
            ),
          if (onRetry != null)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                const Text('无法刷新，当前显示上次的列表'),
                TextButton(onPressed: onRetry, child: const Text('重试')),
              ],
            ),
        ],
      ),
    );
  }
}

class _DataSourceFilterSheet extends StatefulWidget {
  const _DataSourceFilterSheet({required this.filters, required this.sources, required this.query});

  final _DataSourceFilters filters;
  final List<DataSourceManagementRowData> sources;
  final String query;

  @override
  State<_DataSourceFilterSheet> createState() => _DataSourceFilterSheetState();
}

class _DataSourceFilterSheetState extends State<_DataSourceFilterSheet> {
  late _DataSourceFilters _draft = widget.filters;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final matchingQuery = widget.sources.where((source) => _matchesSourceQuery(source, widget.query)).toList(growable: false);
    final matches = matchingQuery.where(_draft.matches).length;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.comfortable, 0, AppSpacing.comfortable, AppSpacing.comfortable),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('筛选与显示', style: theme.textTheme.titleLarge),
                      const SizedBox(height: AppSpacing.comfortable),
                      Text('内容类型', style: theme.textTheme.titleSmall),
                      const SizedBox(height: AppSpacing.unit),
                      Wrap(
                        spacing: AppSpacing.compact,
                        children: [
                          for (final kind in _DataSourceFilter.values)
                            _chip(
                              key: Key('data-source-filter-${kind.name}'),
                              label: '${kind.label} ${matchingQuery.where(kind.matches).length}',
                              selected: _draft.kind == kind,
                              select: () => setState(() => _draft = _draft.copyWith(kind: kind)),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.regular),
                      MotionSwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('显示简介和网址'),
                        value: _draft.showDescriptions,
                        onChanged: (value) => setState(() => _draft = _draft.copyWith(showDescriptions: value)),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(color: tokens.divider),
              Row(
                children: [
                  TextButton(
                    onPressed: _draft.activeCount == 0 && !_draft.showDescriptions
                        ? null
                        : () => setState(() => _draft = const _DataSourceFilters()),
                    child: const Text('重置'),
                  ),
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(
                    child: FilledButton(
                      key: const Key('data-source-apply-filters'),
                      onPressed: () => Navigator.of(context).pop(_draft),
                      child: Text('查看 $matches 个结果', textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip({required Key key, required String label, required bool selected, required VoidCallback select}) => MotionChoiceChip(
    key: key,
    chipAnimationStyle: motionChipAnimationStyle(context),
    label: Text(label),
    selected: selected,
    onSelected: (_) => select(),
  );
}
