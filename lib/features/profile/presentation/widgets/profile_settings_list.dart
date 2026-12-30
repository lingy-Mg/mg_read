/// 个人设置的分类与功能入口列表，接收不可变数据和显式导航回调。
/// 触屏行使用统一间距与命中区域；TV 行使用可见遥控焦点，不持有业务状态或执行 IO。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_settings_catalog.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';

/// 首页按单行索引浏览。分类内留出第二行展示当前设置及操作说明。
class ProfileSettingsList extends StatelessWidget {
  /// Creates a vertically grouped settings list.
  const ProfileSettingsList({required this.items, required this.onItemPressed, this.expanded = false, super.key});

  final List<ProfileSettingsItemViewData> items;
  final bool expanded;
  final ValueChanged<ProfileSettingsItemViewData> onItemPressed;

  @override
  Widget build(BuildContext context) {
    final tv = TvModeScope.isEnabled(context);
    final list = Column(
      key: const Key('profile-settings-list'),
      children: [
        for (final (index, item) in items.indexed) ...[
          if (index > 0 && expanded)
            Divider(
              indent: tv ? 68 : AppSpacing.profileSettingsIconSlot + AppSpacing.regular,
              endIndent: tv ? AppSpacing.profileSettingsTrailingRight : 0,
              height: tv ? AppSpacing.profileSettingsListGap : 1,
              thickness: AppSpacing.profileStatsDividerThickness,
              color: AppThemeTokens.of(context).divider,
            ),
          ProfileSettingsRow(item: item, expanded: expanded, onPressed: () => onItemPressed(item)),
        ],
      ],
    );
    return tv
        ? ProfilePanel(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.unit),
            child: list,
          )
        : list;
  }
}

/// One touch-safe profile setting row that grows for accessibility text scaling.
class ProfileSettingsRow extends StatelessWidget {
  /// Creates a custom profile settings row.
  const ProfileSettingsRow({required this.item, required this.onPressed, this.tvActionKey, this.expanded = false, super.key});

  final ProfileSettingsItemViewData item;
  final Key? tvActionKey;
  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final bool isTextScaled = MediaQuery.textScalerOf(context).scale(1) > 1;
    final int? textMaxLines = expanded
        ? null
        : isTextScaled
        ? 2
        : 1;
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

    final indexLabel = expanded || isTextScaled ? null : ProfileSettingsCatalog.indexLabel(item);
    final descriptionStyle = theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText);
    return Semantics(
      button: true,
      label: accessibilityLabel,
      excludeSemantics: true,
      onTap: onPressed,
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('profile-setting-${item.id}'),
          borderRadius: AppRadii.control,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: expanded ? 68 : AppSpacing.profileSettingsRowHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: expanded || isTextScaled ? AppSpacing.compact : 0),
              child: Row(
                children: <Widget>[
                  ProfileIcon(profileSettingsIcon(item.icon), extent: AppSpacing.profileSettingsIconSlot),
                  const SizedBox(width: AppSpacing.regular),
                  if (indexLabel != null) ...[
                    Text(item.title, style: theme.textTheme.titleMedium),
                    const SizedBox(width: AppSpacing.compact),
                    Expanded(
                      child: Text(indexLabel, textAlign: TextAlign.end, style: descriptionStyle),
                    ),
                  ] else
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(item.title, maxLines: textMaxLines, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                          const SizedBox(height: AppSpacing.unit),
                          Text(item.description, maxLines: textMaxLines, overflow: TextOverflow.ellipsis, style: descriptionStyle),
                        ],
                      ),
                    ),
                  if (item.trailingLabel != null) ...<Widget>[
                    const SizedBox(width: AppSpacing.compact),
                    Text(
                      item.trailingLabel!,
                      style: theme.textTheme.bodyMedium?.copyWith(color: item.isAccentTrailingLabel ? tokens.accent : tokens.mutedText),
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
