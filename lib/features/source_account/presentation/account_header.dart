/// 当前来源的账号资料、受控表单入口与网页登录确认。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/widgets/app_action_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_profile_card.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_form_dialog.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import '../application/source_account.dart';
import 'account_navigation.dart';

class SourceAccountHeader extends ConsumerWidget {
  const SourceAccountHeader({this.destinationLabel, super.key});

  /// A signed-out bottom tab can explain which site page prompted login.
  final String? destinationLabel;

  Future<void> _confirm(BuildContext context, WidgetRef ref, SourceAccountState current, {required bool logout}) async {
    final source = current.source;
    final allowed = await _showAccountDialog<bool>(
      context,
      current,
      (context) => MotionAlertDialog(
        scrollable: true,
        title: Text(logout ? '退出${source.displayName}？' : '登录${source.displayName}'),
        content: Text(logout ? '仅在此设备退出，本地书架和阅读进度会保留。' : '请在 ${source.account!.loginUrl!.host} 完成登录。登录后，此数据源可以读取你的个人资料和已授权的站内内容。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(logout ? '退出登录' : '前往网站')),
        ],
      ),
    );
    if (!context.mounted || allowed != true || !identical(ref.read(sourceAccountProvider), current)) return;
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

    void details() => _showAccountDialog<void>(context, account, (_) => _AccountDetails(account));

    Widget menu([VoidCallback? submitForm]) => MotionPopupMenuSurface(
      child: PopupMenuButton<_AccountAction>(
        tooltip: '账号操作',
        popUpAnimationStyle: AppMotion.overlayStyle(context),
        position: PopupMenuPosition.under,
        icon: const Icon(Icons.more_horiz_rounded),
        onSelected: (action) {
          if (!context.mounted || !identical(ref.read(sourceAccountProvider), account)) return;
          switch (action) {
            case _AccountAction.details:
              details();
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
          if (profile != null)
            const PopupMenuItem(value: _AccountAction.details, child: AppMenuLabel(Icons.person_outline_rounded, '账号详情')),
          const PopupMenuItem(value: _AccountAction.refresh, child: AppMenuLabel(Icons.refresh_rounded, '刷新账号')),
          if (!usesForm || submitForm != null) ...[
            const PopupMenuDivider(),
            PopupMenuItem(
              value: _AccountAction.logout,
              child: AppMenuLabel(Icons.logout_rounded, submitForm == null ? '退出登录' : form!.label, destructive: true),
            ),
          ],
        ],
      ),
    );

    Widget? trailing;
    if (account.checkingIdentity) {
      trailing = const SizedBox.square(
        dimension: AppSpacing.minimumTouchTarget,
        child: Center(
          child: SizedBox.square(dimension: 20, child: MotionCircularProgressIndicator(strokeWidth: 2, semanticsLabel: '正在确认登录状态')),
        ),
      );
    } else if (signedIn) {
      trailing = usesForm && form != null
          ? DiscoveryFormDialog(key: ValueKey((source.id, form.id)), pluginId: source.id, component: form, triggerBuilder: menu)
          : menu();
    } else if (!account.waiting && (!usesForm || form != null)) {
      trailing = MotionIconButtonSurface(
        child: IconButton(tooltip: '刷新账号', onPressed: controller.refresh, icon: const Icon(Icons.refresh_rounded)),
      );
    }

    Widget loginButton(String label, VoidCallback open) => FilledButton.icon(
      style: FilledButton.styleFrom(minimumSize: const Size(0, AppSpacing.minimumTouchTarget)),
      onPressed: open,
      icon: const Icon(Icons.login_rounded, size: AppSpacing.profileSettingsIconSize),
      label: Text(label, textAlign: TextAlign.center),
    );

    Widget loginActions() {
      if (account.waiting) {
        return Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.compact,
          children: [
            TextButton(onPressed: account.busy ? null : controller.cancel, child: Text(usesForm ? '稍后刷新' : '取消登录')),
            FilledButton(onPressed: account.busy ? null : controller.refresh, child: const Text('我已完成登录')),
          ],
        );
      }
      if (!usesForm) return loginButton('登录${source.displayName}', () => _confirm(context, ref, account, logout: false));
      if (form == null) return FilledButton.tonal(onPressed: controller.refresh, child: const Text('重试'));
      return DiscoveryFormDialog(
        key: ValueKey((source.id, form.id)),
        pluginId: source.id,
        component: form,
        triggerBuilder: (open) => loginButton(form.label, open),
      );
    }

    return MotionMaterial(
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
          InkWell(
            onTap: signedIn && profile != null && !account.busy ? details : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.comfortable,
                AppSpacing.comfortable,
                AppSpacing.compact,
                AppSpacing.comfortable,
              ),
              child: _IdentityRow(account: account, trailing: trailing, destinationLabel: destinationLabel),
            ),
          ),
          if (!signedIn && (!account.checkingIdentity || account.waiting))
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.comfortable, 0, AppSpacing.comfortable, AppSpacing.comfortable),
              child: loginActions(),
            ),
          for (final entry in account.shortcuts) ...[
            Divider(
              height: 1,
              thickness: AppSpacing.profileStatsDividerThickness,
              indent: AppSpacing.comfortable,
              endIndent: AppSpacing.comfortable,
              color: tokens.divider,
            ),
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
  const _IdentityRow({required this.account, required this.trailing, required this.destinationLabel});
  final SourceAccountState account;
  final Widget? trailing;
  final String? destinationLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final profile = account.signedIn ? account.profile : null;
    final source = account.source.displayName;
    final description = account.signedIn
        ? profile?.subtitle
        : account.message ??
              switch (account) {
                SourceAccountState(waiting: true) => '请在网站中完成登录，返回后可手动确认。',
                SourceAccountState(checkingIdentity: true) => '正在确认登录状态…',
                _ => destinationLabel == null ? '登录后查看个人资料和站内内容' : '登录后查看「$destinationLabel」',
              };
    return Row(
      children: [
        SourceProfileAvatar(url: profile?.avatarUrl, size: AppSpacing.minimumTouchTarget, fallbackColor: tokens.accentSoft),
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
                const SizedBox(height: AppSpacing.unit),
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
        if (trailing != null) ...[const SizedBox(width: AppSpacing.unit), trailing!],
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
    return Semantics(
      button: true,
      child: InkWell(
        key: ValueKey('account-link-${entry.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.compact + AppSpacing.unit / 2),
          child: Row(
            children: [
              Container(
                width: AppSpacing.profileSettingsIconSlot + AppSpacing.compact,
                height: AppSpacing.profileSettingsIconSlot + AppSpacing.compact,
                decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.control),
                child: Icon(accountIcon(entry.icon), size: AppSpacing.profileSettingsIconSize, color: tokens.accent),
              ),
              const SizedBox(width: AppSpacing.profileSettingsIconTextGap),
              Expanded(
                child: Text(entry.label, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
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
      ),
    );
  }
}

/// Both consent and details are valid only for the identity that opened them.
Future<T?> _showAccountDialog<T>(BuildContext context, SourceAccountState account, WidgetBuilder builder) {
  return showDialog<T>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        if (identical(ref.watch(sourceAccountProvider), account)) return builder(context);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
        });
        return const SizedBox.shrink();
      },
    ),
  );
}

class _AccountDetails extends StatelessWidget {
  const _AccountDetails(this.account);
  final SourceAccountState account;

  @override
  Widget build(BuildContext context) {
    final profile = account.profile!;
    final tokens = AppThemeTokens.of(context);
    return MotionAlertDialog(
      title: const Text('账号详情'),
      constraints: const BoxConstraints(maxWidth: 460),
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
            if (profile.details.isNotEmpty) ...[const SizedBox(height: AppSpacing.comfortable), Divider(height: 1, color: tokens.divider)],
            for (final detail in profile.details) ...[
              const SizedBox(height: AppSpacing.regular),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.comfortable,
                  runSpacing: AppSpacing.unit,
                  children: [
                    Text(detail.label, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                    Text(detail.value, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
    );
  }
}
