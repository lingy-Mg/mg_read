/// 运行时的当前选择与可用性由平台持有。TV 在写入期间保留原焦点，
/// 平台页的忙碌保护会丢弃重复确认，无法使用的后端不参与遍历。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';

/// The first remote confirmation defers restarting. Switching requires an explicit move.
Future<bool?> showRuntimeRestartPrompt(BuildContext context, String message) => showDialog<bool>(
  context: context,
  animationStyle: AppMotion.overlayStyle(context),
  builder: motionOverlayBuilder(context, (context) {
    return TvFocusRegion(
      child: MotionAlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(AppSpacing.comfortable),
        title: const Text('重启后生效'),
        content: Text(message),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('稍后重启')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('立即重启')),
        ],
      ),
    );
  }),
);

class RuntimeBackendOption extends StatelessWidget {
  const RuntimeBackendOption({
    required this.actionKey,
    required this.title,
    required this.description,
    required this.selected,
    required this.supported,
    required this.busy,
    required this.onSelected,
    super.key,
  });

  final Key actionKey;
  final String title;
  final String description;
  final bool selected;
  final bool supported;
  final bool busy;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return TvSettingTile(
        key: actionKey,
        title: title,
        description: description,
        selected: selected,
        onPressed: supported ? onSelected : null,
      );
    }
    final tokens = AppThemeTokens.of(context);
    final style = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.compact),
      child: ProfilePanel(
        selected: selected,
        child: MotionListTile(
          key: actionKey,
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.unit),
          title: Text(title, style: style.titleMedium),
          subtitle: Text(description, style: style.bodyMedium?.copyWith(color: tokens.mutedText)),
          selected: selected,
          trailing: Icon(
            selected ? Icons.check_rounded : Icons.radio_button_unchecked_rounded,
            color: selected ? tokens.accent : tokens.mutedText,
          ),
          enabled: !busy && supported,
          onTap: onSelected,
        ),
      ),
    );
  }
}
