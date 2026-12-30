/// Runtime status projection for both source engines. Native cards show
/// measured process RSS; V8-only counters remain specific to the Node backend.
/// TV makes each value and source row a remote-readable scroll stop.
library;

import 'dart:io' show Platform;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'source_management_tv.dart';

/// A small, expandable Flutter-native status page for the source Runtime.
///
/// The page intentionally uses ordinary Flutter widgets rather than a web
/// template engine. New Runtime fields can be added as typed sections without
/// introducing a second UI stack.
class PluginRuntimeHealthPage extends ConsumerWidget {
  const PluginRuntimeHealthPage({required this.onBackRequested, this.onSourceVerificationRequested, super.key});

  final VoidCallback onBackRequested;
  final VoidCallback? onSourceVerificationRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(pluginRuntimeStatusProvider);
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              AppSecondaryPageTopBar(
                headerKey: const Key('runtime-health-top-bar'),
                backButtonKey: const Key('runtime-health-back'),
                title: '运行状态',
                onBack: onBackRequested,
                actions: <Widget>[
                  AppSecondaryPageIconButton(
                    key: const Key('runtime-health-refresh'),
                    label: '刷新状态',
                    icon: Icons.refresh_rounded,
                    onPressed: () => ref.invalidate(pluginRuntimeStatusProvider),
                  ),
                ],
              ),
              Expanded(
                child: status.when(
                  loading: () => const AppLoadingState(label: '正在读取运行状态', message: '正在读取运行状态', progressKey: Key('runtime-health-loading')),
                  error: (Object _, StackTrace _) => _RuntimeHealthFailure(onRetry: () => ref.invalidate(pluginRuntimeStatusProvider)),
                  data: (PluginRuntimeStatus value) => _RuntimeHealthContent(status: value, onCheck: onSourceVerificationRequested),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RuntimeHealthFailure extends StatelessWidget {
  const _RuntimeHealthFailure({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.section),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.monitor_heart_outlined, size: 36, color: tokens.mutedText),
            const SizedBox(height: AppSpacing.comfortable),
            Text('暂时无法读取运行状态', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.compact),
            Text(
              '数据源引擎可能还在启动，请稍后重试。',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
            ),
            const SizedBox(height: AppSpacing.comfortable),
            FilledButton.tonalIcon(
              key: const Key('runtime-health-retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重新检查'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RuntimeHealthContent extends StatelessWidget {
  const _RuntimeHealthContent({required this.status, this.onCheck});

  final PluginRuntimeStatus status;
  final VoidCallback? onCheck;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return TvSourceSections(
        key: const Key('runtime-health-content'),
        sections: [
          TvSourceSection(
            id: 'health',
            title: '运行状态',
            icon: Icons.monitor_heart_outlined,
            children: [
              _RuntimeSummaryCard(status: status),
              if (status.nativeStatus case final native?) _RuntimeSummaryCard(status: native),
            ],
          ),
          TvSourceSection(
            id: 'memory',
            title: '内存占用',
            icon: Icons.data_usage_rounded,
            children: [
              _RuntimeMemoryCard(memory: status.memory, runtimeKind: status.runtimeKind),
              if (status.nativeStatus case final native?) _RuntimeMemoryCard(memory: native.memory, runtimeKind: native.runtimeKind),
            ],
          ),
          TvSourceSection(
            id: 'plugins',
            title: '数据源状态',
            icon: Icons.extension_outlined,
            children: [_RuntimePluginsCard(plugins: status.plugins)],
          ),
        ],
      );
    }
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    final healthy = status.isHealthy && (status.nativeStatus?.isHealthy ?? true);
    final hasEnabled = status.plugins.any((plugin) => plugin.enabled);
    final canCheck = healthy && hasEnabled && onCheck != null && (Platform.isWindows || Platform.isMacOS);
    final tone = healthy ? tokens.success : tokens.warning;
    return ListView(
      key: const Key('runtime-health-content'),
      padding: const EdgeInsets.fromLTRB(
        AppDetailMetrics.horizontalPadding,
        AppSpacing.regular,
        AppDetailMetrics.horizontalPadding,
        AppSpacing.comfortable,
      ),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(AppSpacing.comfortable),
          decoration: BoxDecoration(color: tone.withValues(alpha: .07), borderRadius: AppRadii.detailCard),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(healthy ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded, color: tone, size: 26),
              const SizedBox(width: AppSpacing.regular),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(healthy ? '数据源引擎运行正常' : '数据源引擎运行异常', style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.unit),
                    Text(
                      !healthy
                          ? '请稍后刷新状态。若仍有异常，请重新启动应用再试。'
                          : !hasEnabled
                          ? '还没有启用的数据源。请到数据源管理中添加或启用。'
                          : canCheck
                          ? '如果搜索或加载仍然失败，可通过自检确认网站能否访问。'
                          : '如果搜索或加载仍然失败，请检查网络，或换一个数据源再试。',
                      style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.5),
                    ),
                    if (canCheck) ...[
                      const SizedBox(height: AppSpacing.regular),
                      FilledButton.tonalIcon(
                        onPressed: onCheck,
                        icon: const Icon(Icons.troubleshoot_rounded, size: 18),
                        label: const Text('数据源自检'),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.comfortable),
        _RuntimePluginsCard(plugins: status.plugins),
        const SizedBox(height: AppSpacing.comfortable),
        MotionMaterial(
          color: tokens.surface,
          borderRadius: AppRadii.detailCard,
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            key: const PageStorageKey('runtime-health-technical'),
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Icon(Icons.memory_rounded, color: tokens.mutedText),
            title: Text('技术信息', style: theme.textTheme.titleSmall),
            subtitle: Text('引擎版本、运行时长与内存占用', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
            children: [
              _RuntimeSummaryCard(status: status),
              _RuntimeMemoryCard(memory: status.memory, runtimeKind: status.runtimeKind),
              if (status.nativeStatus case final native?) ...<Widget>[
                _RuntimeSummaryCard(status: native),
                _RuntimeMemoryCard(memory: native.memory, runtimeKind: native.runtimeKind),
              ],
            ],
          ),
        ),
        SizedBox(height: MediaQuery.viewPaddingOf(context).bottom),
      ],
    );
  }
}

class _RuntimeSummaryCard extends StatelessWidget {
  const _RuntimeSummaryCard({required this.status});

  final PluginRuntimeStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return _StatusCard(
      cardKey: Key(status.runtimeKind == 'native-rust' ? 'runtime-health-native-summary-card' : 'runtime-health-summary-card'),
      title: status.runtimeKind == 'native-rust'
          ? 'Rust 原生数据源引擎'
          : status.runtimeKind == 'android-javet'
          ? 'Node/V8（Android 内嵌）'
          : status.runtimeKind == 'desktop-bun'
          ? 'Bun Runtime'
          : 'Node.js Runtime',
      icon: Icons.memory_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                status.isHealthy ? Icons.check_circle_rounded : Icons.error_rounded,
                color: status.isHealthy ? tokens.success : tokens.warning,
                size: 18,
              ),
              const SizedBox(width: AppSpacing.unit),
              Text(
                status.isHealthy ? '运行正常' : '运行异常',
                key: const Key('runtime-health-state'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.regular),
          if (status.runtimeKind == 'desktop-bun')
            _StatusValue(label: 'Bun', value: status.bunVersion ?? '未知')
          else if (status.runtimeKind != 'native-rust')
            _StatusValue(label: status.runtimeKind == 'android-javet' ? 'Node/V8' : 'Node.js', value: status.nodeVersion),
          _StatusValue(label: 'Runtime', value: status.runtimeVersion),
          _StatusValue(label: '运行时长', value: _formatDuration(status.uptime)),
          _StatusValue(label: '平台', value: '${status.platform} · ${status.arch}'),
        ],
      ),
    );
  }
}

