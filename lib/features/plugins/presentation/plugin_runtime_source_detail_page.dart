/// Source details keep Runtime IO in application ports. TV metadata and commands
/// are separate remote stops; overlays restore focus to their originating page.
/// Standard mode prioritizes browsing and source controls. Technical metadata is disclosed on demand.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'source_management_tv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/byte_size.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';
import 'package:mg_read/shared/presentation/widgets/app_status_panel.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

import 'plugin_content_kind_labels.dart';

part 'plugin_runtime_source_detail_tv.dart';
part 'plugin_runtime_source_detail_actions.dart';

/// 单个数据源的 Runtime 详情页面。
///
/// 职责：
/// - 展示 Runtime 数据源投影及安装大小。
/// - 为 desktop 数据源插件提供目录打开，Windows 额外提供开发目录打包。
///
/// 注意：
/// - 页面不读取项目路径、制品字节或 Runtime 内部协议。
/// - 打包和目录选择均经 application port 与 Runtime Facade 完成。
///
class PluginRuntimeSourceDetailPage extends ConsumerWidget {
  const PluginRuntimeSourceDetailPage({
    required this.pluginId,
    required this.onBackRequested,
    this.onVerificationRequested,
    this.onDiscoverSource,
    this.onSearchSource,
    super.key,
  });

