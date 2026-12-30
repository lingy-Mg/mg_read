/// 设置分类与具体配置页，分类只展示导航，具体页面只承载单一用途的控件。
/// 状态与持久化由 AppSettingsManager 持有；页面不保存设置副本、不在 build 中执行 IO。
/// 分类跳转由应用路由回调处理，单独预览时使用本地路由；返回始终退回上一层。
/// 阅读器内部字体、主题和排版仍由阅读器自己的设置面板管理。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_list.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/presentation/profile_settings_catalog.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';
import 'package:mg_read/features/profile/presentation/profile_video_settings.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_settings_list.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_tv_mode_card.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

part 'profile_appearance_settings.dart';
part 'profile_appearance_options.dart';
part 'profile_appearance_theme_controls.dart';
part 'profile_reading_player_settings_components.dart';

class ProfileGeneralSettingPage extends ConsumerWidget {
  const ProfileGeneralSettingPage({required this.settingId, required this.onBackRequested, this.onSettingRequested, super.key});

  final String settingId;
  final VoidCallback onBackRequested;
  final ValueChanged<String>? onSettingRequested;

  void _openSetting(BuildContext context, String id) {
    if (onSettingRequested case final open?) {
      open(id);
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (context) => ProfileGeneralSettingPage(settingId: id, onBackRequested: () => Navigator.of(context).pop()),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appSettingsStatusProvider);
    final settings = ref.watch(appSettingsProvider);
    final spec = ProfileSettingsCatalog.find(settingId);
    final items = ProfileSettingsCatalog.children(settingId);
    final content = items == null
        ? _sections(context, settings)
        : <Widget>[
            ProfileSettingsList(
              expanded: true,
              items: TvModeScope.isEnabled(context) ? items : [for (final item in items) _summarize(item, settings)],
              onItemPressed: (item) => _openSetting(context, item.id),
            ),
          ];
    final key = Key('profile-general-setting-$settingId');
    const padding = EdgeInsets.fromLTRB(
      AppDetailMetrics.horizontalPadding,
      AppSpacing.regular,
      AppDetailMetrics.horizontalPadding,
      AppSpacing.section,
    );
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: [
              AppSecondaryPageTopBar(
                title: spec?.title ?? '设置',
                onBack: onBackRequested,
                headerKey: const Key('secondary-placeholder-top-bar'),
                backButtonKey: const Key('secondary-placeholder-back'),
              ),
              Expanded(
                child: ProfileDetailList(key: key, padding: padding, children: content),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 分类页从已保存的偏好生成摘要。只读模式不在这里推断具体的系统亮度。
  ProfileSettingsItemViewData _summarize(ProfileSettingsItemViewData item, AppSettingsManager settings) {
    final description = switch (item.id) {
      'display-settings' => [
        switch (settings.get(AppSettingKeys.themeMode)) {
          'dark' => '夜间',
          'light' => '日间',
          _ => '跟随系统',
        },
        settings.get(AppSettingKeys.noAnimations) ? '无动画' : '默认动效',
      ].join(' · '),
      'theme-colors' =>
        '日间 ${AppThemeColor.fromId(settings.get(AppSettingKeys.themeColor)).label} · 夜间 ${AppDarkThemeColor.fromId(settings.get(AppSettingKeys.darkThemeColor)).label}',
      'bookshelf-settings' => [
        settings.get(AppSettingKeys.homeLayoutMode) == 'list' ? '列表布局' : '卡片布局',
        settings.get(AppSettingKeys.bookshelfUnreadBadgeEnabled) ? '显示未读章节数' : '隐藏未读章节数',
      ].join(' · '),
      'novel-settings' => [
        settings.get(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled) ? '自动检查新章节' : '手动检查新章节',
        switch (settings.get(AppSettingKeys.novelPreloadChapterCount)) {
          0 => '不预加载',
          final count => '预加载 $count 章',
        },
      ].join(' · '),
      'audio-settings' => [
        settings.get(AppSettingKeys.audioMiniPlayerStyle) == 'bar' ? '完整播放条' : '方块迷你版',
        settings.get(AppSettingKeys.audioRememberPosition) ? '记住播放位置' : '从章节开头播放',
      ].join(' · '),
      'video-settings' => [
        settings.get(AppSettingKeys.videoAdFilterEnabled) ? '过滤广告' : '不过滤广告',
        switch (settings.get(AppSettingKeys.videoDecoderMode)) {
          'software' => '软件解码',
          'hardware' => '硬件优先',
          _ => '自动解码',
        },
      ].join(' · '),
      'source-updates' => settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled) ? '空闲时自动安装更新' : '已关闭自动更新',
      _ => null,
    };
    if (description == null) return item;
    return ProfileSettingsItemViewData(
      id: item.id,
      title: item.title,
      description: description,
      icon: item.icon,
      trailingLabel: item.trailingLabel,
      isAccentTrailingLabel: item.isAccentTrailingLabel,
    );
  }

  List<Widget> _sections(BuildContext context, AppSettingsManager settings) => switch (settingId) {
    'novel-settings' => [
      _settingSwitch(
        context,
        key: const Key('bookshelf-auto-catalog-refresh'),
        title: '自动检查新章节',
        description: '打开书架或回到前台时只检查目录，封面和书籍信息保持不变。',
        value: settings.get(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled),
        onChanged: (value) => settings.set(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled, value),
      ),
      const SizedBox(height: AppSpacing.comfortable),
      _NovelPreloadChapterCount(
        value: settings.get(AppSettingKeys.novelPreloadChapterCount),
        onChanged: (value) => settings.set(AppSettingKeys.novelPreloadChapterCount, value),
      ),
      const SizedBox(height: AppSpacing.section),
      const _ReadingTip(icon: Icons.tune_rounded, message: '字体、背景、排版和翻页方式可在阅读工具栏的「设置」中调整。'),
    ],
    'audio-settings' => [
      _AudioChoice(
        title: '退出播放器时',
        prefix: 'audio-exit-behavior',
        options: const [
          ('ask', '每次询问', Icons.help_outline_rounded, '返回时选择继续后台播放或停止。'),
          ('continue', '继续播放', Icons.play_circle_outline_rounded, '返回后收起播放器，在后台继续播放。'),
          ('stop', '停止播放', Icons.stop_circle_outlined, '返回后立即停止并释放播放器。'),
        ],
        value: settings.get(AppSettingKeys.audioExitBehavior),
        onChanged: (value) => settings.set(AppSettingKeys.audioExitBehavior, value),
      ),
      const SizedBox(height: AppSpacing.section),
      _AudioChoice(
        title: TvModeScope.isEnabled(context) ? '迷你播放条' : '无底栏时的迷你播放条',
        prefix: 'audio-mini-player-style',
        options: const [
          ('bar', '完整播放条', Icons.view_stream_outlined, '显示标题、来源和播放控制。'),
          ('square', '方块迷你版', Icons.crop_square_rounded, '拖动方块可调整位置，轻点可返回播放器。'),
        ],
        value: settings.get(AppSettingKeys.audioMiniPlayerStyle),
        onChanged: (value) => settings.set(AppSettingKeys.audioMiniPlayerStyle, value),
      ),
      const SizedBox(height: AppSpacing.section),
      _AudioRememberPosition(
        value: settings.get(AppSettingKeys.audioRememberPosition),
        onChanged: (value) => settings.set(AppSettingKeys.audioRememberPosition, value),
      ),
      if (!TvModeScope.isEnabled(context)) ...[
        const SizedBox(height: AppSpacing.section),
        const _ReadingTip(icon: Icons.touch_app_outlined, message: '轻点底栏封面返回播放器，长按可控制播放。'),
      ],
    ],
    'video-settings' => [const ProfileVideoSettings()],
    'display-settings' || 'theme-colors' || 'bookshelf-settings' => [_AppearanceSettings(settings: settings, settingId: settingId)],
    'source-updates' => [const ProfileSourceUpdates()],
    _ => [const ProfileNotice(icon: Icons.info_outline_rounded, message: '当前页面没有可配置项目。')],
  };
}

/// TV 在数据面板直接操作，普通模式和已有链接共用这个设置入口。
class ProfileSourceUpdates extends ConsumerWidget {
  const ProfileSourceUpdates({super.key});

  String _description(BuildContext context, AppSettingsManager settings) {
    const hint = '空闲时自动安装已添加数据源的新版。阅读或播放时留到下次启动生效。';
    if (!settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled) || !settings.supports(AppSettingKeys.sourceUpdateCheckState)) {
      return hint;
    }
    final state = settings.get(AppSettingKeys.sourceUpdateCheckState);
    final last = DateTime.tryParse('${state['attemptedAt']}')?.toLocal();
    final failures = state['failures'];
    if (failures is int && failures > 0) return '$hint\n上次自动更新未完成，空闲时会重试。';
    if (state['downloadPending'] == true) return '$hint\n有更新待处理，空闲时继续。';
    if (last == null) return hint;
    final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(last));
    return '$hint\n上次自动检查 ${last.month}月${last.day}日 $time';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appSettingsStatusProvider);
    final settings = ref.watch(appSettingsProvider);
    return _settingSwitch(
      context,
      key: const Key('source-auto-update-check'),
      icon: Icons.update_rounded,
      title: '自动更新数据源',
      description: _description(context, settings),
      value: settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled),
      onChanged: (value) => settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, value),
    );
  }
}

Widget _settingSwitch(
  BuildContext context, {
  required Key key,
  IconData? icon,
  required String title,
  required String description,
  required bool value,
  required ValueChanged<bool> onChanged,
}) {
  if (TvModeScope.isEnabled(context)) {
    return TvSettingTile(
      key: key,
      title: title,
      description: description,
      selected: value,
      toggle: true,
      onPressed: () => onChanged(!value),
    );
  }
  return MotionSwitchListTile.adaptive(
    key: key,
    contentPadding: icon == null ? EdgeInsets.zero : const EdgeInsets.symmetric(vertical: AppSpacing.compact),
    secondary: icon == null ? null : ProfileIcon(icon, extent: AppSpacing.profileSettingsIconSlot),
    title: Text(title, style: Theme.of(context).textTheme.titleMedium),
    subtitle: Text(description, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppThemeTokens.of(context).mutedText)),
    value: value,
    onChanged: onChanged,
  );
}
