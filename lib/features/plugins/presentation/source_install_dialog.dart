/// 在线安装、自动升级和手动升级共用同一份可收起的进度明细。
/// 百分比仅指下载字节。Runtime 按整批安装，逐项结论等目录确认后再展示。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import '../application/plugin_runtime_connection.dart';
import '../application/source_install_progress.dart';
import 'source_management_tv.dart';

Future<bool> showSourceInstallDialog(BuildContext context, {bool allowRetry = false}) async {
  final progress = ProviderScope.containerOf(context).read(sourceInstallProgressProvider);
  final retry = await showSourceManagementDialog<bool>(
    context: context,
    builder: (_) => _SourceInstallDialog(allowRetry: allowRetry),
  );
  progress.dismiss();
  return retry == true;
}

String _bytes(int count) {
  if (count < 1024) return '$count B';
  if (count < 1024 * 1024) return '${(count / 1024).toStringAsFixed(1)} KB';
  return '${(count / 1024 / 1024).toStringAsFixed(1)} MB';
}

String _duration(Duration elapsed) =>
    elapsed.inMilliseconds < 1000 ? '${elapsed.inMilliseconds} 毫秒' : '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒';

extension on SourceInstallProgress {
  String get title {
    final name = automatic
        ? '数据源自动更新'
        : updating
        ? '数据源更新'
        : '在线数据源安装';
    if (paused) return '$name已暂停';
    if (running) return updating ? '正在更新数据源' : '正在安装数据源';
    if (failed != 0) return failed == items.length ? '$name失败' : '$name部分失败';
    if (pending == items.length) return '更新已保存';
    return '$name完成';
  }

  String get summary {
    if (paused) return '回到前台空闲时重试';
    if (downloading) return '已下载 ${_bytes(receivedBytes)} / ${_bytes(totalBytes)}';
    if (installing) return '正在校验并安装 ${items.length - failed} 项';
    if (running) return '正在刷新数据源列表';
    return ['成功 ${items.length - failed - pending} 项', if (pending > 0) '待生效 $pending 项', if (failed > 0) '失败 $failed 项'].join('  ·  ');
  }
}

/// Lightweight entry point on the management page, including silent updates.
class SourceInstallNotice extends ConsumerWidget {
  const SourceInstallNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(sourceInstallProgressProvider);
    final label = progress.running ? '查看进度' : '查看结果';
    void open() => showSourceInstallDialog(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(progress.automatic ? '自动更新 · ${progress.summary}' : progress.summary, maxLines: 2, overflow: TextOverflow.ellipsis),
              if (progress.running) ...[
                const SizedBox(height: AppSpacing.unit),
                MotionLinearProgressIndicator(value: progress.downloading ? progress.receivedBytes / progress.totalBytes : null),
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.compact),
        if (TvModeScope.isEnabled(context))
          TvFocusable(onPressed: open, child: Text(label))
        else
          TextButton(onPressed: open, child: Text(label)),
      ],
    );
  }
}

