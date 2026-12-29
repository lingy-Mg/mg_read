/// 个人设置的分类与功能入口列表，接收不可变数据和显式导航回调。
/// 触屏行使用统一间距与命中区域；TV 行使用可见遥控焦点，不持有业务状态或执行 IO。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';

/// A precise, bordered list of profile settings without default ListTile
/// spacing or typography.
class ProfileSettingsList extends StatelessWidget {
  /// Creates a vertically grouped settings list.
  const ProfileSettingsList({required this.items, required this.onItemPressed, super.key});

  final List<ProfileSettingsItemViewData> items;
  final ValueChanged<ProfileSettingsItemViewData> onItemPressed;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: AppRadii.profileList,
        border: Border.all(color: tokens.divider.withValues(alpha: 0.72)),
      ),
      child: ClipRRect(
        borderRadius: AppRadii.profileList,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.profileSettingsListGap),
          child: Column(
            key: const Key('profile-settings-list'),
            children: List<Widget>.generate(items.length, (int index) {
              final ProfileSettingsItemViewData item = items[index];
              return Column(
                children: <Widget>[
                  ProfileSettingsRow(item: item, onPressed: () => onItemPressed(item)),
                  if (index < items.length - 1)
                    Padding(
                      padding: const EdgeInsets.only(
                        left: AppSpacing.profileSettingsDividerStart + AppSpacing.compact,
                        right: AppSpacing.profileSettingsTrailingRight,
                      ),
                      child: Column(
                        children: <Widget>[
                          SizedBox(height: AppSpacing.profileSettingsListGap / 2 - 0.5),
                          Divider(
                            height: 1,
                            thickness: AppSpacing.profileStatsDividerThickness,
                            color: tokens.divider.withValues(alpha: 0.72),
                          ),
                          SizedBox(height: AppSpacing.profileSettingsListGap / 2 - 0.5),
                        ],
                      ),
                    ),
                ],
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// One touch-safe profile setting row that grows for accessibility text scaling.
class ProfileSettingsRow extends StatelessWidget {
  /// Creates a custom profile settings row.
  const ProfileSettingsRow({required this.item, required this.onPressed, this.tvActionKey, super.key});

  final ProfileSettingsItemViewData item;
  final Key? tvActionKey;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final bool isTextScaled = MediaQuery.textScalerOf(context).scale(1) > 1;
    final int textMaxLines = isTextScaled ? 2 : 1;
    final String accessibilityLabel = item.trailingLabel == null
        ? '${item.title}，${item.description}'
        : '${item.title}，${item.description}，${item.trailingLabel}';

    if (TvModeScope.isEnabled(context)) {
      return TvSettingTile(
        key: tvActionKey ?? ValueKey('profile-setting-${item.id}'),
        title: item.title,
        description: item.description,
        icon: profileSettingsIcon(item.icon),
        onPressed: onPressed,
      );
    }

    return Semantics(
      button: true,
      label: accessibilityLabel,
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('profile-setting-${item.id}'),
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppSpacing.profileSettingsRowHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.profileSettingsTrailingRight),
              child: Row(
                children: <Widget>[
                  Container(
                    width: AppSpacing.profileSettingsIconSlot + AppSpacing.compact,
                    height: AppSpacing.profileSettingsIconSlot + AppSpacing.compact,
                    decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.control),
                    child: Icon(profileSettingsIcon(item.icon), color: tokens.accent, size: AppSpacing.profileSettingsIconSize),
                  ),
                  const SizedBox(width: AppSpacing.profileSettingsIconTextGap),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          item.title,
                          maxLines: textMaxLines,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.15),
                        ),
                        const SizedBox(height: AppSpacing.unit / 2),
                        Text(
                          item.description,
                          maxLines: textMaxLines,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, fontWeight: FontWeight.w400, height: 1.25),
                        ),
                      ],
                    ),
                  ),
                  if (item.trailingLabel != null) ...<Widget>[
                    const SizedBox(width: AppSpacing.compact),
                    Text(
                      item.trailingLabel!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: item.isAccentTrailingLabel ? tokens.accent : tokens.mutedText,
                        fontWeight: FontWeight.w400,
                        height: 1.1,
                      ),
                    ),
                  ],
                  const SizedBox(width: AppSpacing.compact),
                  Icon(Icons.chevron_right_rounded, color: tokens.mutedText, size: AppSpacing.profileChevronSize),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

IconData profileSettingsIcon(ProfileSettingsIcon icon) {
  return switch (icon) {
    ProfileSettingsIcon.reading => Icons.menu_book_outlined,
    ProfileSettingsIcon.audio => Icons.headphones_rounded,
    ProfileSettingsIcon.video => Icons.play_circle_outline_rounded,
    ProfileSettingsIcon.sources => Icons.account_tree_outlined,
    ProfileSettingsIcon.networkProxy => Icons.route_outlined,
    ProfileSettingsIcon.download => Icons.file_download_outlined,
    ProfileSettingsIcon.appearance => Icons.palette_outlined,
    ProfileSettingsIcon.importExport => Icons.import_export_rounded,
    ProfileSettingsIcon.backup => Icons.cloud_upload_outlined,
    ProfileSettingsIcon.diagnostics => Icons.health_and_safety_outlined,
    ProfileSettingsIcon.about => Icons.info_outline_rounded,
    ProfileSettingsIcon.feedback => Icons.edit_note_outlined,
    ProfileSettingsIcon.devices => Icons.devices_rounded,
    ProfileSettingsIcon.advanced => Icons.tune_rounded,
    ProfileSettingsIcon.display => Icons.brightness_6_outlined,
    ProfileSettingsIcon.bookshelf => Icons.grid_view_rounded,
    ProfileSettingsIcon.update => Icons.update_rounded,
    ProfileSettingsIcon.profile => Icons.person_outline_rounded,
  };
}
