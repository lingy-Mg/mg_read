/// “我的”按使用场景组合目录。普通模式提供常用操作，TV 使用同一目录和路由回调。
/// 根页面不读取持久化数据，不持有显示模式副本。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';
import 'package:mg_read/features/profile/presentation/profile_settings_catalog.dart';
import 'package:mg_read/features/profile/presentation/tv_profile_page.dart';
import 'package:mg_read/features/profile/domain/profile_identity.dart';
import 'package:mg_read/features/profile/domain/profile_reading_stats.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_overview_card.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_settings_list.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/app_page_backdrop.dart';
import 'package:mg_read/shared/presentation/widgets/app_page_title.dart';

class ProfilePage extends StatefulWidget {
  /// Creates the profile page and delegates root navigation to the app layer.
  const ProfilePage({
    this.onDestinationRequested,
    this.onToggleTheme,
    this.onAboutRequested,
    this.onFeedbackRequested,
    this.onPluginCenterRequested,
    this.onPluginCacheRequested,
    this.onVideoDownloadsRequested,
    this.tvRemoteShortcut,
    this.onImportExportRequested,
    this.onLanSyncRequested,
    this.onPendingSettingRequested,
    this.onDiagnosticsRequested,
    this.onEditRequested,
    this.accountHeader,
    required this.appVersion,
    this.profileIdentity = ProfileIdentity.defaults,
    this.readingStats,
    super.key,
  });

  final ValueChanged<AppNavigationDestination>? onDestinationRequested;

  /// Test-friendly override for the app-level temporary theme action.
  final VoidCallback? onToggleTheme;

  final VoidCallback? onAboutRequested;
  final VoidCallback? onFeedbackRequested;
  final VoidCallback? onPluginCenterRequested;
  final VoidCallback? onPluginCacheRequested;
  final VoidCallback? onVideoDownloadsRequested;
  final Widget? tvRemoteShortcut;
  final VoidCallback? onImportExportRequested;
  final VoidCallback? onLanSyncRequested;
  final ValueChanged<String>? onPendingSettingRequested;
  final VoidCallback? onDiagnosticsRequested;
  final VoidCallback? onEditRequested;
  final Widget? accountHeader;
  final String appVersion;
  final ProfileIdentity profileIdentity;

