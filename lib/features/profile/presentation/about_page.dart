/// 关于我们页面。
///
/// 职责：
/// - 展示应用信息和可继续进入的关于条目。
/// - 展示 GitHub 仓库地址，点击后交给系统外部浏览器打开。
/// - 在宿主提供目录打开能力时，将应用和 Runtime 数据目录交给系统文件管理器。
/// - 复用设置子页面的固定标题栏与内容宽度。
///
/// 注意：
/// - 标题栏位于滚动区域之外，不能随内容离开顶部。
/// - 浏览器调用不持有页面状态；异步返回后先确认页面仍挂载。
///
library;

import 'dart:io';

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_list.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_detail_chrome.dart';
import 'package:mg_read/features/profile/presentation/widgets/tv_setting_tile.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/features/app_update/application/github_apk_update.dart';
import 'package:mg_read/features/app_update/presentation/github_apk_update_prompt.dart';

const String githubRepositoryUrl = 'https://github.com/lingy-Mg/mg_read';

class AboutPage extends StatelessWidget {
  const AboutPage({
    required this.onBackRequested,
    required this.onDestinationRequested,
    required this.appVersion,
    this.onItemRequested,
    this.resolveAppDataDirectory,
    this.onOpenRuntimeDataDirectory,
    this.onCheckForUpdate,
    this.onInstallUpdate,
    super.key,
  });

