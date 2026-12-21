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
              Expanded(
                child: Text(
                  state.message,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.dataSourceAccent, fontWeight: FontWeight.w600),
                ),
              ),
              Text(percent, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
            ],
          ),
          const SizedBox(height: AppSpacing.unit),
          MotionLinearProgressIndicator(
            value: fraction,
            minHeight: 4,
            backgroundColor: tokens.mutedSurface,
            color: tokens.dataSourceAccent,
          ),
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
          MotionLinearProgressIndicator(value: fraction, minHeight: 4, backgroundColor: tokens.mutedSurface, color: tokens.notification),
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
          hintText: '搜名称、标识或网址',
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
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.comfortable),
          enabledBorder: OutlineInputBorder(borderRadius: AppRadii.detailControl, borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
            borderRadius: AppRadii.detailControl,
            borderSide: BorderSide(color: tokens.dataSourceAccent, width: 1.4),
          ),
        ),
      ),
    );
  }
}

class _DataSourceListControls extends StatelessWidget {
  const _DataSourceListControls({
    required this.total,
    required this.enabled,
    required this.visible,
    required this.filtered,
    required this.filters,
    required this.controller,
    required this.query,
    required this.onQuery,
    required this.onClearQuery,
    required this.onFilters,
    required this.onAdd,
  });

  final int total;
  final int enabled;
  final int visible;
  final bool filtered;
  final _DataSourceFilters filters;
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onQuery;
  final VoidCallback onClearQuery;
  final VoidCallback onFilters;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final criteria = [
      if (filters.kind != _DataSourceFilter.all) filters.kind.label,
      if (filters.status != _DataSourceStatusFilter.all) filters.status.label,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.regular, bottom: AppSpacing.compact),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$total 个数据源', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    Text('$enabled 个已启用', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.compact),
              _AddDataSourceButton(onPressed: onAdd),
            ],
          ),
          const SizedBox(height: AppSpacing.regular),
          Row(
            children: [
              Expanded(
                child: _DataSourceSearchField(controller: controller, query: query, onChanged: onQuery, onClear: onClearQuery),
              ),
              const SizedBox(width: AppSpacing.compact),
              MotionIconButtonSurface(
                child: IconButton.filledTonal(
                  key: const Key('data-source-open-filters'),
                  tooltip: criteria.isEmpty ? '筛选数据源' : '筛选数据源，${criteria.join('、')}',
                  isSelected: criteria.isNotEmpty,
                  onPressed: onFilters,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(AppSpacing.minimumTouchTarget),
                    backgroundColor: criteria.isEmpty ? tokens.mutedSurface : tokens.accentSoft,
                    foregroundColor: criteria.isEmpty ? tokens.mutedText : tokens.dataSourceAccent,
                    shape: RoundedRectangleBorder(borderRadius: AppRadii.detailControl),
                  ),
                  icon: const Icon(Icons.tune_rounded),
                  selectedIcon: Badge(child: const Icon(Icons.tune_rounded)),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.regular),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  criteria.isNotEmpty
                      ? criteria.join(' · ')
                      : filtered
                      ? '搜索结果'
                      : '我的数据源',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (filtered) Text('$visible / $total', style: theme.textTheme.labelMedium?.copyWith(color: tokens.mutedText)),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddDataSourceButton extends StatelessWidget {
  const _AddDataSourceButton({this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    key: const Key('data-source-add'),
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, AppSpacing.minimumTouchTarget),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
    ),
    icon: const Icon(Icons.add_rounded, size: 19),
    label: const Text('添加数据源'),
  );
}

class _DataSourceEmptyState extends StatelessWidget {
  const _DataSourceEmptyState({required this.icon, required this.title, required this.description, required this.action});

  final IconData icon;
  final String title;
  final String description;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.all(AppSpacing.section),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.detailCard),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.comfortable),
                child: Icon(icon, size: 30, color: tokens.dataSourceAccent),
              ),
            ),
            const SizedBox(height: AppSpacing.comfortable),
            Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
            const SizedBox(height: AppSpacing.unit),
            Text(
              description,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
            ),
            const SizedBox(height: AppSpacing.regular),
            action,
          ],
        ),
      ),
    );
  }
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
      decoration: BoxDecoration(color: tokens.featureSurface, borderRadius: AppRadii.detailControl),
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
                      Text('筛选数据源', style: theme.textTheme.titleLarge),
                      const SizedBox(height: AppSpacing.comfortable),
                      Text('内容类型', style: theme.textTheme.titleSmall),
                      const SizedBox(height: AppSpacing.unit),
                      Wrap(
                        spacing: AppSpacing.compact,
                        children: [
                          for (final kind in _DataSourceFilter.values)
                            _chip(
                              key: Key('data-source-filter-${kind.name}'),
                              label: kind.label,
                              selected: _draft.kind == kind,
                              select: () => setState(() => _draft = _draft.copyWith(kind: kind)),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.regular),
                      Text('运行状态', style: theme.textTheme.titleSmall),
                      const SizedBox(height: AppSpacing.unit),
                      Wrap(
                        spacing: AppSpacing.compact,
                        children: [
                          for (final status in _DataSourceStatusFilter.values)
                            _chip(
                              key: Key('data-source-status-${status.name}'),
                              label: '${status.label} ${matchingQuery.where(_draft.kind.matches).where(status.matches).length}',
                              selected: _draft.status == status,
                              select: () => setState(() => _draft = _draft.copyWith(status: status)),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.compact),
                      MotionSwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('在列表显示简介'),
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
                    onPressed: _draft.activeCount == 0 ? null : () => setState(() => _draft = _draft.withoutCriteria),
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
