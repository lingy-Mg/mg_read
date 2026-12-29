/// Feature-local surfaces, navigation and connection gates for the TV workspace.
/// Widgets render explicit state and callbacks; they own no discovery or leases.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

class CompanionPanel extends StatelessWidget {
  const CompanionPanel({required this.child, this.tonal = false, this.padding = AppSpacing.comfortable, super.key});
  final Widget child;
  final bool tonal;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MotionMaterial(
      color: tonal ? colors.primaryContainer.withValues(alpha: .35) : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.card,
        side: BorderSide(color: tonal ? colors.primary.withValues(alpha: .18) : colors.outlineVariant.withValues(alpha: .6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    );
  }
}

class CompanionStatusBadge extends StatelessWidget {
  const CompanionStatusBadge({required this.label, this.active = false, super.key});
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = active ? colors.primary : colors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: AppRadii.pill),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Icon(Icons.circle, size: 6, color: color),
            ),
            TextSpan(text: '  $label'),
          ],
        ),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}

class CompanionPageTabs extends StatelessWidget {
  const CompanionPageTabs({required this.selected, required this.onChanged, super.key});
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.unit),
      decoration: BoxDecoration(color: colors.surfaceContainerLow, borderRadius: AppRadii.card),
      child: Row(
        children: [
          for (final item in const [
            (Icons.tv_rounded, '设备'),
            (Icons.settings_remote_outlined, '遥控'),
            (Icons.video_library_outlined, 'TV 找片'),
          ].indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: selected == item.$1,
                child: MotionMaterial(
                  color: selected == item.$1 ? colors.surface : Colors.transparent,
                  borderRadius: AppRadii.control,
                  child: InkWell(
                    key: Key('companion-tab-${item.$1}'),
                    borderRadius: AppRadii.control,
                    onTap: () => onChanged(item.$1),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular, horizontal: AppSpacing.unit),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(item.$2.$1, size: 22, color: selected == item.$1 ? colors.primary : colors.onSurfaceVariant),
                          const SizedBox(height: AppSpacing.unit),
                          Text(
                            item.$2.$2,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: selected == item.$1 ? colors.primary : colors.onSurfaceVariant,
                              fontWeight: selected == item.$1 ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class CompanionTools extends StatelessWidget {
  const CompanionTools({required this.onHistory, required this.onSync, super.key});
  final VoidCallback onHistory;
  final VoidCallback? onSync;

  Widget _tool(BuildContext context, Key key, IconData icon, String title, String subtitle, VoidCallback? onPressed) {
    if (TvModeScope.isEnabled(context)) {
      return TvFocusable(
        key: key,
        onPressed: onPressed,
        child: Row(
          children: [
            Icon(icon),
            const SizedBox(width: AppSpacing.regular),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      );
    }
    return MotionListTile(
      key: key,
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.unit),
      shape: const RoundedRectangleBorder(borderRadius: AppRadii.card),
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) => CompanionPanel(
    padding: 0,
    child: Column(
      children: [
        _tool(context, const Key('companion-history'), Icons.history_rounded, '观看记录', '查看本机与 TV 的观看进度', onHistory),
        const Divider(height: 1, indent: AppSpacing.comfortable, endIndent: AppSpacing.comfortable),
        _tool(context, const Key('companion-sync'), Icons.sync_rounded, '设备同步与来源传输', '管理设备，向 TV 传输数据源', onSync),
      ],
    ),
  );
}
