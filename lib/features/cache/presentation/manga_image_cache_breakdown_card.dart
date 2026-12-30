/// 漫画图片缓存按书展示。已清空的条目不重复列出，旧缓存仍单独计入明细。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/cache/application/cover_cache_manager.dart';
import 'package:mg_read/features/cache/presentation/cache_file_summary.dart';

final class MangaImageCacheBreakdownCard extends StatefulWidget {
  const MangaImageCacheBreakdownCard({required this.state, required this.onClear, super.key});
  final MangaImageCacheManagementState state;
  final VoidCallback onClear;
  @override
  State<MangaImageCacheBreakdownCard> createState() => _MangaImageCacheBreakdownCardState();
}

class _MangaImageCacheBreakdownCardState extends State<MangaImageCacheBreakdownCard> {
  bool _expanded = false;
  int _limit = 6;

  @override
  Widget build(BuildContext context) {
    final value = widget.state;
    final usage = value.usage;
    final entries = usage.entries.where((e) => e.bytes > 0);
    final count = entries.length;
    final busy = value.isClearing || value.isRefreshing;
    final text = Theme.of(context).textTheme;
    final tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CacheUsageRow(
          actionKey: const Key('manga-image-cache-details'),
          title: '漫画正文图片缓存',
          icon: Icons.auto_stories_outlined,
          expanded: _expanded,
          subtitle: value.isClearing
              ? '正在清理…'
              : count > 0
              ? '查看 $count 部漫画的用量'
              : '浏览漫画时自动缓存',
          amount: usage.totalBytes == 0 ? '无缓存' : formatStorageBytes(usage.totalBytes),
          busy: busy,
          onPressed: () => setState(() {
            _expanded = !_expanded;
            _limit = 6;
          }),
        ),
        if (value.feedback case final feedback?)
          CacheFeedbackLine(switch (feedback) {
            MangaImageCacheFeedback.cleared => '漫画正文图片缓存已清理完成。',
            MangaImageCacheFeedback.alreadyEmpty => '漫画正文图片缓存已经为空。',
            MangaImageCacheFeedback.failure => '漫画正文图片缓存清理失败，请稍后重试。',
          }),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.regular, bottom: AppSpacing.regular),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('各漫画缓存', style: text.labelLarge?.copyWith(color: tokens.mutedText)),
                    TextButton.icon(
                      key: const Key('manga-image-cache-clear'),
                      onPressed: busy ? null : widget.onClear,
                      icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                      label: const Text('清理漫画图片'),
                    ),
                  ],
                ),
                for (final entry in entries.take(_limit))
                  _UsageRow(key: ValueKey('manga-image-cache-entry-${entry.itemId}'), title: entry.title, bytes: entry.bytes),
                if (count > _limit) TextButton(onPressed: () => setState(() => _limit += 20), child: Text('显示更多（剩余 ${count - _limit} 部）')),
                if (usage.unattributedBytes > 0)
                  _UsageRow(key: const Key('manga-image-cache-unattributed'), title: '旧版缓存（无法归属）', bytes: usage.unattributedBytes),
                if (usage.totalBytes == 0) Text('没有已缓存的漫画图片。', style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
              ],
            ),
          ),
      ],
    );
  }
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({required this.title, required this.bytes, super.key});
  final String title;
  final int bytes;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
        ),
        const SizedBox(width: AppSpacing.regular),
        Flexible(
          fit: FlexFit.loose,
          child: Text(formatStorageBytes(bytes, gigabyteDigits: 2), style: Theme.of(context).textTheme.labelLarge),
        ),
      ],
    ),
  );
}
