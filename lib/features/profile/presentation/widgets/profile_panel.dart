/// 资料与设置页共用的分组表面、图标和说明。仅消费主题，焦点和回调由具体行持有。
library;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class ProfilePanel extends StatelessWidget {
  const ProfilePanel({required this.child, this.padding = EdgeInsets.zero, this.selected = false, super.key});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      color: selected ? tokens.accentSoft : tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.detailCard,
        side: BorderSide(color: selected ? tokens.accent : tokens.divider.withValues(alpha: .72)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class ProfileIcon extends StatelessWidget {
  const ProfileIcon(this.icon, {this.extent = 36, super.key});

  final IconData icon;
  final double extent;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return Container(
      width: extent,
      height: extent,
      decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.control),
      child: Icon(icon, color: tokens.accent, size: AppSpacing.profileSettingsIconSize),
    );
  }
}

class ProfileSectionHeading extends StatelessWidget {
  const ProfileSectionHeading({required this.title, this.icon, this.description, super.key});

  final String title;
  final IconData? icon;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    final tokens = AppThemeTokens.of(context);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(title, style: style.titleMedium)),
        if (description case final details?) ...[
          const SizedBox(height: AppSpacing.unit),
          Text(details, style: style.bodyMedium?.copyWith(color: tokens.mutedText)),
        ],
      ],
    );
    if (icon == null) return text;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProfileIcon(icon!),
        const SizedBox(width: AppSpacing.regular),
        Expanded(child: text),
      ],
    );
  }
}

class ProfileNotice extends StatelessWidget {
  const ProfileNotice({required this.icon, required this.message, this.warning = false, super.key});

  final IconData icon;
  final String message;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final color = warning ? Theme.of(context).colorScheme.error : tokens.mutedText;
    return Semantics(
      liveRegion: warning,
      child: Container(
        decoration: BoxDecoration(
          color: warning ? color.withValues(alpha: .08) : tokens.mutedSurface,
          borderRadius: AppRadii.detailControl,
        ),
        padding: const EdgeInsets.all(AppSpacing.regular),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: AppSpacing.compact),
            Expanded(
              child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color)),
            ),
          ],
        ),
      ),
    );
  }
}
