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
                  padding: const EdgeInsets.symmetric(horizontal: AppDetailMetrics.horizontalPadding, vertical: AppSpacing.comfortable),
                  children: <Widget>[
                    _AboutSettings(
                      appVersion: appVersion,
                      onCheckForUpdate: onCheckForUpdate,
                      onInstallUpdate: onInstallUpdate,
                      onOpenRepository: () => _openRepository(context),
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
                    const SizedBox(height: AppSpacing.section),
                    Text(
                      '© 2018–2024 统一阅读 · 保留所有权利',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                    ),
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
      ..showMotionSnackBar(context, const SnackBar(content: Text('此功能暂不可用。')));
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
          width: 60,
          height: 60,
          decoration: BoxDecoration(color: tokens.surface, borderRadius: AppRadii.detailCard),
          clipBehavior: Clip.antiAlias,
          child: Image.asset('assets/branding/mg_read_logo.png', fit: BoxFit.cover),
        ),
      ),
    );
  }
}

class _AboutSettings extends StatefulWidget {
  const _AboutSettings({
    required this.appVersion,
    required this.onOpenRepository,
    required this.onItemPressed,
    this.onCheckForUpdate,
    this.onInstallUpdate,
    this.onOpenAppDataDirectory,
    this.onOpenRuntimeDataDirectory,
  });

  final String appVersion;
  final VoidCallback onOpenRepository;
  final ValueChanged<String> onItemPressed;
  final Future<UpdateCheckResult<GitHubApkRelease>> Function()? onCheckForUpdate;
  final Future<void> Function(GitHubApkRelease release)? onInstallUpdate;
  final Future<void> Function()? onOpenAppDataDirectory;
  final Future<void> Function()? onOpenRuntimeDataDirectory;

  @override
  State<_AboutSettings> createState() => _AboutSettingsState();
}

class _AboutSettingsState extends State<_AboutSettings> {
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
    final tv = TvModeScope.isEnabled(context);
    final text = Theme.of(context).textTheme;
    final tokens = AppThemeTokens.of(context);
    final directories = <_AboutItem>[
      if (widget.onOpenAppDataDirectory != null) const _AboutItem(id: 'app-data', title: '打开应用数据目录', icon: Icons.folder_open_outlined),
      if (widget.onOpenRuntimeDataDirectory != null)
        const _AboutItem(id: 'runtime-data', title: '打开 Runtime 数据目录', icon: Icons.folder_open_outlined),
    ];
    const documents = [
      _AboutItem(id: 'agreement', title: '用户协议', icon: Icons.description_outlined),
      _AboutItem(id: 'privacy', title: '隐私政策', icon: Icons.shield_outlined),
      _AboutItem(id: 'licenses', title: '开源许可', icon: Icons.code_rounded),
    ];
    const contact = _AboutItem(id: 'contact', title: '联系我们', icon: Icons.headset_mic_outlined);

    Widget row(_AboutItem item) {
      final open = switch (item.id) {
        'app-data' => () => _openDirectory(widget.onOpenAppDataDirectory, '无法打开应用数据目录。'),
        'runtime-data' => () => _openDirectory(widget.onOpenRuntimeDataDirectory, '无法打开 Runtime 数据目录。'),
        _ => () => widget.onItemPressed(item.id),
      };
      return _AboutSettingsRow(item: item, onPressed: open, external: directories.contains(item));
    }

    Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.section, bottom: AppSpacing.unit),
      child: Semantics(
        header: true,
        child: Text(label, style: text.labelLarge?.copyWith(color: tokens.mutedText)),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const _AboutAppIcon(),
            const SizedBox(width: AppSpacing.regular),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('统一阅读', style: text.titleLarge),
                  const SizedBox(height: AppSpacing.unit),
                  Text('版本 ${widget.appVersion}', style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
                ],
              ),
            ),
            if (!tv)
              TextButton.icon(
                key: const Key('about-action-update'),
                onPressed: _checkingForUpdate ? null : _checkForUpdate,
                style: TextButton.styleFrom(minimumSize: const Size(0, AppSpacing.minimumTouchTarget)),
                icon: _checkingForUpdate
                    ? const SizedBox.square(dimension: 18, child: MotionCircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded, size: 19),
                label: Text(_checkingForUpdate ? '正在检查…' : '检查更新'),
              ),
          ],
        ),
        if (tv) ...[
          Padding(
            padding: const EdgeInsets.all(AppSpacing.unit),
            child: TvSettingTile(
              key: const Key('about-action-update'),
              icon: Icons.system_update_alt_rounded,
              title: _checkingForUpdate ? '正在检查更新…' : '检查更新',
              onPressed: _checkForUpdate,
            ),
          ),
          for (final item in directories) row(item),
        ],
        if (!tv) heading('交流与支持'),
        if (!tv) row(contact),
        if (!tv)
          _AboutSettingsRow(
            item: const _AboutItem(id: 'github', title: 'GitHub 仓库', icon: Icons.code_rounded),
            onPressed: widget.onOpenRepository,
            external: true,
            subtitle: githubRepositoryUrl,
          ),
        if (!tv) heading('协议与许可'),
        for (final item in documents) row(item),
        if (tv) ...[
          row(contact),
          TextButton.icon(
            key: const Key('about-github-repository'),
            onPressed: widget.onOpenRepository,
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('GitHub 仓库\n$githubRepositoryUrl', textAlign: TextAlign.center),
          ),
        ],
        if (!tv && directories.isNotEmpty) ...[
          Divider(height: AppSpacing.section, color: tokens.divider),
          ExpansionTile(
            key: const Key('about-data-directories'),
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            leading: Icon(Icons.folder_outlined, size: 21, color: tokens.mutedText),
            title: Text('数据目录', style: text.bodyLarge),
            children: [for (final item in directories) row(item)],
          ),
        ],
      ],
    );
  }
}

class _AboutSettingsRow extends StatelessWidget {
  const _AboutSettingsRow({required this.item, required this.onPressed, this.external = false, this.subtitle});

  final _AboutItem item;
  final VoidCallback onPressed;
  final bool external;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tokens = AppThemeTokens.of(context);
    final key = Key(item.id == 'github' ? 'about-github-repository' : 'about-action-${item.id}');
    if (TvModeScope.isEnabled(context)) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.unit),
        child: TvSettingTile(key: key, icon: item.icon, title: item.title, onPressed: onPressed),
      );
    }
    return ListTile(
      key: key,
      contentPadding: EdgeInsets.zero,
      minLeadingWidth: 21,
      horizontalTitleGap: AppSpacing.regular,
      leading: Icon(item.icon, color: tokens.mutedText, size: 21),
      title: Text(item.title, style: text.bodyLarge),
      subtitle: subtitle == null ? null : Text(subtitle!, style: text.bodySmall?.copyWith(color: tokens.mutedText)),
      trailing: Icon(external ? Icons.open_in_new_rounded : Icons.chevron_right_rounded, color: tokens.mutedText, size: external ? 17 : 21),
      onTap: onPressed,
    );
  }
}

class _AboutItem {
  const _AboutItem({required this.id, required this.title, required this.icon});

  final String id;
  final String title;
  final IconData icon;
}
