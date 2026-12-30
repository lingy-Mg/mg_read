/// 数据源管理的操作面板。
///
/// 职责：将安装方式与低频管理操作分层展示，返回选择意图。
/// 注意：面板不执行 IO；调用方在关闭面板后检查生命周期与忙碌状态。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_action_row.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'source_management_tv.dart';

enum DataSourceManagementAction { checkUpdates, verify, diagnostics, logs, cache, help, uninstall }

enum DataSourceImportChoice { node, native, collection, onlineRepository }

bool get supportsNativeSourceImport =>
    !const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME') &&
    !const bool.fromEnvironment('MGREAD_NODE_ONLY') &&
    (Platform.isWindows || Platform.isAndroid);

bool get supportsSourceCollectionImport => !const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME');

Future<DataSourceImportChoice?> showDataSourceImportSheet(BuildContext context, {bool localOnly = false}) =>
    showSourceManagementSheet<DataSourceImportChoice>(
      context: context,
      builder: (context) => !TvModeScope.isEnabled(context)
          ? _LocalSourceChoices(includeOnline: supportsSourceCollectionImport && !localOnly)
          : _ActionSheet(
              title: '添加数据源',
              description: '从在线仓库安装，或选择已有的本地文件。',
              children: [
                if (supportsSourceCollectionImport) ...[
                  const _ActionGroupLabel('在线安装'),
                  _ActionTile(
                    actionKey: const Key('data-source-add-online-repository'),
                    icon: Icons.cloud_download_outlined,
                    title: '在线插件仓库',
                    subtitle: '选择要安装或更新的数据源',
                    onTap: () => Navigator.pop(context, DataSourceImportChoice.onlineRepository),
                  ),
                ],
                const _ActionGroupLabel('本地导入'),
                _ActionTile(
                  actionKey: const Key('data-source-add-node'),
                  icon: Icons.insert_drive_file_outlined,
                  title: const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME') ? '本地安装包（原生）' : '本地安装包（Node）',
                  subtitle: const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME') ? '选择 .mgplugin 文件' : '.mgplugin.js 或 .mgplugin',
                  onTap: () => Navigator.pop(context, DataSourceImportChoice.node),
                ),
                if (supportsNativeSourceImport)
                  _ActionTile(
                    actionKey: const Key('data-source-add-native'),
                    icon: Icons.developer_board_outlined,
                    title: '本地安装包（原生）',
                    subtitle: '.mgplugin 文件',
                    onTap: () => Navigator.pop(context, DataSourceImportChoice.native),
                  ),
                if (supportsSourceCollectionImport)
                  _ActionTile(
                    actionKey: const Key('data-source-add-collection'),
                    icon: Icons.library_add_outlined,
                    title: '导入数据源合集',
                    subtitle: '从 .mgplugins 文件中选择',
                    onTap: () => Navigator.pop(context, DataSourceImportChoice.collection),
                  ),
              ],
            ),
    );

class _LocalSourceChoices extends StatelessWidget {
  const _LocalSourceChoices({required this.includeOnline});
  final bool includeOnline;