  /// Local Content Library totals when this page is created by the app route.
  final ProfileReadingStats? readingStats;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final ScrollController _scrollController = ScrollController();
  String? _actionFeedback;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = ProfileViewData(widget.profileIdentity, widget.readingStats, hasSourceAccount: widget.accountHeader != null);
    final mode = TvModeScope.maybeOf(context);
    if (mode?.enabled ?? false) {
      return TvProfilePage(
        appVersion: widget.appVersion,
        onDestinationRequested: _handleDestinationSelected,
        onSettingRequested: _handleSettingsItemPressed,
        data: data,
        onEditRequested: widget.onEditRequested,
        accountHeader: widget.accountHeader,
        showDownloads: widget.onVideoDownloadsRequested != null,
      );
    }
    final overview = ProfileOverviewCard(
      showIdentity: widget.accountHeader == null,
      data: data,
      onEdit: widget.onEditRequested ?? _showUnavailableMessage,
      actions: [
        ProfileQuickAction(
          key: const Key('profile-quick-sources'),
          icon: Icons.extension_outlined,
          label: '数据源',
          onPressed: () => _handleSettingsItemPressed(ProfileSettingsCatalog.sourceManagement),
        ),
        ProfileQuickAction(
          key: const Key('profile-quick-sync'),
          icon: Icons.sync_rounded,
          label: ProfileSettingsCatalog.sync.title,
          onPressed: () => _handleSettingsItemPressed(ProfileSettingsCatalog.sync),
        ),
        if (mode != null)
          ProfileQuickAction(
            key: const Key('profile-quick-tv'),
            icon: Icons.tv_rounded,
            label: 'TV 模式',
            onPressed: () => mode.onChanged(true),
          ),
      ],
    );
    final summary = widget.accountHeader == null
        ? overview
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              widget.accountHeader!,
              const SizedBox(height: AppSpacing.comfortable),
              const _ProfileSectionTitle(title: '本机阅读'),
              const SizedBox(height: AppSpacing.comfortable / 2),
              overview,
            ],
          );
    final settings = [
      ..._settingsGroup('使用偏好', ProfileSettingsCatalog.preferences),
      const SizedBox(height: AppSpacing.comfortable),
      ..._settingsGroup('内容与设备', ProfileSettingsCatalog.management),
    ];
    final support = _settingsGroup('系统与支持', [ProfileSettingsCatalog.advanced, ...ProfileSettingsCatalog.support(widget.appVersion)]);

    return MotionScaffold(
      extendBody: true,
      body: AppPageBackdrop(
        style: AppPageBackdropStyle.profile,
        child: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final split = constraints.maxWidth >= 900 && MediaQuery.textScalerOf(context).scale(1) <= 1.3;
              final bool useWidePagePadding = constraints.maxWidth >= AppSpacing.compactLayoutBreakpoint;
              final double pagePadding = useWidePagePadding ? AppSpacing.widePagePadding : AppSpacing.compactPagePadding;
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: AppSpacing.contentMaxWidth),
                  child: SizedBox(
                    width: double.infinity,
                    child: MotionScrollbar(
                      controller: _scrollController,
                      thumbVisibility: false,
                      thickness: AppSpacing.unit - 1,
                      radius: const Radius.circular(AppSpacing.unit - 1),
                      child: ListView(
                        key: const Key('profile-page-content'),
                        controller: _scrollController,
                        primary: false,
                        padding: EdgeInsets.fromLTRB(
                          pagePadding,
                          AppSpacing.pageHeaderTopPaddingFor(context),
                          pagePadding,
                          AppSpacing.profileContentBottomSafeDistance + MediaQuery.viewPaddingOf(context).bottom,
                        ),
                        children: <Widget>[
                          ProfileTopBar(
                            onToggleTheme: widget.onToggleTheme,
                            onVideoDownloadsRequested: widget.onVideoDownloadsRequested,
                            tvRemoteShortcut: widget.tvRemoteShortcut,
                          ),
                          const SizedBox(height: AppSpacing.compact + 2),
                          if (_actionFeedback != null) ...<Widget>[
                            const SizedBox(height: AppSpacing.regular),
                            _ProfileActionFeedback(
                              message: _actionFeedback!,
                              onDismiss: () {
                                setState(() {
                                  _actionFeedback = null;
                                });
                              },
                            ),
                          ],
                          if (split)
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      summary,
                                      const SizedBox(height: AppSpacing.comfortable),
                                      ...support,
                                    ],
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.section),
                                Expanded(
                                  flex: 6,
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: settings),
                                ),
                              ],
                            )
                          else ...[
                            summary,
                            const SizedBox(height: AppSpacing.comfortable),
                            ...settings,
                            const SizedBox(height: AppSpacing.comfortable),
                            ...support,
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: AppBottomNavigation(selected: AppNavigationDestination.profile, onSelected: _handleDestinationSelected),
      ),
    );
  }

  List<Widget> _settingsGroup(String title, List<ProfileSettingsItemViewData> items) => [
    _ProfileSectionTitle(title: title),
    const SizedBox(height: AppSpacing.comfortable / 2),
    ProfileSettingsList(items: items, onItemPressed: _handleSettingsItemPressed),
  ];

  void _handleDestinationSelected(AppNavigationDestination destination) {
    if (destination == AppNavigationDestination.profile) {
      return;
    }
    final ValueChanged<AppNavigationDestination>? destinationRequested = widget.onDestinationRequested;
    if (destinationRequested != null) {
      destinationRequested(destination);
      return;
    }
    _showUnavailableMessage();
  }

  void _showUnavailableMessage() {
    setState(() {
      _actionFeedback = '此操作尚未接入真实数据，可由后续功能替换。';
    });
  }

  void _handleSettingsItemPressed(ProfileSettingsItemViewData item) {
    final callback = switch (item.id) {
      'about' => widget.onAboutRequested,
      'feedback' => widget.onFeedbackRequested,
      'diagnostics' => widget.onDiagnosticsRequested,
      'source-management' => widget.onPluginCenterRequested,
      'downloads-cache' => widget.onPluginCacheRequested,
      'video-downloads' => widget.onVideoDownloadsRequested,
      'import-export' => widget.onImportExportRequested,
      'data-backup' => widget.onLanSyncRequested,
      _ => null,
    };
    if (callback != null) {
      callback();
      return;
    }
    final ValueChanged<String>? onPendingSettingRequested = widget.onPendingSettingRequested;
    if (onPendingSettingRequested != null) {
      onPendingSettingRequested(item.id);
      return;
    }
    _showUnavailableMessage();
  }
}

