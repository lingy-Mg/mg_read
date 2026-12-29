/// 设置分类与具体配置页，分类只展示导航，具体页面只承载单一用途的控件。
/// 状态与持久化由 AppSettingsManager 持有；页面不保存设置副本、不在 build 中执行 IO。
/// 分类跳转由应用路由回调处理，单独预览时使用本地路由；返回始终退回上一层。
/// 阅读器内部字体、主题和排版仍由阅读器自己的设置面板管理。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_list.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/presentation/profile_settings_catalog.dart';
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
        : <Widget>[ProfileSettingsList(items: items, onItemPressed: (item) => _openSetting(context, item.id))];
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

  List<Widget> _sections(BuildContext context, AppSettingsManager settings) => switch (settingId) {
    'novel-settings' => [
      _settingSwitch(
        context,
        key: const Key('bookshelf-auto-catalog-refresh'),
        title: '自动检查新章节',
        description: '打开书架或回到前台时只检查章节目录，不更新封面和书籍信息',
        value: settings.get(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled),
        onChanged: (value) => settings.set(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled, value),
      ),
      const SizedBox(height: AppSpacing.regular),
      _NovelPreloadChapterCountCard(
        value: settings.get(AppSettingKeys.novelPreloadChapterCount),
        onChanged: (value) => settings.set(AppSettingKeys.novelPreloadChapterCount, value),
      ),
      const SizedBox(height: AppSpacing.comfortable),
      const _InlineNotice(icon: Icons.tune_rounded, message: '字体、背景、排版与翻页方式，请在阅读时打开工具栏中的“设置”调整。'),
    ],
    'audio-settings' => [
      Text('退出播放器时', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: AppSpacing.regular),
      _AudioExitBehaviorCard(
        value: settings.get(AppSettingKeys.audioExitBehavior),
        onChanged: (value) => settings.set(AppSettingKeys.audioExitBehavior, value),
      ),
      const SizedBox(height: AppSpacing.section),
      Text('迷你播放条', style: Theme.of(context).textTheme.titleMedium),
      if (!TvModeScope.isEnabled(context)) ...[
        const SizedBox(height: AppSpacing.compact),
        Text('底栏右侧的封面显示播放进度，点按返回播放器，长按控制播放。没有底栏时使用下方选择的样式。', style: Theme.of(context).textTheme.bodySmall),
      ],
      const SizedBox(height: AppSpacing.regular),
      _AudioMiniPlayerStyleCard(
        value: settings.get(AppSettingKeys.audioMiniPlayerStyle),
        onChanged: (value) => settings.set(AppSettingKeys.audioMiniPlayerStyle, value),
      ),
      const SizedBox(height: AppSpacing.regular),
      _AudioRememberPositionCard(
        value: settings.get(AppSettingKeys.audioRememberPosition),
        onChanged: (value) => settings.set(AppSettingKeys.audioRememberPosition, value),
      ),
    ],
    'video-settings' => [const ProfileVideoSettings()],
    'display-settings' || 'theme-colors' || 'bookshelf-settings' => [_AppearanceSettings(settings: settings, settingId: settingId)],
    'source-updates' => [const ProfileSourceUpdates()],
    _ => [const _InlineNotice(icon: Icons.info_outline_rounded, message: '当前页面没有可配置项目。')],
  };
}

/// TV 在数据面板直接操作，普通模式和已有链接共用这个设置入口。
class ProfileSourceUpdates extends ConsumerWidget {
  const ProfileSourceUpdates({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appSettingsStatusProvider);
    final settings = ref.watch(appSettingsProvider);
    return _settingSwitch(
      context,
      key: const Key('source-auto-update-check'),
      title: '自动更新数据源',
      description: '空闲时静默下载，下次启动生效',
      value: settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled),
      onChanged: (value) => settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, value),
    );
  }
}

Widget _settingSwitch(
  BuildContext context, {
  required Key key,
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
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(description),
    value: value,
    onChanged: onChanged,
  );
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.icon, required this.message});
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.detailControl),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.regular),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, size: 18, color: tokens.mutedText),
            const SizedBox(width: AppSpacing.compact),
            Expanded(
              child: Text(message, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
            ),
          ],
        ),
      ),
    );
  }
}