  @override
  Widget build(BuildContext context) {
    const nativeOnly = bool.fromEnvironment('MGREAD_NATIVE_RUNTIME');
    Widget choice(String key, IconData icon, String title, String description, DataSourceImportChoice result) => _ActionTile(
      actionKey: Key('data-source-add-$key'),
      icon: icon,
      title: title,
      subtitle: description,
      onTap: () => Navigator.pop(context, result),
    );
    return _ActionSheet(
      title: includeOnline ? '添加数据源' : '本地导入',
      description: '请选择文件对应的安装方式',
      children: [
        if (includeOnline)
          choice('online-repository', Icons.cloud_download_outlined, '在线安装', '浏览在线仓库中的数据源', DataSourceImportChoice.onlineRepository),
        choice(
          'node',
          Icons.insert_drive_file_outlined,
          nativeOnly ? '原生安装包' : '普通安装包',
          nativeOnly ? '.mgplugin' : '.mgplugin.js 或 .mgplugin',
          DataSourceImportChoice.node,
        ),
        if (supportsSourceCollectionImport)
          choice('collection', Icons.library_add_outlined, '数据源合集', '.mgplugins，可多选', DataSourceImportChoice.collection),
        if (supportsNativeSourceImport)
          choice('native', Icons.developer_board_outlined, '原生安装包', '标有「原生」的 .mgplugin', DataSourceImportChoice.native),
        const SizedBox(height: AppSpacing.regular),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular),
          child: Text(
            '请只安装来自可信来源的文件。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class DataSourceManagementSheet extends StatelessWidget {
  const DataSourceManagementSheet({
    required this.canVerify,
    required this.canDiagnose,
    this.canCheckUpdates = false,
    this.canViewLogs = false,
    this.canManageCache = false,
    required this.canUninstall,
    required this.busy,
    super.key,
  });

  final bool canVerify;
  final bool canDiagnose;
  final bool canCheckUpdates;
  final bool canViewLogs;
  final bool canManageCache;
  final bool canUninstall;
  final bool busy;

  @override
  Widget build(BuildContext context) => !TvModeScope.isEnabled(context)
      ? _phoneTools(context)
      : _ActionSheet(
          title: '数据源工具',
          description: busy ? '正在处理数据源，完成后可检测、更新或卸载。' : '检查可用性、排查问题或查看使用帮助。',
          showDescriptionOnPhone: busy,
          children: [
            if (canCheckUpdates || canVerify) const _ActionGroupLabel('更新与检查'),
            if (canCheckUpdates)
              _ActionTile(
                actionKey: const Key('data-source-check-updates'),
                icon: Icons.system_update_alt_rounded,
                title: '检查数据源更新',
                subtitle: '核对新版本后确认安装',
                onTap: busy ? null : () => Navigator.pop(context, DataSourceManagementAction.checkUpdates),
              ),
            if (canVerify)
              _ActionTile(
                actionKey: const Key('data-source-verify-all'),
                icon: Icons.playlist_add_check_rounded,
                title: '检测数据源',
                subtitle: Platform.isWindows || Platform.isMacOS ? '检查已启用的数据源' : '全链路检测需在电脑运行',
                onTap: busy || !(Platform.isWindows || Platform.isMacOS)
                    ? null
                    : () => Navigator.pop(context, DataSourceManagementAction.verify),
              ),
            const _ActionGroupLabel('帮助与排查'),
            if (canDiagnose)
              _ActionTile(
                actionKey: const Key('data-source-runtime-status'),
                icon: Icons.speed_outlined,
                title: '运行诊断',
                subtitle: '查看服务状态与故障信息',
                onTap: () => Navigator.pop(context, DataSourceManagementAction.diagnostics),
              ),
            _ActionTile(
              actionKey: const Key('data-source-management-help'),
              icon: Icons.menu_book_outlined,
              title: '使用帮助',
              subtitle: '了解添加、启停与常见问题',
              onTap: () => Navigator.pop(context, DataSourceManagementAction.help),
            ),
            const Divider(),
            const _ActionGroupLabel('危险操作'),
            _ActionTile(
              actionKey: const Key('data-source-clear-all'),
              icon: Icons.delete_outline_rounded,
              title: '卸载全部数据源',
              subtitle: canUninstall ? '移除已安装的数据源，保留书架内容' : '暂无可卸载的已安装数据源',
              destructive: true,
              onTap: busy || !canUninstall ? null : () => Navigator.pop(context, DataSourceManagementAction.uninstall),
            ),
          ],
        );
  Widget _phoneTools(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    Widget link(String key, IconData icon, String title, DataSourceManagementAction action, {bool enabled = true}) {
      final color = enabled ? tokens.mutedText : theme.disabledColor;
      return MotionListTile(
        key: Key(key),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
        leading: Icon(icon, size: 21, color: color),
        title: Text(title, style: theme.textTheme.bodyLarge?.copyWith(color: enabled ? theme.colorScheme.onSurface : color)),
        trailing: Icon(Icons.chevron_right_rounded, size: 18, color: color),
        enabled: enabled,
        onTap: enabled ? () => Navigator.pop(context, action) : null,
      );
    }

    Widget tool(String key, IconData icon, String title, String caption, DataSourceManagementAction action) {
      return Expanded(
        child: MotionMaterial(
          color: tokens.mutedSurface,
          borderRadius: AppRadii.detailControl,
          child: InkWell(
            key: Key(key),
            borderRadius: AppRadii.detailControl,
            onTap: () => Navigator.pop(context, action),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.regular),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 23, color: tokens.accent),
                  const SizedBox(height: AppSpacing.compact),
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: AppSpacing.unit),
                  Text(caption, style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _ActionSheet(
      title: '数据源工具',
      showDescriptionOnPhone: busy,
      description: '正在处理数据源，完成后可以检测或卸载。',
      children: [
        if (canViewLogs || canDiagnose)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (canViewLogs)
                  tool('data-source-diagnostics', Icons.troubleshoot_rounded, '问题诊断', '查看最近错误', DataSourceManagementAction.logs),
                if (canViewLogs && canDiagnose) const SizedBox(width: AppSpacing.compact),
                if (canDiagnose)
                  tool(
                    'data-source-runtime-status',
                    Icons.monitor_heart_outlined,
                    '运行状态',
                    '查看服务状态',
                    DataSourceManagementAction.diagnostics,
                  ),
              ],
            ),
          ),
        if (canVerify && (Platform.isWindows || Platform.isMacOS))
          link('data-source-verify-all', Icons.fact_check_outlined, '检测数据源', DataSourceManagementAction.verify, enabled: !busy),
        if (canManageCache) link('data-source-cache', Icons.cleaning_services_outlined, '缓存管理', DataSourceManagementAction.cache),
        link('data-source-management-help', Icons.help_outline_rounded, '使用帮助', DataSourceManagementAction.help),
        if (canUninstall) ...[
          Divider(color: tokens.divider, height: AppSpacing.comfortable),
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('data-source-remove-section'),
              tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
              leading: Icon(Icons.remove_circle_outline, size: 21, color: tokens.mutedText),
              title: Text('移除数据源', style: theme.textTheme.bodyLarge),
              children: [
                _ActionTile(
                  actionKey: const Key('data-source-clear-all'),
                  icon: Icons.delete_outline_rounded,
                  title: '卸载全部数据源',
                  subtitle: '会删除运行数据和缓存，保留书架内容',
                  destructive: true,
                  onTap: busy ? null : () => Navigator.pop(context, DataSourceManagementAction.uninstall),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ActionSheet extends StatelessWidget {
  const _ActionSheet({required this.title, required this.description, required this.children, this.showDescriptionOnPhone = false});

  final String title;
  final String description;
  final List<Widget> children;
  final bool showDescriptionOnPhone;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Expanded(
            child: TvSourceWorkspace(
              sidebar: TvSourceScrollBody(
                child: TvSourcePanel(
                  title: MediaQuery.sizeOf(context).width < 800
                      ? (title == '添加数据源' ? '安装' : '维护')
                      : title == '添加数据源'
                      ? '选择安装方式'
                      : '管理与维护',
                  icon: title == '添加数据源' ? Icons.add_to_queue_rounded : Icons.tune_rounded,
                  child: Text(description, style: Theme.of(context).textTheme.bodyLarge),
                ),
              ),
              child: ListView(padding: const EdgeInsets.all(4), children: children),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TvFocusable(
              key: const Key('tv-source-actions-cancel'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
          ),
        ],
      );
    }
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
                  MotionIconButtonSurface(
                    child: IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(),
                      style: IconButton.styleFrom(shape: const CircleBorder()),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: AppSpacing.comfortable),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showDescriptionOnPhone)
                        Text(
                          description,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText),
                        ),
                      ...children,
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.actionKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.destructive = false,
  });

  final Key actionKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      final warning = destructive && onTap != null ? Theme.of(context).colorScheme.error : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TvFocusable(
          key: actionKey,
          autofocus:
              actionKey == const Key('data-source-add-online-repository') ||
              (!supportsSourceCollectionImport && actionKey == const Key('data-source-add-node')) ||
              actionKey == const Key('data-source-check-updates'),
          onPressed: onTap,
          child: Row(
            children: [
              Icon(destructive ? Icons.warning_amber_rounded : icon, color: warning),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(color: warning)),
                    Text(subtitle, style: Theme.of(context).textTheme.bodyLarge),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return AppActionRow(key: actionKey, icon: icon, title: title, description: subtitle, destructive: destructive, onTap: onTap);
  }
}

class _ActionGroupLabel extends StatelessWidget {
  const _ActionGroupLabel(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.regular, bottom: AppSpacing.unit),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText)),
    ),
  );
}