/// The profile page header with shortcuts for theme and video downloads.
class ProfileTopBar extends StatelessWidget {
  /// Creates the title and fixed-size top actions.
  const ProfileTopBar({required this.onToggleTheme, this.onVideoDownloadsRequested, this.tvRemoteShortcut, super.key});

  final VoidCallback? onToggleTheme;
  final VoidCallback? onVideoDownloadsRequested;
  final Widget? tvRemoteShortcut;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SizedBox(
      height: AppSpacing.minimumTouchTarget,
      child: Row(
        children: <Widget>[
          const Expanded(child: AppPageTitle(title: '我的')),
          if (onToggleTheme == null) const _ProfileTopBarDecoration(),
          if (onToggleTheme != null) ...<Widget>[
            _ProfileTopBarAction(
              key: const Key('theme-mode-toggle'),
              tooltip: theme.brightness == Brightness.dark ? '切换至浅色模式' : '切换至深色模式',
              onPressed: onToggleTheme!,
              icon: theme.brightness == Brightness.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            ),
          ],
          if (onVideoDownloadsRequested case final onPressed?)
            _ProfileTopBarAction(
              key: const Key('profile-video-downloads'),
              tooltip: '视频下载',
              onPressed: onPressed,
              icon: Icons.download_rounded,
            ),
          ?tvRemoteShortcut,
        ],
      ),
    );
  }
}

/// Keeps the reference header silhouette when no app theme callback is given.
class _ProfileTopBarDecoration extends StatelessWidget {
  const _ProfileTopBarDecoration();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: AppSpacing.topBarActionSize,
        height: AppSpacing.topBarActionSize,
        child: Center(
          child: Icon(Icons.dark_mode_outlined, size: AppSpacing.topBarActionIconSize, color: theme.colorScheme.onSurface),
        ),
      ),
    );
  }
}

class _ProfileTopBarAction extends StatelessWidget {
  const _ProfileTopBarAction({required this.tooltip, required this.onPressed, required this.icon, super.key});

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      button: true,
      label: tooltip,
      onTap: onPressed,
      child: MotionTooltip(
        message: tooltip,
        child: MotionMaterial(
          color: Colors.transparent,
          child: InkResponse(
            onTap: onPressed,
            excludeFromSemantics: true,
            radius: AppSpacing.topBarActionSize / 2,
            child: SizedBox(
              width: AppSpacing.topBarActionSize,
              height: AppSpacing.topBarActionSize,
              child: Center(
                child: Icon(icon, size: AppSpacing.topBarActionIconSize, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileSectionTitle extends StatelessWidget {
  const _ProfileSectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Semantics(
      header: true,
      child: Text(
        title,
        style: theme.textTheme.labelLarge?.copyWith(color: tokens.mutedText, fontWeight: FontWeight.w600, height: 1.2),
      ),
    );
  }
}

class _ProfileActionFeedback extends StatelessWidget {
  const _ProfileActionFeedback({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.accentSoft,
          borderRadius: AppRadii.control,
          border: Border.all(color: tokens.accent),
        ),
        child: Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.regular,
            top: AppSpacing.compact,
            right: AppSpacing.compact,
            bottom: AppSpacing.compact,
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.info_outline_rounded, color: tokens.accent),
              const SizedBox(width: AppSpacing.compact),
              Expanded(
                child: Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onPrimaryContainer)),
              ),
              MotionIconButtonSurface(
                child: IconButton(tooltip: '关闭提示', onPressed: onDismiss, icon: const Icon(Icons.close_rounded)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