class _RuntimeMemoryCard extends StatelessWidget {
  const _RuntimeMemoryCard({required this.memory, required this.runtimeKind});

  final PluginRuntimeMemory memory;
  final String runtimeKind;

  @override
  Widget build(BuildContext context) {
    return _StatusCard(
      cardKey: Key(runtimeKind == 'native-rust' ? 'runtime-health-native-memory-card' : 'runtime-health-memory-card'),
      title: '内存占用',
      icon: Icons.data_usage_rounded,
      child: Column(
        children: <Widget>[
          _StatusValue(
            label: runtimeKind == 'android-javet' ? '宿主进程 RSS' : '进程占用 RSS',
            value: formatStorageBytes(memory.rss, gigabyteDigits: 2),
          ),
          if (runtimeKind != 'native-rust') ...<Widget>[
            _StatusValue(
              label: runtimeKind == 'desktop-bun' ? 'JS 堆已用 / 总量' : 'V8 堆已用 / 总量',
              value:
                  '${formatStorageBytes(memory.heapUsed, gigabyteDigits: 2)} / ${formatStorageBytes(memory.heapTotal, gigabyteDigits: 2)}',
            ),
            _StatusValue(label: '外部内存', value: formatStorageBytes(memory.external, gigabyteDigits: 2)),
            _StatusValue(label: 'ArrayBuffer', value: formatStorageBytes(memory.arrayBuffers, gigabyteDigits: 2)),
          ],
        ],
      ),
    );
  }
}

