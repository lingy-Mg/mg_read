/// 当前来源的账号资料、受控表单入口与网页登录确认。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_profile_card.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_form_dialog.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import '../application/source_account.dart';
import 'account_navigation.dart';

class SourceAccountHeader extends ConsumerWidget {
  const SourceAccountHeader({super.key});

  Future<void> _confirm(BuildContext context, WidgetRef ref, SourceAccountState current, {required bool logout}) async {
    final source = current.source;
    final allowed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(logout ? '退出${source.displayName}？' : '登录${source.displayName}'),
        content: Text(
          logout ? '此设备将不再使用该账号。已加入本地书架的作品和阅读进度会保留。' : '即将打开 ${source.account!.loginUrl!.host}。请在网站内完成登录和验证。登录后，此数据源可以读取你的个人资料和网站书架。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(logout ? '退出登录' : '前往网站')),
        ],
      ),
    );
    if (!context.mounted || allowed != true || !identical(ref.read(sourceAccountProvider)?.source, source)) return;
    final controller = ref.read(sourceAccountProvider.notifier);
    if (logout) {
      await controller.logout();
    } else {
      await controller.login();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(sourceAccountProvider);
    if (account == null) return const SizedBox.shrink();
    final controller = ref.read(sourceAccountProvider.notifier);
    final source = account.source;
    final usesForm = source.account!.usesForm;
    final form = account.components.whereType<PluginDiscoveryFormDialogComponent>().firstOrNull;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Column(
      key: ValueKey('account-${source.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.account_circle_outlined, color: tokens.accent),
            const SizedBox(width: AppSpacing.compact),
            Expanded(
              child: Text(source.displayName, style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (account.busy)
              const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            else if (!account.waiting)
              IconButton(tooltip: '刷新账号', onPressed: controller.refresh, icon: const Icon(Icons.refresh_rounded)),
            if (account.signedIn && !usesForm)
              TextButton(onPressed: account.busy ? null : () => _confirm(context, ref, account, logout: true), child: const Text('退出登录')),
          ],
        ),
        if (account.signedIn && account.profile != null) DiscoveryProfileCard(profile: account.profile!),
        if (usesForm && !account.busy && form != null)
          DiscoveryFormDialog(key: ValueKey((source.id, form.id)), pluginId: source.id, component: form),
        if (usesForm && account.message != null) Text(account.message!),
        if (!usesForm && !account.signedIn) ...[
          const SizedBox(height: AppSpacing.compact),
          Text(
            account.message ?? (account.busy ? '正在确认登录状态…' : '登录后即可查看个人资料和网站书架。'),
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
          ),
          const SizedBox(height: AppSpacing.comfortable),
          if (account.waiting)
            Wrap(
              spacing: AppSpacing.compact,
              children: [
                FilledButton(onPressed: account.busy ? null : controller.refresh, child: const Text('我已完成登录')),
                TextButton(onPressed: account.busy ? null : controller.cancel, child: const Text('取消登录')),
              ],
            )
          else if (!account.busy)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: () => _confirm(context, ref, account, logout: false),
                icon: const Icon(Icons.login_rounded),
                label: Text('登录${source.displayName}'),
              ),
            ),
        ],
        if (account.signedIn)
          for (final entry in account.destinations)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(accountIcon(entry.icon), color: tokens.accent),
              title: Text(account.links.where((link) => link.target == entry.target).firstOrNull?.title ?? entry.label),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openAccountDestination(context, source.id, entry.id),
            ),
      ],
    );
  }
}
