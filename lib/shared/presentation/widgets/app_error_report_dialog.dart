/// 失败说明与诊断详情的共用弹窗。调用方决定展示内容及允许复制的数据，
/// 这里仅保存当前弹窗的展开与复制反馈，不将报告写入日志或全局状态。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

enum _CopyStatus { idle, copying, copied, failed }

class AppErrorReportDialog extends StatefulWidget {
  const AppErrorReportDialog({
    required this.title,
    required this.message,
    required this.details,
    required this.copyKey,
    required this.closeKey,
    required this.onCopy,
    this.reasonKey,
    this.showReason = false,
    super.key,
  });

  final String title;
  final String message;
  final String details;
  final Key copyKey;
  final Key closeKey;
  final Key? reasonKey;
  final bool showReason;
  final Future<void> Function() onCopy;

  @override
  State<AppErrorReportDialog> createState() => _AppErrorReportDialogState();
}

class _AppErrorReportDialogState extends State<AppErrorReportDialog> {
  bool _expanded = false;
  _CopyStatus _status = _CopyStatus.idle;

  Future<void> _copy() async {
    if (_status == _CopyStatus.copying) return;
    setState(() => _status = _CopyStatus.copying);
    try {
      await widget.onCopy();
      if (mounted) setState(() => _status = _CopyStatus.copied);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _expanded = true;
        _status = _CopyStatus.failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = switch (_status) {
      _CopyStatus.copying => '复制中…',
      _CopyStatus.copied => '已复制',
      _CopyStatus.failed => '重新复制',
      _CopyStatus.idle => widget.showReason ? '复制错误原因' : '复制诊断信息',
    };
    return MotionAlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.compactPagePadding, vertical: AppSpacing.comfortable),
      constraints: const BoxConstraints(maxWidth: 480),
      title: Text(widget.title),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message),
          if (widget.showReason)
            const SizedBox(height: AppSpacing.comfortable)
          else
            Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                expanded: _expanded,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: colors.onSurfaceVariant),
                  onPressed: () => setState(() => _expanded = !_expanded),
                  icon: Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 20),
                  label: Text(_expanded ? '收起诊断信息' : '查看诊断信息'),
                ),
              ),
            ),
          if (_status == _CopyStatus.failed)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.compact),
                child: Text('复制失败，可手动选择文字。', style: theme.textTheme.bodyMedium?.copyWith(color: colors.error)),
              ),
            ),
          if (widget.showReason || _expanded)
            DecoratedBox(
              decoration: BoxDecoration(color: colors.surfaceContainer, borderRadius: AppRadii.control),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.regular),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.showReason) ...[
                      Text('错误原因', style: theme.textTheme.labelLarge?.copyWith(color: colors.onSurfaceVariant)),
                      const SizedBox(height: AppSpacing.unit),
                    ],
                    SelectableText(widget.details, key: widget.reasonKey, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
        ],
      ),
      actionsOverflowButtonSpacing: AppSpacing.unit,
      actions: [
        TextButton.icon(
          key: widget.copyKey,
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact)),
          onPressed: _status == _CopyStatus.copying ? null : _copy,
          icon: Icon(_status == _CopyStatus.copied ? Icons.check_rounded : Icons.copy_rounded, size: 18),
          label: Semantics(liveRegion: true, child: Text(label)),
        ),
        FilledButton(key: widget.closeKey, onPressed: () => Navigator.of(context).pop(), child: const Text('关闭')),
      ],
    );
  }
}
