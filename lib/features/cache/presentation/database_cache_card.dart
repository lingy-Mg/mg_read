/// 数据库可复用空间与实际磁盘压缩分开展示，各操作独立确认。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/cache/application/database_cache_manager.dart';
import 'package:mg_read/features/cache/presentation/cache_file_summary.dart';

final class DatabaseCacheSection extends StatefulWidget {
  const DatabaseCacheSection({required this.state, required this.onRetry, required this.onClear, required this.onCompact, super.key});

  final AsyncValue<DatabaseCacheManagementState> state;
  final VoidCallback onRetry;
  final VoidCallback onClear;
  final VoidCallback onCompact;

  @override
  State<DatabaseCacheSection> createState() => _DatabaseCacheSectionState();
}

class _DatabaseCacheSectionState extends State<DatabaseCacheSection> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) => widget.state.when(
    loading: () => const CacheUsageRow(icon: Icons.dns_outlined, title: '数据库缓存', subtitle: '正在扫描可清理的数据库缓存…', busy: true),
    error: (_, _) => CacheUsageRow(
      icon: Icons.dns_outlined,
      title: '数据库缓存',
      subtitle: '数据库缓存信息暂不可用。',
      amount: '重试',
      retry: true,
      actionKey: const Key('database-cache-retry'),
      onPressed: widget.onRetry,
    ),
    data: (value) {
      final usage = value.usage;
      final compactable = usage.compactableDatabaseBytes;
      final canCompact = compactable > 0 || value.hasCompletedCleanup;
      final subtitle = value.isClearing
          ? '正在清理…'
          : value.isCompacting
          ? '正在压缩…'
          : !usage.isEmpty
          ? '可整理 ${formatStorageBytes(usage.estimatedReclaimableBytes)} 的闲置正文'
          : compactable > 0
          ? '可压缩约 ${formatStorageBytes(compactable)}'
          : '暂无可整理的正文';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CacheUsageRow(
            icon: Icons.dns_outlined,
            title: '数据库缓存',
            subtitle: subtitle,
            busy: value.isBusy,
            actionKey: const Key('database-cache-details'),
            expanded: _expanded,
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
          if (value.feedback case final feedback?) CacheFeedbackLine(_feedbackText(feedback, value.releasedBytes)),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.regular, bottom: AppSpacing.compact),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '清理后的空间可由数据库复用。压缩才能缩小磁盘文件，两项都不计入上方的文件用量。',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
                  ),
                  if (!usage.isEmpty)
                    CacheUsageRow(
                      actionKey: const Key('database-cache-clear'),
                      icon: Icons.cleaning_services_outlined,
                      title: '清理闲置正文',
                      subtitle: '${usage.orphanContentObjects} 项 · 正文 ${formatStorageBytes(usage.reclaimableContentBytes)}',
                      onPressed: value.isBusy ? null : widget.onClear,
                    ),
                  if (canCompact)
                    CacheUsageRow(
                      actionKey: const Key('database-cache-compact'),
                      icon: Icons.compress_rounded,
                      title: '压缩数据库',
                      amount: compactable > 0 ? formatStorageBytes(compactable) : null,
                      onPressed: value.isBusy ? null : widget.onCompact,
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('database-cache-refresh'),
                      onPressed: value.isBusy ? null : widget.onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('重新扫描'),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

String _feedbackText(DatabaseCacheFeedback feedback, int bytes) => switch (feedback) {
  DatabaseCacheFeedback.cleared => '数据库缓存已清理，约 ${formatStorageBytes(bytes)} 可供数据库复用。',
  DatabaseCacheFeedback.alreadyEmpty => '数据库缓存已经为空。',
  DatabaseCacheFeedback.partiallyCleared => '部分数据库缓存已清理，其余内容可重新扫描后重试。',
  DatabaseCacheFeedback.compacted => '数据库压缩完成，磁盘文件减少了 ${formatStorageBytes(bytes)}。',
  DatabaseCacheFeedback.alreadyCompact => '数据库当前无需进一步压缩。',
  DatabaseCacheFeedback.scanFailed => '重新扫描失败，仍保留上一次统计结果。',
  DatabaseCacheFeedback.clearFailed => '数据库缓存清理失败，请重新扫描后重试。',
  DatabaseCacheFeedback.compactFailed => '数据库压缩失败，现有数据不受影响。',
};
