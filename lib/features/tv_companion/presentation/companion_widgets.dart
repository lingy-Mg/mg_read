/// Feature-local surfaces, navigation and connection gates for the TV workspace.
/// Widgets render explicit state and callbacks; they own no discovery or leases.
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

/// The extra row returns labels.length, keeping paging separate from real
/// source, group and episode IDs (including an ID called "__more__").
Future<int?> showCompanionChoices(
  BuildContext context, {
  required String title,
  required List<String> labels,
  int selectedIndex = -1,
  String? moreLabel,
}) => showDialog<int>(
  context: context,
  animationStyle: AppMotion.overlayStyle(context),
  builder: motionOverlayBuilder(context, (context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    void finish([int? index]) {
      if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop(index);
    }

    return MotionDialog(
      insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                    ),
                  ),
                  MotionIconButtonSurface(
                    child: IconButton(tooltip: '关闭', onPressed: finish, icon: const Icon(Icons.close_rounded)),
                  ),
                ],
              ),
            ),
            if (labels.isEmpty && moreLabel == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: Text('暂无可选项', style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
              ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                itemCount: labels.length + (moreLabel == null ? 0 : 1),
                itemBuilder: (context, index) {
                  final more = index == labels.length;
                  final selected = !more && index == selectedIndex;
                  return MotionListTile(
                    autofocus: index == 0,
                    minTileHeight: AppSpacing.minimumTouchTarget,
                    contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular),
                    shape: const RoundedRectangleBorder(borderRadius: AppRadii.control),
                    selected: selected,
                    selectedTileColor: colors.primary.withValues(alpha: .08),
                    title: Text(
                      more ? moreLabel! : labels[index],
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: selected || more ? colors.primary : colors.onSurface,
                        fontWeight: selected ? AppTypography.medium : AppTypography.regular,
                      ),
                    ),
                    trailing: selected
                        ? Icon(Icons.check_rounded, size: 20, color: colors.primary)
                        : more
                        ? Icon(Icons.chevron_right_rounded, size: 20, color: colors.primary)
                        : null,
                    onTap: () => finish(index),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }),
);

class CompanionPanel extends StatelessWidget {
  const CompanionPanel({required this.child, this.tonal = false, this.padding = AppSpacing.comfortable, super.key});
  final Widget child;
  final bool tonal;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MotionMaterial(
      color: tonal ? colors.surfaceContainer : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.card,
        side: tonal ? BorderSide.none : BorderSide(color: colors.outlineVariant.withValues(alpha: .6)),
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
      decoration: BoxDecoration(color: colors.surfaceContainer, borderRadius: AppRadii.card),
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
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        runAlignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppSpacing.unit,
                        children: [
                          Icon(item.$2.$1, size: 18, color: selected == item.$1 ? colors.primary : colors.onSurfaceVariant),
                          Text(
                            item.$2.$2,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: selected == item.$1 ? colors.primary : colors.onSurfaceVariant,
                              fontWeight: selected == item.$1 ? AppTypography.medium : AppTypography.regular,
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
