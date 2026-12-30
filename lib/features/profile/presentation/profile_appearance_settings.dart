part of 'profile_general_setting_page.dart';

/// 外观页直接读取持久化偏好。列表布局收起卡片选项，仍保留上次的封面信息位置。
/// 应用配色和书架设置不影响阅读器内部主题。
class _AppearanceSettings extends StatelessWidget {
  const _AppearanceSettings({required this.settings, required this.settingId});

  final AppSettingsManager settings;
  final String settingId;

  @override
  Widget build(BuildContext context) {
    final tv = TvModeScope.isEnabled(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (settingId == 'display-settings') ...[
          if (tv) const _AppearanceHint('TV 使用夜间模式。这里的选择将在切回普通模式后生效。'),
          const _AppearanceFieldLabel('界面明暗'),
          const SizedBox(height: AppSpacing.compact),
          _PreferenceChoiceGroup(
            key: const Key('appearance-theme-mode'),
            keyPrefix: 'appearance-theme-mode',
            value: settings.get(AppSettingKeys.themeMode),
            options: const [
              ('system', '跟随系统', Icons.brightness_auto_outlined),
              ('light', '日间', Icons.light_mode_outlined),
              ('dark', '夜间', Icons.dark_mode_outlined),
            ],
            onChanged: (value) => settings.set(AppSettingKeys.themeMode, value),
          ),
          const SizedBox(height: AppSpacing.section),
          _settingSwitch(
            context,
            key: const Key('appearance-no-animations'),
            title: '无动画模式',
            description: '关闭页面与弹层等切换动效，始终遵循系统的减少动态效果设置。',
            value: settings.get(AppSettingKeys.noAnimations),
            onChanged: (value) => settings.set(AppSettingKeys.noAnimations, value),
          ),
          const SizedBox(height: AppSpacing.section),
          const ProfileTvModeCard(),
        ],
        if (settingId == 'theme-colors') ...[
          if (tv) const _AppearanceHint('TV 使用夜间配色，日间配色为普通模式保留。'),
          _AppearancePreviewCard(
            lightColor: AppThemeColor.fromId(settings.get(AppSettingKeys.themeColor)),
            darkColor: AppDarkThemeColor.fromId(settings.get(AppSettingKeys.darkThemeColor)),
            onLightChanged: (value) => settings.set(AppSettingKeys.themeColor, value.id),
            onDarkChanged: (value) => settings.set(AppSettingKeys.darkThemeColor, value.id),
          ),
          const SizedBox(height: AppSpacing.section),
          const _AppearanceHint('日夜配色分别保存。阅读器主题请在阅读工具栏中调整。'),
        ],
        if (settingId == 'bookshelf-settings') ...[
          if (tv) const _AppearanceHint('这些选项用于普通模式的书架，TV 首页使用大屏布局。'),
          const _AppearanceFieldLabel('浏览布局'),
          const SizedBox(height: AppSpacing.compact),
          _PreferenceChoiceGroup(
            key: const Key('appearance-layout-mode'),
            keyPrefix: 'appearance-layout-mode',
            value: settings.get(AppSettingKeys.homeLayoutMode),
            options: const [('list', '列表', Icons.view_agenda_outlined), ('card', '卡片', Icons.grid_view_rounded)],
            onChanged: (value) => settings.set(AppSettingKeys.homeLayoutMode, value),
          ),
          if (tv || settings.get(AppSettingKeys.homeLayoutMode) == 'card') ...[
            const SizedBox(height: AppSpacing.section),
            const _AppearanceFieldLabel('封面信息位置'),
            if (tv) const _AppearanceHint('用于卡片布局'),
            const SizedBox(height: AppSpacing.compact),
            _PreferenceChoiceGroup(
              key: const Key('appearance-cover-metadata-mode'),
              keyPrefix: 'appearance-cover-metadata-mode',
              value: settings.get(AppSettingKeys.homeCoverMetadataMode),
              options: const [
                ('belowCover', '封面下方', Icons.vertical_align_bottom_rounded),
                ('insideCover', '封面内叠加', Icons.subtitles_outlined),
              ],
              onChanged: (value) => settings.set(AppSettingKeys.homeCoverMetadataMode, value),
            ),
          ],
          const SizedBox(height: AppSpacing.section),
          if (tv)
            _settingSwitch(
              context,
              key: const Key('bookshelf-unread-badge'),
              title: '显示未读章节数',
              description: '在书架封面上显示未读数量',
              value: settings.get(AppSettingKeys.bookshelfUnreadBadgeEnabled),
              onChanged: (value) => settings.set(AppSettingKeys.bookshelfUnreadBadgeEnabled, value),
            )
          else
            MotionSwitchListTile.adaptive(
              key: const Key('bookshelf-unread-badge'),
              contentPadding: EdgeInsets.zero,
              title: Text('显示未读章节数', style: Theme.of(context).textTheme.titleMedium),
              value: settings.get(AppSettingKeys.bookshelfUnreadBadgeEnabled),
              onChanged: (value) => settings.set(AppSettingKeys.bookshelfUnreadBadgeEnabled, value),
            ),
        ],
      ],
    );
  }
}

class _AppearanceHint extends StatelessWidget {
  const _AppearanceHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.compact),
      child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText)),
    );
  }
}
