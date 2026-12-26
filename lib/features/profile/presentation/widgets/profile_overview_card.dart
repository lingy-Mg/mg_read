/// 本地资料、统计与常用操作。大字号时内容自然增高，操作区按可用宽度换行。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';

class ProfileOverviewCard extends StatelessWidget {
  const ProfileOverviewCard({required this.data, required this.onEdit, required this.actions, this.showIdentity = true, super.key});

  final ProfileViewData data;
  final VoidCallback onEdit;
  final List<Widget> actions;
  final bool showIdentity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      key: const Key('profile-overview-card'),
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.card,
        side: BorderSide(color: tokens.divider.withValues(alpha: .72)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.regular),
            decoration: !showIdentity
                ? null
                : BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [tokens.accentSoft.withValues(alpha: .52), tokens.surface],
                    ),
                  ),
            child: Column(
              children: [
                if (showIdentity) ...[
                  Row(
                    children: [
                      const _ProfileAvatar(),
                      const SizedBox(width: AppSpacing.regular),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _ProfileName(data: data, theme: theme, tokens: tokens),
                            const SizedBox(height: AppSpacing.unit),
                            Text(
                              data.motto,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.compact),
                      MotionIconButtonSurface(
                        child: IconButton(tooltip: '编辑资料', onPressed: onEdit, icon: const Icon(Icons.edit_outlined, size: 20)),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.regular),
                ],
                _ProfileStats(data: data, theme: theme, tokens: tokens),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.divider),
          if (actions.isNotEmpty)
            LayoutBuilder(
              builder: (context, constraints) {
                final fits = constraints.maxWidth / actions.length >= MediaQuery.textScalerOf(context).scale(13) * 5 + AppSpacing.regular;
                final columns = fits ? actions.length : 1;
                return Wrap(
                  alignment: WrapAlignment.center,
                  children: [for (final action in actions) SizedBox(width: constraints.maxWidth / columns, child: action)],
                );
              },
            ),
        ],
      ),
    );
  }
}

class ProfileQuickAction extends StatelessWidget {
  const ProfileQuickAction({required this.icon, required this.label, required this.onPressed, super.key});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onPressed,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.compact),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: AppThemeTokens.of(context).accent, size: AppSpacing.topBarActionIconSize),
          const SizedBox(height: AppSpacing.unit),
          Text(
            label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    ),
  );
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '本地资料头像',
      image: true,
      child: ExcludeSemantics(
        child: ClipOval(
          child: Image.asset(
            'assets/profile/profile-traveler-avatar.webp',
            width: AppSpacing.profileAvatarSize,
            height: AppSpacing.profileAvatarSize,
            fit: BoxFit.cover,
            cacheWidth: 120,
            cacheHeight: 120,
            filterQuality: FilterQuality.medium,
            semanticLabel: '本地资料头像',
            errorBuilder: (BuildContext context, Object error, StackTrace? stackTrace) {
              return ColoredBox(color: AppThemeTokens.of(context).mutedSurface);
            },
          ),
        ),
      ),
    );
  }
}

class _ProfileName extends StatelessWidget {
  const _ProfileName({required this.data, required this.theme, required this.tokens});

  final ProfileViewData data;
  final ThemeData theme;
  final AppThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(
          child: Text(
            data.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.05, letterSpacing: -0.2),
          ),
        ),
        const SizedBox(width: AppSpacing.compact),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: AppRadii.pill,
            gradient: LinearGradient(colors: <Color>[tokens.accent.withValues(alpha: 0.78), tokens.warning]),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit + 1, vertical: AppSpacing.unit / 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.workspace_premium_rounded, size: 10, color: Theme.of(context).colorScheme.onPrimary),
                const SizedBox(width: 2),
                Text(
                  'VIP',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onPrimary,
                    fontWeight: FontWeight.w600,
                    height: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ProfileStats extends StatelessWidget {
  const _ProfileStats({required this.data, required this.theme, required this.tokens});

  final ProfileViewData data;
  final ThemeData theme;
  final AppThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: List<Widget>.generate(data.stats.length, (int index) {
        final ProfileStatViewData stat = data.stats[index];
        return Expanded(
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      stat.label,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, fontWeight: FontWeight.w400, height: 1.1),
                    ),
                    const SizedBox(height: AppSpacing.unit),
                    Text(
                      stat.value,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500, height: 1.1),
                    ),
                  ],
                ),
              ),
              if (index < data.stats.length - 1)
                SizedBox(
                  height: AppSpacing.profileStatsDividerHeight,
                  child: VerticalDivider(
                    width: 1,
                    thickness: AppSpacing.profileStatsDividerThickness,
                    color: tokens.divider.withValues(alpha: 0.62),
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }
}
