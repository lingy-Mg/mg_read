/// “主题与外观 / 显示模式”中的 TV 模式开关，复用根组件的状态与持久化回调。
/// 本组件不持有设置副本、不执行 IO；切换后由 ProfilePage 展示对应界面。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

class ProfileTvModeCard extends StatelessWidget {
  const ProfileTvModeCard({super.key});

  @override
  Widget build(BuildContext context) {
    final mode = TvModeScope.maybeOf(context);
    if (mode != null && mode.enabled) {
      return TvSettingTile(
        key: const Key('profile-tv-mode'),
        title: '切换到普通模式',
        icon: Icons.exit_to_app_rounded,
        description: '恢复普通布局和已保存的界面明暗设置',
        onPressed: () => mode.onChanged(false),
      );
    }
    final tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.profileList,
        side: BorderSide(color: tokens.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: MotionSwitchListTile.adaptive(
        key: const Key('profile-tv-mode'),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.comfortable, vertical: AppSpacing.compact),
        secondary: Icon(Icons.tv_rounded, color: tokens.accent),
        title: Text('TV 模式', style: Theme.of(context).textTheme.titleMedium),
        subtitle: const Text('大屏界面 · 遥控器操作'),
        value: mode?.enabled ?? false,
        onChanged: mode?.onChanged,
      ),
    );
  }
}
