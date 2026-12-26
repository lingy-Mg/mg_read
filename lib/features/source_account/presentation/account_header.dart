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
    final tokens = AppThemeTokens.of(context);
    final profile = account.profile;
    final signedIn = account.signedIn;

    Widget menu([VoidCallback? submitForm]) => PopupMenuButton<_AccountAction>(
      tooltip: '账号操作',
      position: PopupMenuPosition.under,
      icon: const Icon(Icons.more_horiz_rounded),
      onSelected: (action) {
        if (!context.mounted || !identical(ref.read(sourceAccountProvider), account)) return;
        switch (action) {
          case _AccountAction.details:
            showDialog<void>(context: context, builder: (_) => _AccountDetails(account));
          case _AccountAction.refresh:
            controller.refresh();
          case _AccountAction.logout:
            if (submitForm != null) {
              submitForm();
            } else {
              _confirm(context, ref, account, logout: true);
            }
        }
      },
      itemBuilder: (_) => [
        if (profile != null) const PopupMenuItem(value: _AccountAction.details, child: Text('账号详情')),
        const PopupMenuItem(value: _AccountAction.refresh, child: Text('刷新账号')),
        if (!usesForm || submitForm != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(value: _AccountAction.logout, child: Text(submitForm == null ? '退出登录' : form!.label)),
        ],
      ],
    );

    Widget? trailing;
    if (account.busy) {
      trailing = const Padding(
        padding: EdgeInsets.all(AppSpacing.regular),
        child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    } else if (signedIn) {
      trailing = usesForm && form != null
          ? DiscoveryFormDialog(key: ValueKey((source.id, form.id)), pluginId: source.id, component: form, triggerBuilder: menu)
          : menu();
    } else if (!account.waiting) {
      trailing = IconButton(tooltip: '刷新账号', onPressed: controller.refresh, icon: const Icon(Icons.refresh_rounded));
    }

    return Material(
      key: ValueKey('account-${source.id}'),
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.card,
        side: BorderSide(color: tokens.divider.withValues(alpha: .72)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tokens.accentSoft.withValues(alpha: .60), tokens.surface],
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.comfortable,
                AppSpacing.comfortable,
                AppSpacing.compact,
                AppSpacing.comfortable,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _IdentityRow(account: account, trailing: trailing),
                  if (!signedIn && (!account.busy || account.waiting)) ...[
                    const SizedBox(height: AppSpacing.regular),
                    if (usesForm && form != null)
                      DiscoveryFormDialog(key: ValueKey((source.id, form.id)), pluginId: source.id, component: form)
                    else if (account.waiting)
                      Wrap(
                        spacing: AppSpacing.compact,
                        children: [
                          FilledButton(onPressed: account.busy ? null : controller.refresh, child: const Text('我已完成登录')),
                          TextButton(onPressed: account.busy ? null : controller.cancel, child: const Text('取消登录')),
                        ],
                      )
                    else if (!usesForm)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FilledButton.icon(
                          onPressed: () => _confirm(context, ref, account, logout: false),
                          icon: const Icon(Icons.login_rounded),
                          label: Text('登录${source.displayName}'),
                        ),
                      )
                    else
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(onPressed: controller.refresh, child: const Text('重试')),
                      ),
                  ],
                ],
              ),
            ),
          ),
          for (final entry in account.shortcuts) ...[
            Divider(height: 1, indent: AppSpacing.comfortable, endIndent: AppSpacing.comfortable, color: tokens.divider),
            _ShortcutRow(
              entry: entry,
              onTap: account.busy
                  ? null
                  : () {
                      if (!identical(ref.read(sourceAccountProvider), account)) return;
                      openAccountDestination(context, source.id, entry.id);
                    },
            ),
          ],
        ],
      ),
    );
  }
}

enum _AccountAction { details, refresh, logout }

class _IdentityRow extends StatelessWidget {
  const _IdentityRow({required this.account, required this.trailing});
  final SourceAccountState account;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final profile = account.signedIn ? account.profile : null;
    final source = account.source.displayName;
    final description = account.signedIn ? profile?.subtitle : account.message ?? (account.busy ? '正在确认登录状态…' : '登录后即可查看个人资料和站内内容。');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SourceProfileAvatar(url: profile?.avatarUrl, size: 56),
        const SizedBox(width: AppSpacing.regular),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profile?.name ?? source,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (account.signedIn) ...[
                const SizedBox(height: AppSpacing.unit),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.compact,
                  runSpacing: AppSpacing.unit,
                  children: [
                    if (profile != null) Text(source, style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                    DecoratedBox(
                      decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.pill),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: AppSpacing.unit / 2),
                        child: Text(
                          profile?.badge ?? '已登录',
                          style: theme.textTheme.labelSmall?.copyWith(color: tokens.accent, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (description != null && description.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.compact),
                Text(
                  description,
                  maxLines: account.signedIn ? 2 : null,
                  overflow: account.signedIn ? TextOverflow.ellipsis : null,
                  style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText, height: 1.4),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.entry, required this.onTap});
  final AccountShortcut entry;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    return InkWell(
      key: ValueKey('account-link-${entry.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.regular),
        child: Row(
          children: [
            Icon(accountIcon(entry.icon), size: AppSpacing.topBarActionIconSize, color: tokens.accent),
            const SizedBox(width: AppSpacing.regular),
            Expanded(
              child: Text(entry.label, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            ),
            if (entry.count != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 96),
                child: Text(
                  '${entry.count}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
                ),
              ),
            const SizedBox(width: AppSpacing.compact),
            Icon(Icons.chevron_right_rounded, size: AppSpacing.profileChevronSize, color: tokens.mutedText),
          ],
        ),
      ),
    );
  }
}

/// A details dialog must disappear as soon as its source or identity changes.
class _AccountDetails extends ConsumerWidget {
  const _AccountDetails(this.account);
  final SourceAccountState account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!identical(ref.watch(sourceAccountProvider), account)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
      });
      return const SizedBox.shrink();
    }
    final profile = account.profile!;
    final tokens = AppThemeTokens.of(context);
    return AlertDialog(
      title: const Text('账号详情'),
      scrollable: true,
      content: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(profile.name, style: Theme.of(context).textTheme.titleMedium),
            Text(
              [account.source.displayName, profile.badge].whereType<String>().join(' · '),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText),
            ),
            if (profile.subtitle != null) ...[const SizedBox(height: AppSpacing.regular), Text(profile.subtitle!)],
            for (final detail in profile.details) ...[
              const SizedBox(height: AppSpacing.comfortable),
              Text(detail.label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
              const SizedBox(height: AppSpacing.unit),
              Text(detail.value),
            ],
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
    );
  }
}