  final String pluginId;
  final VoidCallback onBackRequested;
  final ValueChanged<String>? onVerificationRequested;
  final ValueChanged<String>? onDiscoverSource;
  final ValueChanged<String>? onSearchSource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(pluginRuntimeConnectionProvider);
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              AppSecondaryPageTopBar(
                key: const Key('data-source-detail-top-bar'),
                backButtonKey: const Key('data-source-detail-back'),
                title: '数据源详情',
                onBack: onBackRequested,
              ),
              Expanded(
                child: connection.when(
                  skipLoadingOnReload: true,
                  skipError: connection.hasValue,
                  loading: () => const AppLoadingState(label: '正在加载数据源详情', message: '正在读取数据源信息。'),
                  error: (Object _, StackTrace _) => _DetailFailure(onRetry: () => ref.invalidate(pluginRuntimeConnectionProvider)),
                  data: (PluginRuntimeConnection value) {
                    final source = value.plugins.where((plugin) => plugin.id == pluginId).firstOrNull;
                    if (source == null) {
                      return _DetailFailure(onRetry: () => ref.invalidate(pluginRuntimeConnectionProvider), message: '该数据源已不存在或暂时不可用。');
                    }
                    return _DetailContent(
                      source: source,
                      onVerificationRequested: onVerificationRequested,
                      onDiscoverSource: onDiscoverSource,
                      onSearchSource: onSearchSource,
                      onRemoved: () {
                        if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
                        ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text('已卸载“${source.displayName}”。')));
                        onBackRequested();
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailContent extends ConsumerWidget {
  const _DetailContent({
    required this.source,
    required this.onVerificationRequested,
    required this.onDiscoverSource,
    required this.onSearchSource,
    required this.onRemoved,
  });

  final PluginRuntimePlugin source;
  final VoidCallback onRemoved;
  final ValueChanged<String>? onVerificationRequested;
  final ValueChanged<String>? onDiscoverSource;
  final ValueChanged<String>? onSearchSource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = AppThemeTokens.of(context);
    final isDevelopment = source.status == 'development';
    final isWindows = Platform.isWindows;
    final isDesktop = isWindows || Platform.isMacOS;
    final dataUsage = isDevelopment ? null : ref.watch(pluginRuntimeSourceDataSizeProvider(source.id));
    final archiveUsage = isDevelopment ? null : ref.watch(pluginRuntimeSourceArchiveSizeProvider(source.id));
    final opensArchive =
        dataUsage is AsyncData<PluginInstallationSize> &&
        archiveUsage is AsyncData<PluginInstallationSize> &&
        dataUsage.value.fileCount == 0 &&
        archiveUsage.value.fileCount > 0;
    final opening = ref.watch(pluginRuntimeSourceDirectoryProvider).contains(source.id);
    final packaging = ref.watch(pluginRuntimeDevelopmentPackageProvider).contains(source.id);
    final removing = ref.watch(pluginRuntimeSourceActionProvider).contains(source.id);
    final busy = ref.watch(pluginRuntimeSourceManagementBusyProvider) || opening || packaging;
    final enabledControl = _SourceEnabledControl(source: source, busy: busy);
    final available =
        source.enabled && source.canDiscoverAndSearch && source.activeVersion != null && (isDevelopment || source.status == 'active');
    final address = source.sourceUrl?.trim() ?? '';
    final url = Uri.tryParse(address);
    final canOpenSite =
        url != null && (url.scheme == 'http' || url.scheme == 'https') && url.host.isNotEmpty && !RegExp(r'\s').hasMatch(address);
    void request(ValueChanged<String>? callback) {
      if (!busy && available && !ref.read(pluginRuntimeSourceManagementBusyProvider)) callback?.call(source.id);
    }

    final actions = _DetailActions(
      busy: busy,
      enabledControl: enabledControl,
      isDesktop: isDesktop,
      isDevelopment: isDevelopment,
      isWindows: isWindows,
      opensArchive: opensArchive,
      opening: opening,
      packaging: packaging,
      removing: removing,
      canVerify: !busy && isDesktop && available && onVerificationRequested != null,
      onVerify: () => request(onVerificationRequested),
      onDiscover: onDiscoverSource == null ? null : () => request(onDiscoverSource),
      onSearch: onSearchSource == null ? null : () => request(onSearchSource),
      canBrowse: !busy && available,
      onWebsite: canOpenSite ? () => _openWebsite(context, url) : null,
      onOpenDirectory: () => _openDirectory(context, ref, source, isDevelopment),
      onPackage: () => _packageDevelopmentSource(context, ref, source),
      onRemove: () => _uninstall(context, ref, source),
    );
    if (TvModeScope.isEnabled(context)) {
      return _TvSourceDetail(source: source, dataUsage: dataUsage, archiveUsage: archiveUsage, actions: actions);
    }
    final text = Theme.of(context).textTheme;
    final notice = _sourceNotice(source, opensArchive);
    return SingleChildScrollView(
      key: const Key('data-source-detail-content'),
      padding: EdgeInsets.fromLTRB(
        AppDetailMetrics.horizontalPadding,
        AppSpacing.regular,
        AppDetailMetrics.horizontalPadding,
        AppSpacing.section + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            key: const Key('data-source-detail-card'),
            children: [
              SourceIcon(
                key: const Key('data-source-detail-icon'),
                sourceId: source.id,
                displayName: source.displayName,
                iconUrl: source.iconUrl,
                size: AppSpacing.dataSourceManagementMarkExtent,
                borderRadius: 14,
              ),
              const SizedBox(width: AppSpacing.comfortable),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(source.displayName, key: const Key('data-source-detail-name'), style: text.titleLarge),
                    const SizedBox(height: AppSpacing.unit),
                    Wrap(
                      spacing: AppSpacing.compact,
                      runSpacing: AppSpacing.unit,
                      children: [
                        Text(pluginContentKindsLabel(source.contentKinds), style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
                        if (source.r18) Text('R18', style: text.labelMedium?.copyWith(color: tokens.notification)),
                        if (isDevelopment) Text('开发中 · 即时生效', style: text.bodyMedium?.copyWith(color: tokens.accent)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.regular),
          Text(
            SourceBranding.description(sourceId: source.id, displayName: source.displayName, value: source.description),
            key: const Key('data-source-detail-description'),
            style: text.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.6),
          ),
          const SizedBox(height: AppSpacing.comfortable),
          if (!isDevelopment) enabledControl,
          if (notice != null) ...[
            const SizedBox(height: AppSpacing.compact),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, color: tokens.mutedText, size: 18),
                const SizedBox(width: AppSpacing.compact),
                Expanded(
                  child: Text(notice, style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
                ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.regular),
          actions,
          Divider(height: AppSpacing.regular, color: tokens.divider),
          MotionMaterial(
            color: Colors.transparent,
            child: ExpansionTile(
              key: PageStorageKey('source-metadata-${source.id}'),
              shape: const Border(),
              collapsedShape: const Border(),
              tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
              childrenPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              leading: Icon(Icons.info_outline_rounded, color: tokens.mutedText, size: 22),
              title: Text('数据源信息', key: const Key('data-source-detail-metadata'), style: text.bodyLarge),
              subtitle: Text(
                source.activeVersion == null ? '等待启用新版本' : '版本 ${source.activeVersion}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium?.copyWith(color: tokens.mutedText),
              ),
              children: [
                _DetailMetadataGrid(
                  fields: [
                    _DetailFieldData(label: '版本', value: source.activeVersion ?? '等待激活', wide: true, expandable: true),
                    if (source.pendingVersion != null)
                      _DetailFieldData(label: '待生效版本', value: '${source.pendingVersion}（下次启动生效）', wide: true),
                    _DetailFieldData(label: '来源网址', value: source.sourceUrl ?? '未提供', wide: true),
                    _DetailFieldData(label: '来源方式', value: isDevelopment ? '工作区开发数据源插件' : '已安装数据源插件'),
                    _DetailFieldData(label: '状态', value: source.canDiscoverAndSearch ? _statusLabel(source) : source.sourceStateLabel),
                    _DetailFieldData(label: '标识', value: source.id, wide: true),
                  ],
                ),
                if (!isDevelopment) _InstallationSizeCard(archiveUsage: archiveUsage!, dataUsage: dataUsage!),
              ],
            ),
          ),
          if (!isDevelopment) ...[
            const SizedBox(height: AppSpacing.section),
            _RemoveSourceButton(isRemoving: removing, onPressed: busy ? null : () => _uninstall(context, ref, source)),
          ],
        ],
      ),
    );
  }

  String? _sourceNotice(PluginRuntimePlugin source, bool opensArchive) {
    if (!source.canDiscoverAndSearch) {
      return '${source.sourceStateReason ?? '发现和搜索暂不可用。'} 已缓存的内容仍可查看。可返回管理页检查数据源更新。';
    }
    if (opensArchive || source.status == 'damaged' || source.status == 'quarantined') {
      return '数据源无法正常加载。请返回管理页检查更新，或重新导入安装包。';
    }
    if (source.pendingVersion != null || source.status == 'pending') return '新版本将在下次启动应用时生效。';
    if (source.activeVersion == null) return '还没有可用的版本，请检查数据源更新。';
    return null;
  }

  Future<void> _openWebsite(BuildContext context, Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } on Object {
      // Some platforms throw when a browser is unavailable, others return false.
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('无法打开来源网站，请检查系统浏览器设置。')));
  }

  Future<void> _packageDevelopmentSource(BuildContext context, WidgetRef ref, PluginRuntimePlugin source) async {
    if (ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    try {
      final fileName = await ref.read(pluginRuntimeDevelopmentPackageProvider.notifier).package(pluginId: source.id);
      if (!context.mounted || fileName == null) return;
      ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text('已打包 $fileName。')));
    } on AppError catch (error) {
      if (!context.mounted) return;
      final message = error.code == AppErrorCode.conflict ? '目标目录已有相同版本的数据源插件包，请更换目录或先处理旧文件。' : '数据源插件打包失败，请检查开发项目和目标目录。';
      ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(message)));
    } on Object {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('数据源插件打包失败，请检查开发项目和目标目录。')));
    }
  }

  Future<void> _openDirectory(BuildContext context, WidgetRef ref, PluginRuntimePlugin source, bool isDevelopment) async {
    if (ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    try {
      final kind = await ref.read(pluginRuntimeSourceDirectoryProvider.notifier).open(pluginId: source.id);
      if (!context.mounted) return;
      final message = switch (kind) {
        PluginCodeDirectoryKind.development => '已打开开发项目文件夹。代码变更会在下一次数据源调用时生效。',
        PluginCodeDirectoryKind.installed => '已打开已安装版本文件夹。该副本不会作为开发数据源插件即时生效。',
        PluginCodeDirectoryKind.archive => '已打开原始安装包文件夹。已安装源码目录不存在，需重新安装才能恢复使用。',
      };
      ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(message)));
    } on Object {
      if (!context.mounted) return;
      final message = isDevelopment ? '开发项目文件夹打开失败。' : '已安装版本文件夹打开失败。';
      ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text(message)));
    }
  }

  Future<void> _uninstall(BuildContext context, WidgetRef ref, PluginRuntimePlugin source) async {
    if (source.status == 'development' || ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    final confirmed = await showSourceManagementDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => SourceManagementDialog(
        destructive: true,
        title: const Text('卸载数据源？'),
        content: Text('将卸载“${source.displayName}”并删除它的运行数据、缓存和安装包。书架内容会保留。此操作无法撤销。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('取消')),
          FilledButton(
            key: const Key('data-source-detail-remove-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('确认卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted || ref.read(pluginRuntimeSourceManagementBusyProvider)) return;
    try {
      await ref.read(pluginRuntimeSourceActionProvider.notifier).uninstall(pluginId: source.id);
      onRemoved();
    } on Object {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('数据源卸载失败，请稍后重试。')));
    }
  }
}

class _InstallationSizeCard extends StatelessWidget {
  const _InstallationSizeCard({required this.archiveUsage, required this.dataUsage});

  final AsyncValue<PluginInstallationSize> archiveUsage;
  final AsyncValue<PluginInstallationSize> dataUsage;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final archiveResult = archiveUsage is AsyncData<PluginInstallationSize>
        ? (archiveUsage as AsyncData<PluginInstallationSize>).value
        : null;
    final dataResult = dataUsage is AsyncData<PluginInstallationSize> ? (dataUsage as AsyncData<PluginInstallationSize>).value : null;
    final total = archiveResult == null || dataResult == null ? null : archiveResult.bytes + dataResult.bytes;
    final totalLabel = archiveUsage.hasError || dataUsage.hasError
        ? '统计失败'
        : total == null
        ? '统计中…'
        : formatStorageBytes(total, gigabyteDigits: 2);
    return DecoratedBox(
      key: const Key('data-source-installation-size-card'),
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.control),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.comfortable),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('安装后大小', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: AppSpacing.unit),
            Text('共占用 $totalLabel', style: Theme.of(context).textTheme.bodyMedium),
            _InstallationSizeRow(label: '原始安装包', usage: archiveUsage),
            _InstallationSizeRow(label: '数据文件', usage: dataUsage),
          ],
        ),
      ),
    );
  }
}

