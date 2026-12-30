/// 可再生文件的用量与批量清理选择。数据库内部可复用空间不计入磁盘文件。
/// 统计未完成的分类不参与本次批量操作，明细页可单独重试。
library;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';

enum FileCacheGroup {
  manga('漫画图片'),
  covers('书籍封面'),
  sources('数据源');

  const FileCacheGroup(this.label);
  final String label;

  Color color(AppThemeTokens tokens) => switch (this) {
    manga => tokens.accent,
    covers => tokens.success,
    sources => tokens.mutedText,
  };
}

class CacheFileSummary extends StatelessWidget {
  const CacheFileSummary({required this.amounts, required this.scanning, required this.clearing, required this.onClear, super.key});

  /// 缺失的统计用 null 表示。已扫描的空目录保留 0，允许区分“尚未完成”和“无缓存”。
  final Map<FileCacheGroup, int?> amounts;
  final bool scanning;
  final bool clearing;
  final ValueChanged<Set<FileCacheGroup>> onClear;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    final known = <FileCacheGroup, int>{
      for (final e in amounts.entries)
        if (e.value case final bytes? when bytes > 0) e.key: bytes,
    };
    final total = known.values.fold<int>(0, (sum, value) => sum + value);
    final incomplete = amounts.values.contains(null);
    final caption = clearing
        ? '正在清理文件…'
        : scanning
        ? '正在统计文件…'
        : incomplete
        ? '部分用量未能读取'
        : '可清理的文件';
    final action = known.isEmpty || clearing ? null : () => _choose(context, known);
    final size = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(caption, style: text.bodyLarge?.copyWith(color: tokens.mutedText)),
        const SizedBox(height: AppSpacing.unit),
        Text(total == 0 && incomplete ? '—' : formatStorageBytes(total), style: text.displaySmall),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (action == null)
          size
        else
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppSpacing.regular,
            runSpacing: AppSpacing.compact,
            children: [
              size,
              if (TvModeScope.isEnabled(context))
                TvFocusable(key: const Key('cache-choose'), onPressed: action, child: const Text('选择清理'))
              else
                FilledButton.icon(
                  key: const Key('cache-choose'),
                  onPressed: action,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 19),
                  label: const Text('选择清理'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, AppSpacing.minimumTouchTarget)),
                ),
            ],
          ),
        if (total > 0) ...[
          const SizedBox(height: AppSpacing.comfortable),
          ClipRRect(
            borderRadius: AppRadii.pill,
            child: SizedBox(
              height: 10,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final e in known.entries)
                    Expanded(
                      flex: e.value,
                      child: ColoredBox(color: e.key.color(tokens)),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.regular),
          Wrap(
            spacing: AppSpacing.comfortable,
            runSpacing: AppSpacing.compact,
            children: [
              for (final e in known.entries)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 8, color: e.key.color(tokens)),
                    const SizedBox(width: 6),
                    Flexible(child: Text('${e.key.label}  ${_percentage(e.value, total)}', style: text.bodyMedium)),
                  ],
                ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.regular),
        Text(
          incomplete
              ? '仅统计已读取的分类，其他分类可单独查看。'
              : total == 0
              ? '暂无可清理的文件。'
              : '清理后按需重新下载，保留书架、进度和书签。',
          style: text.bodyMedium?.copyWith(color: tokens.mutedText),
        ),
      ],
    );
  }

  String _percentage(int bytes, int total) {
    final percent = (100 * bytes / total).round();
    if (percent == 0) return '<1%';
    if (percent == 100 && bytes < total) return '>99%';
    return '$percent%';
  }

  Future<void> _choose(BuildContext context, Map<FileCacheGroup, int> known) async {
    final selected = known.keys.toSet();
    final result = await showDialog<Set<FileCacheGroup>>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(
        context,
        (dialogContext) => TvFocusRegion(
          child: StatefulBuilder(
            builder: (context, setState) {
              final sum = selected.fold<int>(0, (total, item) => total + known[item]!);
              return MotionAlertDialog(
                scrollable: true,
                insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.regular),
                title: const Text('选择要清理的文件'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final e in known.entries)
                      MotionCheckboxListTile(
                        key: Key('cache-choose-${e.key.name}'),
                        value: selected.contains(e.key),
                        contentPadding: EdgeInsets.zero,
                        title: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: AppSpacing.compact,
                          runSpacing: AppSpacing.unit,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.circle, size: 8, color: e.key.color(AppThemeTokens.of(context))),
                                const SizedBox(width: AppSpacing.compact),
                                Flexible(
                                  child: Text(
                                    e.key == FileCacheGroup.sources ? '全部数据源' : e.key.label,
                                    style: Theme.of(context).textTheme.titleMedium,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              formatStorageBytes(e.value),
                              style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: AppThemeTokens.of(context).mutedText),
                            ),
                          ],
                        ),
                        onChanged: (checked) => setState(() {
                          if (checked == true) {
                            selected.add(e.key);
                          } else {
                            selected.remove(e.key);
                          }
                        }),
                      ),
                    const SizedBox(height: AppSpacing.compact),
                    Text(
                      '仅删除勾选的缓存，再次查看图片时需联网。书架、正文、进度、书签和已下载视频都会保留。',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
                    ),
                  ],
                ),
                actions: [
                  TextButton(autofocus: true, onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
                  FilledButton(
                    key: const Key('cache-choose-confirm'),
                    onPressed: selected.isEmpty ? null : () => Navigator.pop(dialogContext, selected),
                    child: Text(selected.isEmpty ? '清理' : '清理 ${formatStorageBytes(sum)}'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (result != null && context.mounted) onClear(result);
  }
}

/// 分类本身是完整的触控和遥控操作目标，展开后的明细不进入其命中区域。
class CacheUsageRow extends StatelessWidget {
  const CacheUsageRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.amount,
    this.onPressed,
    this.expanded,
    this.actionKey,
    this.busy = false,
    this.retry = false,
    super.key,
  });
  final IconData icon;
  final String title;
  final String? subtitle, amount;
  final bool? expanded;
  final VoidCallback? onPressed;
  final Key? actionKey;
  final bool busy, retry;
  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    final mobilePadding = const EdgeInsets.symmetric(vertical: AppSpacing.regular);
    final row = Row(
      children: [
        Icon(icon, color: tokens.mutedText, size: 22),
        const SizedBox(width: AppSpacing.regular),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.compact,
                runSpacing: AppSpacing.unit,
                children: [
                  Text(title, style: text.titleMedium),
                  if (amount != null) Text(amount!, style: text.labelLarge?.copyWith(color: retry ? tokens.accent : tokens.mutedText)),
                ],
              ),
              if (subtitle != null) ...[
                const SizedBox(height: AppSpacing.unit),
                Text(subtitle!, style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.compact),
        if (busy)
          const SizedBox.square(dimension: 18, child: MotionCircularProgressIndicator(strokeWidth: 2))
        else if (onPressed != null)
          Icon(
            retry
                ? Icons.refresh_rounded
                : switch (expanded) {
                    true => Icons.expand_less_rounded,
                    false => Icons.expand_more_rounded,
                    null => Icons.chevron_right_rounded,
                  },
            color: retry ? tokens.accent : tokens.mutedText,
            size: 20,
          )
        else
          const SizedBox(width: 20),
      ],
    );
    if (TvModeScope.isEnabled(context)) {
      return TvFocusable(key: actionKey, onPressed: onPressed, selected: expanded ?? false, child: row);
    }
    return Semantics(
      button: onPressed != null,
      expanded: expanded,
      child: InkWell(
        key: actionKey,
        borderRadius: AppRadii.control,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(padding: mobilePadding, child: row),
        ),
      ),
    );
  }
}

class CacheFeedbackLine extends StatelessWidget {
  const CacheFeedbackLine(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.regular, left: AppSpacing.regular),
      child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText)),
    ),
  );
}