class _RuntimePluginsCard extends StatelessWidget {
  const _RuntimePluginsCard({required this.plugins});

  final List<PluginRuntimePlugin> plugins;

  @override
  Widget build(BuildContext context) {
    final enabled = plugins.where((PluginRuntimePlugin plugin) => plugin.enabled).length;
    return _StatusCard(
      cardKey: const Key('runtime-health-plugins-card'),
      title: '数据源状态',
      icon: Icons.dns_outlined,
      trailing: Text(
        '$enabled/${plugins.length} 已启用',
        key: const Key('runtime-health-plugin-count'),
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppThemeTokens.of(context).mutedText),
      ),
      child: plugins.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.compact),
              child: Text('还没有安装数据源'),
            )
          : Column(
              children: List<Widget>.generate(plugins.length, (int index) {
                final plugin = plugins[index];
                return Column(
                  children: <Widget>[
                    SourceManagementInfo(child: _RuntimePluginRow(plugin: plugin)),
                    if (index < plugins.length - 1)
                      Divider(indent: 42, height: 1, thickness: .5, color: AppThemeTokens.of(context).divider),
                  ],
                );
              }),
            ),
    );
  }
}

class _RuntimePluginRow extends StatelessWidget {
  const _RuntimePluginRow({required this.plugin});

  final PluginRuntimePlugin plugin;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final status = switch (plugin.status) {
      'damaged' => '不可用',
      'quarantined' => '已隔离',
      'pending' => '待激活',
      'disabled' => '已停用',
      _ when !plugin.enabled => '未启用',
      _ when !plugin.canDiscoverAndSearch => plugin.sourceStateLabel,
      'development' => '开发中',
      'active' => '已启用',
      _ => '状态未知',
    };
    final ready = plugin.enabled && plugin.canDiscoverAndSearch && const {'active', 'development'}.contains(plugin.status);
    final inactive = !plugin.enabled || plugin.status == 'disabled';
    final tone = inactive
        ? tokens.mutedText
        : ready
        ? tokens.success
        : tokens.warning;
    return Padding(
      key: ValueKey<String>('runtime-health-plugin-${plugin.id}'),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: tone.withValues(alpha: .09), borderRadius: AppRadii.control),
            child: Icon(
              inactive
                  ? Icons.pause_rounded
                  : ready
                  ? Icons.check_rounded
                  : Icons.priority_high_rounded,
              color: tone,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.compact),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(plugin.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: AppSpacing.unit / 2),
                Text(
                  plugin.activeVersion == null ? '暂无启用版本' : '版本 ${plugin.activeVersion}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.compact),
          Text(status, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: ready ? tokens.mutedText : tone)),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.cardKey, required this.title, required this.icon, required this.child, this.trailing});

  final Key cardKey;
  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      key: cardKey,
      decoration: BoxDecoration(color: tokens.surface, borderRadius: AppRadii.profileList),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.comfortable),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(icon, color: tokens.mutedText, size: 20),
                const SizedBox(width: AppSpacing.compact),
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                ?trailing,
              ],
            ),
            const SizedBox(height: AppSpacing.compact),
            child,
          ],
        ),
      ),
    );
  }
}

class _StatusValue extends StatelessWidget {
  const _StatusValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return SourceManagementInfo(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.unit),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(label, style: TextStyle(color: tokens.mutedText)),
            ),
            Flexible(
              child: Text(value, textAlign: TextAlign.end, style: Theme.of(context).textTheme.bodyMedium),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);
  if (hours > 0) return '$hours小时 $minutes分';
  if (minutes > 0) return '$minutes分 $seconds秒';
  return '$seconds秒';
}