  final VoidCallback onBackRequested;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final String appVersion;
  final ValueChanged<String>? onItemRequested;
  final Future<Directory> Function()? resolveAppDataDirectory;
  final Future<void> Function()? onOpenRuntimeDataDirectory;
  final Future<UpdateCheckResult<GitHubApkRelease>> Function()? onCheckForUpdate;
  final Future<void> Function(GitHubApkRelease release)? onInstallUpdate;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final resolveDirectory = resolveAppDataDirectory;
    return MotionScaffold(
      body: SafeArea(
        bottom: false,
        child: AppSecondaryPageContent(
          child: Column(
            children: <Widget>[
              ProfileDetailTopBar(title: '关于我们', onBack: onBackRequested),
              Expanded(
                child: ProfileDetailList(
                  key: const Key('about-page-content'),
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    const SizedBox(height: AppDetailMetrics.aboutIconTopGap),
                    const Align(child: _AboutAppIcon()),
                    const SizedBox(height: 15),
                    Text(
                      '统一阅读',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        letterSpacing: -0.35,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      '版本 $appVersion',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: tokens.mutedText,
                        fontWeight: FontWeight.w400,
                        height: 1.35,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '书山有路勤为径，阅读点亮生活。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.mutedText,
                        fontWeight: FontWeight.w400,
                        height: 1.5,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: AppDetailMetrics.aboutCardTopGap),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding),
                      child: _AboutSettingsCard(
                        onCheckForUpdate: onCheckForUpdate,
                        onInstallUpdate: onInstallUpdate,
                        onOpenAppDataDirectory: resolveDirectory == null ? null : () => _openAppDataDirectory(resolveDirectory),
                        onOpenRuntimeDataDirectory: onOpenRuntimeDataDirectory,
                        onItemPressed: (String itemId) {
                          final callback = onItemRequested;
                          if (callback != null) {
                            callback(itemId);
                            return;
                          }
                          _showUnavailable(context);
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding),
                      child: TextButton.icon(
                        key: const Key('about-github-repository'),
                        onPressed: () => _openRepository(context),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Text('GitHub 仓库'),
                            Text(
                              githubRepositoryUrl,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(color: tokens.accent),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '© 2018–2024 统一阅读',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.mutedText,
                        fontWeight: FontWeight.w400,
                        height: 1.5,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '保留所有权利',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.mutedText,
                        fontWeight: FontWeight.w400,
                        height: 1.5,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAppDataDirectory(Future<Directory> Function() resolveDirectory) async {
    final directory = await resolveDirectory();
    if (!await launchUrl(directory.uri, mode: LaunchMode.externalApplication)) {
      throw StateError('Application data directory could not be opened.');
    }
  }

  void _showUnavailable(BuildContext context) {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showMotionSnackBar(context, const SnackBar(content: Text('相关内容尚未接入，当前不会打开网络或外部页面。')));
  }

  Future<void> _openRepository(BuildContext context) async {
    try {
      if (await launchUrl(Uri.parse(githubRepositoryUrl), mode: LaunchMode.externalApplication)) return;
    } on Object {
      // 系统未提供浏览器或平台调用失败时，统一提示用户。
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showMotionSnackBar(context, const SnackBar(content: Text('无法调用系统浏览器打开 GitHub 仓库地址。')));
  }
}

class _AboutAppIcon extends StatelessWidget {
  const _AboutAppIcon();

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Semantics(
      image: true,
      label: '统一阅读应用图标',
      child: ExcludeSemantics(
        child: Container(
          key: const Key('about-app-icon'),
          width: AppDetailMetrics.aboutIconExtent,
          height: AppDetailMetrics.aboutIconExtent,
          decoration: BoxDecoration(
            borderRadius: AppRadii.detailAppIcon,
            border: Border.all(color: tokens.accent.withValues(alpha: 0.16), width: 0.8),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[
                Color.alphaBlend(tokens.featureSurface.withValues(alpha: 0.78), tokens.surface),
                Color.lerp(tokens.featureSurface, tokens.accent, 0.015)!,
              ],
            ),
            boxShadow: <BoxShadow>[BoxShadow(color: tokens.shadow.withValues(alpha: 0.14), blurRadius: 15, offset: const Offset(0, 6))],
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.asset('assets/branding/mg_read_logo.png', fit: BoxFit.cover),
        ),
      ),
    );
  }
}

class _AboutSettingsCard extends StatefulWidget {
  const _AboutSettingsCard({
    required this.onItemPressed,
    this.onCheckForUpdate,
    this.onInstallUpdate,
    this.onOpenAppDataDirectory,
    this.onOpenRuntimeDataDirectory,
  });

  final ValueChanged<String> onItemPressed;
  final Future<UpdateCheckResult<GitHubApkRelease>> Function()? onCheckForUpdate;
  final Future<void> Function(GitHubApkRelease release)? onInstallUpdate;
  final Future<void> Function()? onOpenAppDataDirectory;
  final Future<void> Function()? onOpenRuntimeDataDirectory;

  @override
  State<_AboutSettingsCard> createState() => _AboutSettingsCardState();
}

class _AboutSettingsCardState extends State<_AboutSettingsCard> {
  bool _checkingForUpdate = false;

  Future<void> _checkForUpdate() async {
    final check = widget.onCheckForUpdate;
    if (_checkingForUpdate) return;
    if (check == null) {
      _showMessage('检查更新功能暂不可用。');
      return;
    }
    setState(() => _checkingForUpdate = true);
    try {
      final result = await check();
      final release = result.value;
      if (!mounted) return;
      if (release == null) {
        _showMessage(result.message);
        return;
      }
      final accepted = await showGitHubApkUpdatePrompt(context, release);
      if (accepted == true && mounted) {
        final install = widget.onInstallUpdate;
        if (install == null) {
          _showMessage('安装更新功能暂不可用。');
        } else {
          await install(release);
        }
      }
    } on Object {
      if (mounted) _showMessage('检查更新失败，请稍后重试。');
    } finally {
      if (mounted) setState(() => _checkingForUpdate = false);
    }
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showMotionSnackBar(context, SnackBar(content: Text(message)));
  }

  Future<void> _openDirectory(Future<void> Function()? open, String failureMessage) async {
    try {
      await open?.call();
    } on Object {
      if (mounted) _showMessage(failureMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final tv = TvModeScope.isEnabled(context);
    final List<_AboutItem> items = <_AboutItem>[
      const _AboutItem(id: 'update', title: '检查更新', icon: Icons.system_update_alt_rounded),
      if (widget.onOpenAppDataDirectory != null) const _AboutItem(id: 'app-data', title: '打开应用数据目录', icon: Icons.folder_open_outlined),
      if (widget.onOpenRuntimeDataDirectory != null)
        const _AboutItem(id: 'runtime-data', title: '打开 Runtime 数据目录', icon: Icons.folder_open_outlined),
      const _AboutItem(id: 'agreement', title: '用户协议', icon: Icons.description_outlined),
      const _AboutItem(id: 'privacy', title: '隐私政策', icon: Icons.shield_outlined),
      const _AboutItem(id: 'licenses', title: '开源许可', icon: Icons.code_rounded),
      const _AboutItem(id: 'contact', title: '联系我们', icon: Icons.headset_mic_outlined),
    ];

    return SizedBox(
      key: const Key('about-settings-card'),
      height: tv ? null : items.length * AppDetailMetrics.aboutRowHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: AppRadii.detailCard,
          border: Border.all(color: tokens.mutedText.withValues(alpha: 0.2), width: 0.8),
        ),
        child: ClipRRect(
          borderRadius: AppRadii.detailCard,
          child: Column(
            children: List<Widget>.generate(items.length, (int index) {
              final item = items[index];
              return _AboutSettingsRow(
                item: item,
                showDivider: index < items.length - 1,
                onPressed: switch (item.id) {
                  // The guarded handler keeps the remote target mounted during a slow check.
                  'update' => _checkingForUpdate && !tv ? null : _checkForUpdate,
                  'app-data' => () => _openDirectory(widget.onOpenAppDataDirectory, '无法打开应用数据目录。'),
                  'runtime-data' => () => _openDirectory(widget.onOpenRuntimeDataDirectory, '无法打开 Runtime 数据目录。'),
                  _ => () => widget.onItemPressed(item.id),
                },
                trailing: item.id == 'update' && _checkingForUpdate
                    ? const SizedBox(width: 18, height: 18, child: MotionCircularProgressIndicator(strokeWidth: 2))
                    : null,
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _AboutSettingsRow extends StatelessWidget {
  const _AboutSettingsRow({required this.item, required this.showDivider, required this.onPressed, this.trailing});

  final _AboutItem item;
  final bool showDivider;
  final VoidCallback? onPressed;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    if (TvModeScope.isEnabled(context)) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.unit),
        child: TvSettingTile(
          key: Key('about-action-${item.id}'),
          icon: item.icon,
          title: trailing == null ? item.title : '正在检查更新…',
          onPressed: onPressed,
        ),
      );
    }
    return SizedBox(
      height: AppDetailMetrics.aboutRowHeight,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: MotionMaterial(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey<String>('about-action-${item.id}'),
                onTap: onPressed,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: <Widget>[
                      SizedBox(width: 24, child: Icon(item.icon, color: tokens.accent, size: 23)),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: theme.colorScheme.onSurface,
                            fontWeight: FontWeight.w500,
                            height: 1.2,
                            letterSpacing: 0,
                          ),
                        ),
                      ),
                      const SizedBox(width: 11),
                      trailing ?? Icon(Icons.arrow_forward_ios_rounded, color: tokens.mutedText, size: 15),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (showDivider)
            Positioned(
              left: 14,
              right: 14,
              bottom: 0,
              child: SizedBox(height: 0.8, child: ColoredBox(color: tokens.mutedText.withValues(alpha: 0.15))),
            ),
        ],
      ),
    );
  }
}

class _AboutItem {
  const _AboutItem({required this.id, required this.title, required this.icon});

  final String id;
  final String title;
  final IconData icon;
}