class _InstallationSizeRow extends StatelessWidget {
  const _InstallationSizeRow({required this.label, required this.usage});

  final String label;
  final AsyncValue<PluginInstallationSize> usage;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final value = usage.when(
      data: (PluginInstallationSize result) => '${formatStorageBytes(result.bytes, gigabyteDigits: 2)}（${result.fileCount} 个文件）',
      error: (Object _, StackTrace _) => '统计失败',
      loading: () => '统计中…',
    );
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.regular),
      child: Row(
        children: <Widget>[
          Expanded(flex: 2, child: Text(label)),
          const SizedBox(width: AppSpacing.regular),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField({required this.field, required this.width});

  final _DetailFieldData field;
  final double width;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    if (TvModeScope.isEnabled(context)) {
      return SizedBox(
        width: width,
        child: TvFocusable(
          key: field.expandable ? const Key('data-source-detail-version') : null,
          onPressed: () => _showFullValue(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(field.label, style: Theme.of(context).textTheme.titleMedium),
              Text(field.value, maxLines: 3, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      );
    }
    final label = Text(field.label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tokens.mutedText));
    final value = Text(
      field.value,
      maxLines: field.expandable ? 1 : null,
      softWrap: !field.expandable,
      overflow: field.expandable ? TextOverflow.ellipsis : TextOverflow.clip,
      style: Theme.of(context).textTheme.bodyMedium,
    );
    final stacked = width < 280 || MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return MotionMaterial(
      color: Colors.transparent,
      child: Semantics(
        button: field.expandable,
        label: field.expandable ? '${field.label}，点击查看完整内容' : null,
        child: InkWell(
          key: field.expandable ? const Key('data-source-detail-version') : null,
          onTap: field.expandable ? () => _showFullValue(context) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!stacked) ...[SizedBox(width: 80, child: label), const SizedBox(width: AppSpacing.regular)],
                Expanded(
                  child: stacked
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            label,
                            const SizedBox(height: AppSpacing.unit),
                            value,
                          ],
                        )
                      : value,
                ),
                if (field.expandable) ...[
                  const SizedBox(width: AppSpacing.unit),
                  Icon(Icons.open_in_full, size: 14, color: tokens.mutedText),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showFullValue(BuildContext context) => showSourceManagementDialog<void>(
    context: context,
    builder: (BuildContext dialogContext) => SourceManagementDialog(
      title: Text(field.label),
      content: TvModeScope.isEnabled(context)
          ? Text(field.value, key: const Key('data-source-detail-full-version'))
          : SelectableText(field.value, key: const Key('data-source-detail-full-version'), style: Theme.of(context).textTheme.bodyLarge),
      actions: <Widget>[TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('关闭'))],
    ),
  );
}

class _DetailFieldData {
  const _DetailFieldData({required this.label, required this.value, this.wide = false, this.expandable = false});

  final String label;
  final String value;
  final bool wide;
  final bool expandable;
}

class _DetailMetadataGrid extends StatelessWidget {
  const _DetailMetadataGrid({required this.fields});

  final List<_DetailFieldData> fields;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) {
      if (!TvModeScope.isEnabled(context)) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < fields.length; i++) ...[
              if (i > 0) Divider(height: 1, color: AppThemeTokens.of(context).divider),
              _DetailField(field: fields[i], width: constraints.maxWidth),
            ],
          ],
        );
      }
      final double gap = AppSpacing.regular;
      final double halfWidth = (constraints.maxWidth - gap) / 2;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: fields.map((_DetailFieldData field) {
          return _DetailField(field: field, width: field.wide ? constraints.maxWidth : halfWidth);
        }).toList(),
      );
    },
  );
}

class _DetailFailure extends StatelessWidget {
  const _DetailFailure({required this.onRetry, this.message = '数据源详情暂不可用。'});

  final VoidCallback onRetry;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: AppStatusPanel(
        icon: Icons.cloud_off_rounded,
        title: message,
        description: '请重试，或返回管理页查看当前数据源。',
        action: TvModeScope.isEnabled(context)
            ? TvFocusable(onPressed: onRetry, child: const Text('重试'))
            : FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('重试')),
      ),
    ),
  );
}

String _statusLabel(PluginRuntimePlugin source) => switch (source.status) {
  'development' => '开发中（即时生效）',
  'active' => '已启用',
  'disabled' => '已停用',
  'pending' => '等待冷激活',
  'damaged' => '数据源不可用',
  'quarantined' => '已隔离（加载失败）',
  _ => '状态未知',
};

extension on Iterable<PluginRuntimePlugin> {
  PluginRuntimePlugin? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}