class _SourceInstallDialog extends ConsumerWidget {
  const _SourceInstallDialog({required this.allowRetry});
  final bool allowRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(sourceInstallProgressProvider);
    final message = ref.watch(pluginRuntimeSourceImportProvider.select((state) => state.message));
    final items = progress.items.toList(growable: false);
    final tv = TvModeScope.isEnabled(context);
    final theme = Theme.of(context);
    final short = MediaQuery.sizeOf(context).height < 460 || MediaQuery.textScalerOf(context).scale(16) > 24;
    final title = Text(progress.title, style: theme.textTheme.titleLarge);
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (short) title,
        const SizedBox(height: AppSpacing.compact),
        Semantics(liveRegion: true, child: Text(progress.summary, style: theme.textTheme.bodyLarge)),
        if (progress.running) ...[
          const SizedBox(height: AppSpacing.compact),
          MotionLinearProgressIndicator(value: progress.downloading ? progress.receivedBytes / progress.totalBytes : null, minHeight: 5),
          if (progress.installing && message.isNotEmpty && !const {'正在检查数据源更新', '正在获取在线数据源', '正在自动更新数据源'}.contains(message))
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.compact),
              child: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
        ] else if (!progress.paused) ...[
          const SizedBox(height: AppSpacing.unit),
          Text(
            [
              '下载与校验 ${_duration(progress.downloadTime)}',
              if (progress.submitted) '${progress.pending == items.length ? '暂存' : '安装与刷新'} ${_duration(progress.installTime)}',
            ].join('  ·  '),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          if (progress.refreshFailed) const Text('列表刷新失败，请返回管理页重试。'),
        ],
        const SizedBox(height: AppSpacing.compact),
      ],
    );
    final close = progress.running ? '收起' : '知道了';
    final retry = progress.updating ? '重新检查' : '重新选择';
    void pop(bool retry) => Navigator.of(context).pop(retry);
    return MotionDialog(
      key: const Key('source-install-dialog'),
      insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
      constraints: BoxConstraints(maxWidth: tv ? 880 : 560),
      child: Padding(
        padding: EdgeInsets.all(short ? AppSpacing.regular : AppSpacing.compactPagePadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!short) ...[title, header],
            Flexible(
              child: tv
                  ? TvSourceScrollBody(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [if (short) header, for (final item in items) _SourceInstallRow(item)],
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: items.length + (short ? 1 : 0),
                      itemBuilder: (_, index) => short && index == 0 ? header : _SourceInstallRow(items[index - (short ? 1 : 0)]),
                    ),
            ),
            const SizedBox(height: AppSpacing.compact),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.compact,
              children: [
                if (tv)
                  TvFocusable(autofocus: true, onPressed: () => pop(false), child: Text(close))
                else
                  TextButton(autofocus: true, onPressed: () => pop(false), child: Text(close)),
                if (allowRetry && !progress.running && progress.failed > 0)
                  if (tv)
                    TvFocusable(onPressed: () => pop(true), child: Text(retry))
                  else
                    FilledButton(onPressed: () => pop(true), child: Text(retry)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceInstallRow extends StatelessWidget {
  const _SourceInstallRow(this.item);
  final SourceInstallItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final plugin = item.plugin;
    final old = item.candidate.plan.receiverVersion;
    final downloading = item.phase == SourceInstallPhase.downloading;
    final status = switch (item.phase) {
      SourceInstallPhase.queued => '排队中',
      SourceInstallPhase.downloading => item.received == 0 ? '连接中' : '下载中 ${(item.fraction * 100).floor()}%',
      SourceInstallPhase.verifying => '正在校验',
      SourceInstallPhase.ready => '已校验，等待安装',
      SourceInstallPhase.installing => '安装中',
      SourceInstallPhase.pending => '已保存，下次启动生效',
      SourceInstallPhase.installed => old == null ? '已安装' : '已更新',
      SourceInstallPhase.failed => item.error ?? '安装失败',
      SourceInstallPhase.paused => '已暂停',
    };
    final (icon, color) = switch (item.phase) {
      SourceInstallPhase.installed => (Icons.check_circle_outline_rounded, tokens.success),
      SourceInstallPhase.failed => (Icons.error_outline_rounded, theme.colorScheme.error),
      SourceInstallPhase.pending || SourceInstallPhase.paused || SourceInstallPhase.queued => (Icons.schedule_rounded, tokens.mutedText),
      SourceInstallPhase.downloading => (Icons.south_rounded, tokens.accent),
      _ => (Icons.inventory_2_outlined, tokens.accent),
    };
    return Padding(
      key: ValueKey('source-install-${plugin.id}'),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpacing.regular),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.compact,
                  runSpacing: AppSpacing.unit,
                  children: [
                    Text(plugin.name, style: theme.textTheme.titleSmall),
                    Text(status, style: theme.textTheme.bodyMedium?.copyWith(color: color)),
                  ],
                ),
                const SizedBox(height: AppSpacing.unit),
                Text(
                  '${old == null ? '' : 'v$old → '}v${plugin.version}  ·  ${downloading ? '${_bytes(item.received)} / ' : ''}${_bytes(plugin.byteLength)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                ),
                if (downloading) ...[
                  const SizedBox(height: AppSpacing.compact),
                  MotionLinearProgressIndicator(value: item.fraction, backgroundColor: tokens.divider, color: tokens.accent),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
