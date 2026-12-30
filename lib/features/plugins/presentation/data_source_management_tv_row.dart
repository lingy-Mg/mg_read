/// TV 数据源管理条目：确认打开详情，菜单键展开内容操作。
/// 卡片只持有菜单的临时选择，Runtime 状态和 IO 仍归调用方；处理中禁止重复操作。
part of 'data_source_management_row.dart';

class _TvDataSourceManagementRow extends StatelessWidget {
  const _TvDataSourceManagementRow({
    required this.source,
    required this.pending,
    required this.writesLocked,
    required this.onDetail,
    required this.onToggle,
    this.onDiscover,
    this.onSearch,
    this.onOpenSourceUrl,
  });
  final DataSourceManagementRowData source;
  final bool pending;
  final bool writesLocked;
  final VoidCallback onDetail;
  final VoidCallback onToggle;
  final VoidCallback? onDiscover;
  final VoidCallback? onSearch;
  final VoidCallback? onOpenSourceUrl;

  Future<void> _showActions(BuildContext context) async {
    final available = source.enabled && source.canOpen && !pending;
    final actions = <(String, IconData, String, VoidCallback?)>[
      if (onDiscover != null) ('discover', Icons.explore_outlined, '浏览内容', available ? onDiscover : null),
      if (onSearch != null) ('search', Icons.search_rounded, '搜索内容', available ? onSearch : null),
      ('detail', Icons.info_outline_rounded, '查看详情', onDetail),
      if (onOpenSourceUrl != null) ('open-url', Icons.open_in_new_rounded, '打开网站', onOpenSourceUrl),
      if (!source.isDevelopment)
        (
          'toggle',
          source.enabled ? Icons.pause_circle_outline : Icons.play_circle_outline,
          source.enabled ? '停用数据源' : '启用数据源',
          writesLocked || pending ? null : onToggle,
        ),
    ];
    final first = actions.firstWhere((item) => item.$4 != null).$1;
    final theme = Theme.of(context);
    final action = await showSourceManagementDialog<VoidCallback>(
      context: context,
      // 命令菜单只让具体操作接收方向键。避免正文滚动区先获得焦点，按下键时一直翻页。
      builder: (dialogContext) => MotionDialog(
        insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.regular),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox(width: AppSpacing.compact),
                  Expanded(
                    child: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                  ),
                  TvFocusable(
                    label: '返回',
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.unit),
              Flexible(
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (source.description.trim().isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.compact, 0, AppSpacing.compact, AppSpacing.compact),
                          child: Text(
                            source.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                      for (final (id, icon, label, callback) in actions) ...[
                        if (id == 'toggle') const Divider(height: AppSpacing.regular),
                        TvFocusable(
                          key: ValueKey('data-source-$id-${source.id}'),
                          autofocus: id == first,
                          onPressed: callback == null ? null : () => Navigator.of(dialogContext).pop(callback),
                          child: Row(
                            children: [
                              Icon(icon, size: 20),
                              const SizedBox(width: AppSpacing.regular),
                              Expanded(child: Text(label)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (context.mounted) action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final status = pending
        ? '正在处理'
        : source.pendingVersion != null
        ? '更新待生效'
        : source.statusLabel;
    final statusColor = source.needsAttention
        ? tokens.notification
        : source.enabled && !pending
        ? tokens.accent
        : tokens.mutedText;
    return Padding(
      key: ValueKey('data-source-${source.id}'),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          Expanded(
            child: TvFocusable(
              key: ValueKey('data-source-open-${source.id}'),
              label: '${source.name}，$status，确认查看详情，菜单键打开内容操作',
              onPressed: onDetail,
              onMore: () => _showActions(context),
              child: Row(
                children: [
                  SourceIcon(sourceId: source.id, displayName: source.name, iconUrl: source.iconUrl, size: 48, borderRadius: 12),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                        const SizedBox(height: 6),
                        Text.rich(
                          TextSpan(
                            text: status,
                            style: TextStyle(color: statusColor, fontWeight: AppTypography.medium),
                            children: [
                              TextSpan(
                                text: ' · ${source.kindLabel}',
                                style: TextStyle(color: tokens.mutedText, fontWeight: AppTypography.regular),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.chevron_right_rounded),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          TvFocusable(
            key: ValueKey('data-source-menu-${source.id}'),
            label: '管理${source.name}',
            onPressed: () => _showActions(context),
            child: Icon(Icons.more_horiz_rounded, color: tokens.mutedText),
          ),
        ],
      ),
    );
  }
}
