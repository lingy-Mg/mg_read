/// 二级页面和工具面板的操作行。保留调用方的可用性、语义和确认流程。
library;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class AppActionRow extends StatelessWidget {
  const AppActionRow({required this.icon, required this.title, required this.onTap, this.description, this.destructive = false, super.key});

  final IconData icon;
  final String title;
  final String? description;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ink = onTap == null
        ? theme.disabledColor
        : destructive
        ? colors.error
        : colors.primary;
    return MotionListTile(
      enabled: onTap != null,
      onTap: onTap,
      minTileHeight: description == null ? 56 : 64,
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular),
      horizontalTitleGap: AppSpacing.regular,
      minVerticalPadding: AppSpacing.compact,
      leading: DecoratedBox(
        decoration: BoxDecoration(color: ink.withValues(alpha: .10), borderRadius: AppRadii.control),
        child: SizedBox.square(dimension: 36, child: Icon(icon, color: ink, size: 20)),
      ),
      title: Text(
        title,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: theme.textTheme.labelLarge?.fontWeight,
          color: destructive || onTap == null ? ink : colors.onSurface,
        ),
      ),
      subtitle: description == null
          ? null
          : Text(description!, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
      trailing: destructive || onTap == null ? null : Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant, size: 18),
    );
  }
}

/// 锚点菜单的紧凑图文标签，禁用状态由外层菜单传入。
class AppMenuLabel extends StatelessWidget {
  const AppMenuLabel(this.icon, this.label, {this.destructive = false, this.enabled = true, super.key});
  final IconData icon;
  final String label;
  final bool destructive;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = !enabled
        ? theme.disabledColor
        : destructive
        ? theme.colorScheme.error
        : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: foreground ?? theme.colorScheme.primary),
        const SizedBox(width: AppSpacing.regular),
        Flexible(
          child: Text(label, style: theme.textTheme.bodyLarge?.copyWith(color: foreground ?? theme.colorScheme.onSurface)),
        ),
      ],
    );
  }
}
