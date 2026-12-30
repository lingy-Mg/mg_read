/// 本地资料、统计与常用操作。大字号时内容自然增高，操作区按可用宽度换行。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';

class ProfileOverviewCard extends StatelessWidget {
  const ProfileOverviewCard({required this.data, required this.onEdit, required this.actions, this.showLocalProfile = true, super.key});

  final ProfileViewData data;
  final VoidCallback onEdit;
  final List<Widget> actions;
  final bool showLocalProfile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      key: const Key('profile-overview-card'),
      color: Colors.transparent,
      child: Column(
        children: [
          if (showLocalProfile) ...[
            ClipRRect(
              borderRadius: AppRadii.detailCard,
              child: ProfileIdentityHeader(displayName: data.displayName, motto: data.motto, onEdit: onEdit),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
              child: _ProfileStats(data: data, theme: theme, tokens: tokens),
            ),
          ],
          if (actions.isNotEmpty)
            LayoutBuilder(
              builder: (context, constraints) {
                final fits = constraints.maxWidth / actions.length >= MediaQuery.textScalerOf(context).scale(13) * 5 + AppSpacing.page;
                final columns = fits ? actions.length : 1;
                return MotionMaterial(
                  color: tokens.mutedSurface,
                  borderRadius: AppRadii.control,
                  clipBehavior: Clip.antiAlias,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    children: [for (final action in actions) SizedBox(width: constraints.maxWidth / columns, child: action)],
                  ),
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
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onPressed,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: AppThemeTokens.of(context).accent, size: AppSpacing.profileSettingsIconSize),
            const SizedBox(width: AppSpacing.compact),
            Flexible(
              child: Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 资料编辑预览与“我的”共用同一排版；预览不提供第二个编辑入口。
class ProfileIdentityHeader extends StatelessWidget {
  const ProfileIdentityHeader({required this.displayName, required this.motto, this.onEdit, super.key});
  final String displayName, motto;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return ColoredBox(
      color: Color.lerp(tokens.surface, tokens.accentSoft, .5)!,
      child: CustomPaint(
        painter: _ProfileLandscape(tokens.accent),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.comfortable,
            AppSpacing.comfortable,
            onEdit == null ? AppSpacing.comfortable : AppSpacing.compact,
            AppSpacing.comfortable,
          ),
          child: Row(
            children: [
              const _ProfileAvatar(),
              const SizedBox(width: AppSpacing.regular),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppSpacing.compact,
                      runSpacing: AppSpacing.unit,
                      children: [
                        Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                        Container(
                          decoration: BoxDecoration(borderRadius: AppRadii.bookCover, color: tokens.surface.withValues(alpha: .8)),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Text('本地', style: theme.textTheme.bodySmall?.copyWith(color: tokens.accent)),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.unit),
                    Text(
                      motto,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (onEdit != null)
                MotionIconButtonSurface(
                  child: IconButton(
                    tooltip: '编辑资料',
                    onPressed: onEdit,
                    icon: DecoratedBox(
                      decoration: BoxDecoration(color: tokens.surface.withValues(alpha: .86), shape: BoxShape.circle),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.compact),
                        child: Icon(Icons.edit_outlined, color: tokens.accent, size: 18),
                      ),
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

/// 山形与头像呼应。绘制范围固定在右下角，文本换行时不拉伸。
class _ProfileLandscape extends CustomPainter {
  const _ProfileLandscape(this.accent);
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = accent.withValues(alpha: .1);
    canvas.save();
    canvas.translate(size.width, size.height);
    canvas.drawCircle(const Offset(-76, -60), 14, paint);
    canvas.drawPath(
      Path()
        ..moveTo(-246, 0)
        ..quadraticBezierTo(-190, -4, -162, -20)
        ..cubicTo(-126, -41, -129, -16, -92, -36)
        ..cubicTo(-54, -58, -58, -22, 0, -65)
        ..lineTo(0, 0)
        ..close(),
      paint..color = accent.withValues(alpha: .06),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-150, 0)
        ..cubicTo(-92, -28, -87, -4, -51, -25)
        ..quadraticBezierTo(-29, -42, 0, -32)
        ..lineTo(0, 0)
        ..close(),
      paint..color = accent.withValues(alpha: .1),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ProfileLandscape oldDelegate) => accent != oldDelegate.accent;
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
                    Text(stat.value, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.unit),
                    Text(
                      stat.label,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.25),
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
