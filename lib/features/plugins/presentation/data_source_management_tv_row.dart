/// TV 数据源管理条目：确认打开详情，菜单键展开内容操作。
/// 卡片只持有菜单的临时选择，Runtime 状态和 IO 仍归调用方；处理中禁止重复操作。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'data_source_management_row.dart';
import 'source_management_tv.dart';

class TvDataSourceManagementRow extends StatelessWidget {
  const TvDataSourceManagementRow({
    required this.source,
    required this.pending,
    required this.writesLocked,
    required this.onDetail,
    required this.onToggle,
    this.onDiscover,
    this.onSearch,
    this.onOpenSourceUrl,
    super.key,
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
    final actions = <(String, String, VoidCallback?)>[
      if (onDiscover != null) ('discover', '浏览内容', available ? onDiscover : null),
      if (onSearch != null) ('search', '搜索内容', available ? onSearch : null),
      ('detail', '查看详情', onDetail),
      if (onOpenSourceUrl != null) ('open-url', '打开网站', onOpenSourceUrl),
      if (!source.isDevelopment) ('toggle', source.enabled ? '停用数据源' : '启用数据源', writesLocked || pending ? null : onToggle),
    ];
    final action = await showSourceManagementDialog<VoidCallback>(
      context: context,
      builder: (dialogContext) => SourceManagementDialog(
        title: Text(source.name),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(source.description, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 16),
                for (final (id, label, callback) in actions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TvFocusable(
                      key: ValueKey('data-source-$id-${source.id}'),
                      onPressed: callback == null ? null : () => Navigator.of(dialogContext).pop(callback),
                      child: Text(label),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [TvFocusable(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('返回'))],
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
        ? tokens.dataSourceAccent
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
                            style: TextStyle(color: statusColor, fontWeight: FontWeight.w600),
                            children: [
                              TextSpan(
                                text: ' · ${source.kindLabel}',
                                style: TextStyle(color: tokens.mutedText, fontWeight: FontWeight.normal),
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
