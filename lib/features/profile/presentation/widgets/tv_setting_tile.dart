/// 单一焦点的遥控器设置行。选项、开关和页面链接各有明确的末尾标识，
/// 保存中的行可以保留焦点，是否接受下一次提交由持有异步状态的调用方决定。
library;

import 'package:flutter/material.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

class TvSettingTile extends StatelessWidget {
  const TvSettingTile({
    required this.title,
    required this.onPressed,
    this.icon,
    this.description,
    this.selected,
    this.toggle = false,
    super.key,
  }) : assert(!toggle || selected != null);

  final String title;
  final String? description;
  final IconData? icon;
  final bool? selected;
  final bool toggle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    final active = selected == true;
    final layout = TvLayout.of(context);
    final gap = AppSpacing.regular * layout.insetFactor;
    return TvFocusable(
      selected: active,
      onPressed: onPressed,
      padding: EdgeInsets.symmetric(horizontal: AppSpacing.comfortable * layout.insetFactor, vertical: gap),
      child: Row(
        children: [
          if (icon != null) ...[ProfileIcon(icon!, extent: 36 * layout.insetFactor), SizedBox(width: gap)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (description != null) ...[
                  const SizedBox(height: AppSpacing.unit),
                  Text(description!, style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
                ],
              ],
            ),
          ),
          SizedBox(width: gap),
          if (toggle)
            Icon(
              active ? Icons.toggle_on_rounded : Icons.toggle_off_outlined,
              semanticLabel: active ? '已开启' : '已关闭',
              color: active ? tokens.accent : tokens.mutedText,
              size: 36 - 6 * layout.compactness,
            )
          else if (selected != null)
            Icon(active ? Icons.check_circle : Icons.radio_button_unchecked, color: active ? tokens.accent : tokens.mutedText)
          else
            Icon(Icons.chevron_right_rounded, color: tokens.mutedText),
        ],
      ),
    );
  }
}
