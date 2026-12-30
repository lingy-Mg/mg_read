/// 数据源缓存维护。IO 与反馈由应用层持有；TV 将总量/批量操作与逐源清单分栏。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'source_management_tv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/plugin_cache_manager.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

/// User-facing maintenance page for Runtime-owned data-source caches.
class PluginCacheManagementPage extends ConsumerStatefulWidget {
  const PluginCacheManagementPage({required this.onBackRequested, required this.onDestinationRequested, super.key});

  final VoidCallback onBackRequested;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;

  @override
  ConsumerState<PluginCacheManagementPage> createState() => _PluginCacheManagementPageState();
}

class _PluginCacheManagementPageState extends ConsumerState<PluginCacheManagementPage> {
  bool _showEmpty = false;
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(pluginCacheManagementProvider);
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              AppSecondaryPageTopBar(
                headerKey: const Key('plugin-cache-top-bar'),
                backButtonKey: const Key('plugin-cache-back'),
                title: '数据源缓存',
                onBack: widget.onBackRequested,
                actions: [
                  if (state.asData?.value case final data?
                      when !data.isClearing && !data.isRefreshing && !data.entries.any((entry) => entry.isScanning))
                    AppSecondaryPageIconButton(
                      label: '重新统计',
                      icon: Icons.refresh_rounded,
                      onPressed: () => ref.read(pluginCacheManagementProvider.notifier).refresh(),
                    ),
                ],
              ),
              Expanded(
                child: state.when(
                  loading: () => const AppLoadingState(label: '正在读取缓存用量', message: '正在读取缓存用量', progressKey: Key('plugin-cache-loading')),
                  error: (Object _, StackTrace _) => Center(
                    child: TextButton(
                      key: const Key('plugin-cache-retry'),
                      onPressed: () => ref.read(pluginCacheManagementProvider.notifier).refresh(),
                      child: const Text('缓存信息暂不可用，点击重试'),
                    ),
                  ),
                  data: (value) => _CacheContent(
                    state: value,
                    showEmpty: _showEmpty,
                    onToggleEmpty: () => setState(() => _showEmpty = !_showEmpty),
                    onClearAll: () => _confirmAndClearAll(context, ref, value),
                    onClearPlugin: (entry) => _confirmAndClearPlugin(context, ref, entry),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmAndClearPlugin(BuildContext context, WidgetRef ref, PluginCacheEntry entry) async {
    final amount = entry.status == PluginCacheEntryStatus.loaded && entry.bytes > 0 ? '约 ${formatStorageBytes(entry.bytes)} 的' : '该数据源的';
    final confirmed = await _confirm(
      context,
      title: '清理 ${entry.displayName} 的缓存？',
      content: '将删除$amount网页与临时文件。书架和已保存的正文都会保留。',
      action: '清理',
    );
    if (!confirmed || !context.mounted) return;
    try {
      await ref.read(pluginCacheManagementProvider.notifier).clearPlugin(entry.pluginId);
    } on Object {
      // The controller retains a safe failure state for the page to render.
    }
  }

  Future<void> _confirmAndClearAll(BuildContext context, WidgetRef ref, PluginCacheManagementState state) async {
    final confirmed = await _confirm(
      context,
      title: '清理全部数据源缓存？',
      content: '将清理 ${state.entries.length} 个数据源的临时缓存，已保存到书架的内容不会受到影响。',
      action: '全部清理',
    );
    if (!confirmed || !context.mounted) return;
    try {
      await ref.read(pluginCacheManagementProvider.notifier).clearAll();
    } on Object {
      // The controller retains a safe failure state for the page to render.
    }
  }

  Future<bool> _confirm(BuildContext context, {required String title, required String content, required String action}) async =>
      await showSourceManagementDialog<bool>(
        context: context,
        builder: (dialogContext) => SourceManagementDialog(
          title: Text(title),
          content: Text(content),
          actions: <Widget>[
            TextButton(autofocus: true, onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
            FilledButton(
              key: const Key('plugin-cache-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

class _CacheContent extends StatelessWidget {
  const _CacheContent({
    required this.state,
    required this.onClearAll,
    required this.onClearPlugin,
    required this.showEmpty,
    required this.onToggleEmpty,
  });
  final bool showEmpty;
  final VoidCallback onToggleEmpty;

  final PluginCacheManagementState state;
  final VoidCallback onClearAll;
  final ValueChanged<PluginCacheEntry> onClearPlugin;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final style = Theme.of(context).textTheme;
    final scanning = state.isRefreshing || state.entries.any((e) => e.isScanning);
    final failed = state.entries.where((e) => e.status == PluginCacheEntryStatus.failed).length;
    final complete = !scanning && failed == 0;
    final total = state.totalBytes;
    final summary = total == 0 && !complete ? '—' : formatStorageBytes(total);
    final caption = scanning
        ? '已统计 ${state.entries.where((e) => !e.isScanning).length} / ${state.entries.length} 个数据源'
        : failed > 0
        ? '已统计部分用量，$failed 个读取失败'
        : '${state.entries.length} 个数据源';
    final empty = state.entries.where((e) => e.status == PluginCacheEntryStatus.loaded && e.bytes == 0);
    final visible = [
      for (final e in state.entries)
        if (e.bytes > 0 || e.status != PluginCacheEntryStatus.loaded) e,
    ];
    // 扫描时保持位置，避免清理错行。完成后才按实际占用从大到小排列。
    if (!scanning) {
      visible.sort((a, b) => a.bytes != b.bytes ? b.bytes.compareTo(a.bytes) : a.displayName.compareTo(b.displayName));
    }
    final canClear = !state.isClearing && !scanning && state.entries.isNotEmpty;
    if (TvModeScope.isEnabled(context)) {
      return TvSourceWorkspace(
        key: const Key('plugin-cache-content'),
        sidebar: ListView(
          padding: const EdgeInsets.all(4),
          children: [
            TvSourcePanel(title: summary, icon: Icons.storage_rounded, child: Text(caption)),
            const SizedBox(height: 16),
            TvFocusable(
              key: const Key('plugin-cache-clear-all'),
              onPressed: canClear ? onClearAll : null,
              child: Text(state.isClearing ? '正在清理…' : '清理全部缓存'),
            ),
            const SizedBox(height: 16),
            const SourceManagementInfo(child: Text('清理临时缓存，已保存到书架的内容会保留。')),
          ],
        ),
        child: ListView(
          padding: const EdgeInsets.all(4),
          children: [
            if (state.feedback != null) _FeedbackCard(feedback: state.feedback!),
            if (state.entries.isEmpty) const TvSourcePanel(title: '暂无缓存', child: Text('暂无已安装数据源的缓存。')),
            if (empty.isNotEmpty)
              TvFocusable(
                key: const Key('plugin-cache-show-empty'),
                onPressed: onToggleEmpty,
                child: Text(showEmpty ? '收起空缓存' : '另有 ${empty.length} 个数据源暂无缓存'),
              ),
            for (final entry in [...visible, if (showEmpty) ...empty])
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TvFocusable(
                  key: ValueKey('plugin-cache-clear-${entry.pluginId}'),
                  onPressed: state.isClearing || scanning ? null : () => onClearPlugin(entry),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_outlined),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(entry.displayName, style: Theme.of(context).textTheme.titleLarge),
                            const SizedBox(height: 8),
                            Text(
                              entry.isScanning
                                  ? '正在读取缓存用量…'
                                  : entry.status == PluginCacheEntryStatus.failed
                                  ? '暂时无法读取缓存用量'
                                  : entry.bytes == 0
                                  ? '暂无缓存'
                                  : formatStorageBytes(entry.bytes),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.delete_outline),
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.readableContentMaxWidth),
        child: ListView(
          key: const Key('plugin-cache-content'),
          padding: const EdgeInsets.all(AppDetailMetrics.horizontalPadding),
          children: [
            Wrap(
              spacing: AppSpacing.regular,
              runSpacing: AppSpacing.compact,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(caption, style: style.bodyLarge?.copyWith(color: tokens.mutedText)),
                    const SizedBox(height: AppSpacing.unit),
                    Text(summary, style: style.displaySmall),
                  ],
                ),
                if (visible.isNotEmpty || showEmpty)
                  FilledButton.icon(
                    key: const Key('plugin-cache-clear-all'),
                    onPressed: canClear ? onClearAll : null,
                    style: FilledButton.styleFrom(minimumSize: const Size(0, AppSpacing.minimumTouchTarget)),
                    icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                    label: Text(state.isClearing ? '正在清理…' : '全部清理'),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.regular),
            Text('仅删除网页和临时文件，保留书架及已保存的正文。', style: style.bodyMedium?.copyWith(color: tokens.mutedText)),
            if (state.feedback case final feedback?) ...[const SizedBox(height: AppSpacing.regular), _FeedbackCard(feedback: feedback)],
            const SizedBox(height: AppSpacing.section),
            if (visible.isNotEmpty) ...[
              Text('各数据源用量', style: style.titleLarge),
              for (final entry in visible)
                _SourceUsageRow(
                  key: ValueKey('plugin-cache-${entry.pluginId}'),
                  entry: entry,
                  fraction: complete && total > 0 ? entry.bytes / total : null,
                  onClear: canClear ? () => onClearPlugin(entry) : null,
                ),
            ],
            if (state.entries.isEmpty)
              Text('暂无已安装的数据源。', style: style.bodyLarge)
            else if (empty.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.regular),
              TextButton.icon(
                key: const Key('plugin-cache-show-empty'),
                onPressed: onToggleEmpty,
                icon: Icon(showEmpty ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                label: Text(showEmpty ? '收起空缓存' : '${empty.length} 个数据源暂无缓存'),
              ),
              if (showEmpty)
                for (final entry in empty)
                  _SourceUsageRow(
                    key: ValueKey('plugin-cache-${entry.pluginId}'),
                    entry: entry,
                    onClear: canClear ? () => onClearPlugin(entry) : null,
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SourceUsageRow extends StatelessWidget {
  const _SourceUsageRow({required this.entry, required this.onClear, this.fraction, super.key});
  final PluginCacheEntry entry;
  final VoidCallback? onClear;
  final double? fraction;
  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final style = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: AppSpacing.compact,
                  runSpacing: AppSpacing.unit,
                  children: [
                    Text(entry.displayName, style: style.titleMedium),
                    Text(switch (entry.status) {
                      PluginCacheEntryStatus.scanning => '正在读取缓存用量…',
                      PluginCacheEntryStatus.failed => '暂时无法读取缓存用量',
                      PluginCacheEntryStatus.loaded => entry.bytes == 0 ? '暂无缓存' : formatStorageBytes(entry.bytes),
                    }, style: style.bodyMedium?.copyWith(color: tokens.mutedText)),
                  ],
                ),
                if (fraction != null) ...[
                  const SizedBox(height: AppSpacing.compact),
                  MotionLinearProgressIndicator(
                    value: fraction,
                    minHeight: 5,
                    borderRadius: AppRadii.pill,
                    color: tokens.accent,
                    backgroundColor: tokens.mutedSurface,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.compact),
          if (!entry.isScanning)
            TextButton(key: ValueKey('plugin-cache-clear-${entry.pluginId}'), onPressed: onClear, child: const Text('清理')),
        ],
      ),
    );
  }
}

String sourceCacheFeedbackText(PluginCacheFeedback feedback) {
  final removed = feedback.items.fold<int>(0, (sum, item) => sum + item.bytesBefore - item.bytesRemaining);
  return switch (feedback.kind) {
    PluginCacheFeedbackKind.success => removed > 0 ? '数据源缓存已清理 ${formatStorageBytes(removed)}。' : '数据源缓存已清理完成。',
    PluginCacheFeedbackKind.partialFailure => '部分数据源缓存未能清理，请稍后重试。',
    PluginCacheFeedbackKind.requestFailure => '数据源缓存清理失败，请稍后重试。',
  };
}

class _FeedbackCard extends StatelessWidget {
  const _FeedbackCard({required this.feedback});
  final PluginCacheFeedback feedback;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final success = feedback.kind == PluginCacheFeedbackKind.success;
    final text = sourceCacheFeedbackText(feedback);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.control),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.regular),
          child: Row(
            children: [
              Icon(
                success ? Icons.check_circle_outline : Icons.error_outline,
                size: 20,
                color: success ? tokens.success : tokens.notification,
              ),
              const SizedBox(width: AppSpacing.compact),
              Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
            ],
          ),
        ),
      ),
    );
  }
}
