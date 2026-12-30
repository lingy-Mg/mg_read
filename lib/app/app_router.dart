/// MgRead 声明式路由与顶层页面过渡。
///
/// 职责：
/// - 将稳定路由参数映射为页面。
/// - 仅为顶层目的地提供可被返回打断的空间过渡。
/// - TV 顶层页面支持触屏横滑切换外栏标签，详情与弹窗保留自己的手势。
///
/// 注意：
/// - 路由不携带可变依赖或内容正文。
/// - 系统减少动态效果时过渡必须立即完成。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mg_read/features/local_import/presentation/local_import_page.dart';
import 'package:mg_read/features/local_import/presentation/local_document_detail_page.dart';
import 'dart:async';
import 'dart:io';
import 'package:mg_read/shared/presentation/app_navigation_activity.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/app/app_source_launch_callbacks.dart';
import 'package:mg_read/app/app_top_level_transition.dart';
import 'package:mg_read/shared/presentation/theme/app_theme_mode_scope.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';

import 'package:mg_read/features/cache/presentation/cache_management_page.dart';
import 'package:mg_read/features/media/application/source_video_player_launcher.dart';
import 'package:mg_read/features/media/presentation/source_video_downloads_page.dart';
import 'package:mg_read/features/diagnostics/presentation/diagnostics_viewer_page.dart';

import 'package:mg_read/features/discovery/presentation/source_preview_page.dart';
import 'package:mg_read/features/discovery/presentation/discovery_destination_page.dart';
import 'package:mg_read/features/discovery/presentation/search_page.dart';
import 'package:mg_read/features/app_update/application/github_apk_update.dart';
import 'package:mg_read/features/app_update/presentation/github_apk_update_prompt.dart';
import 'package:mg_read/features/library/presentation/library_page.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';
import 'package:mg_read/features/library/presentation/private_library_page.dart';
import 'package:mg_read/features/library/presentation/reading_history_page.dart';
import 'package:mg_read/features/import_export/presentation/import_export_page.dart';
import 'package:mg_read/features/lan_sync/presentation/lan_sync_page.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_page.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_remote_shortcut.dart';

import 'package:mg_read/features/plugins/presentation/plugin_runtime_status_page.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_health_page.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_source_detail_page.dart';
import 'package:mg_read/features/plugins/presentation/source_verification_page.dart';
import 'package:mg_read/features/profile/presentation/about_page.dart';
import 'package:mg_read/features/profile/presentation/about_item_page.dart';
import 'package:mg_read/features/profile/application/app_version.dart';
import 'package:mg_read/features/profile/presentation/feedback_page.dart';
import 'package:mg_read/features/profile/presentation/edit_profile_page.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/features/source_account/application/source_account.dart';
import 'package:mg_read/features/source_account/presentation/account_navigation.dart';
import 'package:mg_read/features/source_account/presentation/account_header.dart';
import 'package:mg_read/features/source_account/presentation/account_destination.dart';
import 'package:mg_read/features/profile/application/profile_reading_stats_loader.dart';
import 'package:mg_read/features/profile/application/profile_identity_store.dart';
import 'package:mg_read/features/profile/domain/profile_identity.dart';
import 'package:mg_read/features/profile/presentation/profile_setting_placeholder_page.dart';
import 'package:mg_read/features/reader/presentation/reader_destination_page.dart';

import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_tab_swipe_navigation.dart';

part 'app_router.g.dart';

/// Owns imperative overlays that cannot use a route-builder [BuildContext].
final GlobalKey<NavigatorState> appRootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'mgReadRootNavigator');

/// Gives page-owned [PopScope] handlers first chance to consume a back action.
///
/// Discovery uses this for its in-page category stack. A page may report that
/// it handled back without changing the GoRouter location, so the global
/// keyboard and mouse handlers must use `maybePop` instead of `router.pop()`.
Future<bool> popApplicationRoute() async {
  final NavigatorState? navigator = appRootNavigatorKey.currentState;
  if (navigator == null) return false;
  return navigator.maybePop();
}

/// Supplies the declarative application router and disposes it with the app.
final appRouterProvider = Provider<GoRouter>((Ref ref) {
  final diagnostics = ref.watch(diagnosticsManagerProvider);
  final GoRouter router = GoRouter(
    navigatorKey: appRootNavigatorKey,
    observers: [ref.read(appNavigationActivityProvider)],
    routes: [
      ...$appRoutes,
      GoRoute(
        path: '/source-account/:source/:item',
        pageBuilder: (context, state) {
          final callbacks = _sourceLaunchCallbacks(context);
          return _topLevelDestinationPage(
            context: context,
            state: state,
            child: AccountDestination(
              sourceId: state.pathParameters['source']!,
              itemId: state.pathParameters['item']!,
              onTextChapterRequested: callbacks.bookChapter,
              onComicChapterRequested: callbacks.bookChapter,
              onAudioChapterRequested: callbacks.audioChapter,
              onVideoEpisodeRequested: callbacks.videoEpisode,
              onNavigate: (destination) => _goToDestination(context, destination),
            ),
          );
        },
      ),
      // Old links should also build Discovery underneath Search.
      GoRoute(
        path: '/search',
        redirect: (_, state) => state.uri.replace(path: const SearchRoute().location).toString(),
      ),
    ],
    errorBuilder: (BuildContext context, GoRouterState state) {
      return const _UnknownRoutePage();
    },
  );
  String? previousRoute;
  void reportRoute() {
    final nextRoute = _stableRouteName(router.routerDelegate.currentConfiguration.uri);
    if (nextRoute == previousRoute) return;
    try {
      diagnostics.emit(
        AppDiagnosticEvents.routeChanged,
        attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
          'fromRoute': previousRoute == null ? DiagnosticValue.nullValue : DiagnosticValue.string(previousRoute!),
          'toRoute': DiagnosticValue.string(nextRoute),
          'navigationType': DiagnosticValue.string(previousRoute == null ? 'initial' : 'routeUpdate'),
        }),
      );
    } catch (_) {
      // Routing remains available if diagnostics is closing or unavailable.
    }
    previousRoute = nextRoute;
  }

  router.routerDelegate.addListener(reportRoute);
  reportRoute();
  ref.onDispose(() {
    router.routerDelegate.removeListener(reportRoute);
    router.dispose();
  });
  return router;
});

String _stableRouteName(Uri uri) {
  final segments = uri.pathSegments;
  if (segments.isEmpty) return 'library';
  return switch (segments.first) {
    'discover' when segments.length > 1 && segments[1] == 'search' => 'search',
    'discover' => 'discovery',
    'source-account' => 'source.account',
    'reader' => 'reader',
    'private-library' => 'library.private',
    'reading-history' => 'library.readingHistory',
    'profile' when segments.length > 2 && segments[1] == 'about' => 'profile.about.${segments[2]}',
    'profile' when segments.length > 1 && segments[1] == 'about' => 'profile.about',
    'profile' when segments.length > 1 && segments[1] == 'feedback' => 'profile.feedback',
    'profile' when segments.length > 1 && segments[1] == 'edit' => 'profile.edit',
    'profile' when segments.length > 2 && segments[1] == 'plugins' => 'profile.plugins.${segments[2]}',
    'profile' when segments.length > 1 && segments[1] == 'plugins' => 'profile.plugins',
    'profile' when segments.length > 1 && segments[1] == 'plugin-cache' => 'profile.pluginCache',
    'profile' when segments.length > 1 && segments[1] == 'import-export' => 'profile.importExport',
    'profile' when segments.length > 1 && segments[1] == 'diagnostics' => 'profile.diagnostics',
    'profile' when segments.length > 2 && segments[1] == 'settings' => 'profile.settings.${segments[2]}',
    'profile' => 'profile',
    _ => 'unknown',
  };
}

void _goToDestination(BuildContext context, AppNavigationDestination destination) {
  switch (destination) {
    case AppNavigationDestination.home:
      const LibraryRoute().go(context);
      return;
    case AppNavigationDestination.discover:
      const DiscoveryRoute().go(context);
      return;
    case AppNavigationDestination.profile:
      const ProfileRoute().go(context);
      return;
  }
}

AppSourceLaunchCallbacks _sourceLaunchCallbacks(BuildContext context) =>
    AppSourceLaunchCallbacks(context, navigatorKey: appRootNavigatorKey);

Page<void> _topLevelDestinationPage({required BuildContext context, required GoRouterState state, required Widget child}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    transitionDuration: AppMotion.effectiveDuration(context, AppMotion.destinationTransition),
    reverseTransitionDuration: AppMotion.effectiveDuration(context, AppMotion.destinationReverseTransition),
    child: TvTabSwipeNavigation(
      selected: switch (state.matchedLocation) {
        '/discover' => AppNavigationDestination.discover,
        '/profile' => AppNavigationDestination.profile,
        _ => AppNavigationDestination.home,
      },
      onSelected: (destination) => _goToDestination(context, destination),
      child: SourceAccountNavigation(
        selectedSource: state.pathParameters['source'],
        selectedId: state.pathParameters['item'],
        child: child,
      ),
    ),
    transitionsBuilder: (BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
        AppTopLevelTransition(animation: animation, child: child),
  );
}

/// The local-library landing route.
@TypedGoRoute<LibraryRoute>(path: '/')
class LibraryRoute extends GoRouteData with $LibraryRoute {
  /// Creates the library landing route.
  const LibraryRoute();

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final AppSourceLaunchCallbacks callbacks = _sourceLaunchCallbacks(context);
    return _topLevelDestinationPage(
      context: context,
      state: state,
      child: LibraryPage(
        callbacks: LibraryHomeCallbacks(onSearch: () => const SearchRoute(preferVideoSources: true).push<void>(context)),
        onDestinationRequested: (AppNavigationDestination destination) {
          _goToDestination(context, destination);
        },
        onReaderRequested: (String bookId) {
          ReaderRoute(bookId: bookId).push(context);
        },
        onAudioChapterRequested: callbacks.audioChapter,
        onVideoEpisodeRequested: callbacks.videoEpisode,
        onPrivacyLibraryRequested: () {
          const PrivateLibraryRoute().push(context);
        },
        onReadingHistoryRequested: () {
          const ReadingHistoryRoute().push(context);
        },
        onManageSourcesRequested: () {
          const PluginCenterRoute().push(context);
        },
        onImportLocalRequested: () => const LocalImportRoute().push(context),
        onDiagnosticsRequested: () => const DiagnosticsRoute().push(context),
        onLocalDocumentRequested: (id) => LocalDocumentDetailRoute(itemId: id).push(context),
      ),
    );
  }
}

/// Privacy-only bookshelf reached from the library overflow menu.
@TypedGoRoute<PrivateLibraryRoute>(path: '/private-library')
class PrivateLibraryRoute extends GoRouteData with $PrivateLibraryRoute {
  const PrivateLibraryRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) => PrivateLibraryPage(
    onBackRequested: () => _returnToLibrary(context),
    onDestinationRequested: (destination) => _goToDestination(context, destination),
    onReaderRequested: (bookId) => ReaderRoute(bookId: bookId).push(context),
  );
}

/// Reading history reached from the library overflow menu.
@TypedGoRoute<ReadingHistoryRoute>(path: '/reading-history')
class ReadingHistoryRoute extends GoRouteData with $ReadingHistoryRoute {
  const ReadingHistoryRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return ReadingHistoryPage(
      onBackRequested: () => _returnToLibrary(context),
      onReaderRequested: (String bookId) => ReaderRoute(bookId: bookId).push(context),
      onAudioChapterRequested: _sourceLaunchCallbacks(context).audioChapter,
      onVideoEpisodeRequested: _sourceLaunchCallbacks(context).videoEpisode,
    );
  }
}

/// Search belongs to Discovery. TV shortcuts can still prefer video on entry.
class SearchRoute extends GoRouteData with $SearchRoute {
  const SearchRoute({this.sourceId, this.preferVideoSources = false});

  final String? sourceId;
  final bool preferVideoSources;

  @override
  Widget build(BuildContext context, GoRouterState state) => buildContent(context);

  /// Shares reader/player wiring with the route-local source preview.
  Widget buildContent(BuildContext context) {
    final AppSourceLaunchCallbacks callbacks = _sourceLaunchCallbacks(context);
    return SearchPage(
      initialSourceId: sourceId,
      preferVideoSources: preferVideoSources && TvModeScope.isEnabled(context),
      onSourceManagementRequested: () {
        const PluginCenterRoute().push(context);
      },
      onTextChapterRequested: callbacks.bookChapter,
      onComicChapterRequested: callbacks.bookChapter,
      onAudioChapterRequested: callbacks.audioChapter,
      onVideoEpisodeRequested: callbacks.videoEpisode,
    );
  }
}

/// Runtime-backed discovery route reached from the shared bottom navigation.
@TypedGoRoute<DiscoveryRoute>(
  path: '/discover',
  routes: <TypedRoute<RouteData>>[TypedGoRoute<SearchRoute>(path: 'search')],
)
class DiscoveryRoute extends GoRouteData with $DiscoveryRoute {
  /// Creates the mobile-first discovery destination.
  const DiscoveryRoute();

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return _topLevelDestinationPage(context: context, state: state, child: buildContent(context));
  }

  /// Shares reader/player wiring with the route-local source preview.
  Widget buildContent(BuildContext context, {ValueChanged<String?>? onSearchRequested}) {
    final AppSourceLaunchCallbacks callbacks = _sourceLaunchCallbacks(context);
    return DiscoveryDestinationPage(
      onDestinationRequested: (AppNavigationDestination destination) {
        _goToDestination(context, destination);
      },
      onSearchRequested:
          onSearchRequested ??
          (String? sourceId) {
            SearchRoute(sourceId: sourceId).push<void>(context);
          },
      onSourceManagementRequested: () {
        const PluginCenterRoute().push(context);
      },
      onTextChapterRequested: callbacks.bookChapter,
      onComicChapterRequested: callbacks.bookChapter,
      onAudioChapterRequested: callbacks.audioChapter,
      onVideoEpisodeRequested: callbacks.videoEpisode,
    );
  }
}

/// The visual profile/settings route reached from the shared mobile nav.
@TypedGoRoute<ProfileRoute>(
  path: '/profile',
  routes: <TypedRoute<RouteData>>[
    TypedGoRoute<EditProfileRoute>(path: 'edit'),
    TypedGoRoute<AboutRoute>(
      path: 'about',
      routes: <TypedRoute<RouteData>>[TypedGoRoute<AboutItemRoute>(path: ':itemId')],
    ),
    TypedGoRoute<FeedbackRoute>(path: 'feedback'),
    TypedGoRoute<PluginCenterRoute>(path: 'plugins'),
    TypedGoRoute<PluginRuntimeHealthRoute>(path: 'plugins/status'),
    TypedGoRoute<PluginSourceVerificationRoute>(path: 'plugins/verify'),
    TypedGoRoute<PluginSourceDetailRoute>(path: 'plugins/:pluginId'),
    TypedGoRoute<PluginCacheRoute>(path: 'plugin-cache'),
    TypedGoRoute<ImportExportRoute>(path: 'import-export'),
    TypedGoRoute<DiagnosticsRoute>(path: 'diagnostics'),
    TypedGoRoute<ProfileSettingPlaceholderRoute>(path: 'settings/:settingId'),
  ],
)
class ProfileRoute extends GoRouteData with $ProfileRoute {
  /// Creates the local profile route.
  const ProfileRoute();

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return _topLevelDestinationPage(
      context: context,
      state: state,
      child: Consumer(
        builder: (BuildContext context, WidgetRef ref, Widget? child) {
          final hasSourceAccount = ref.watch(sourceAccountProvider) != null;
          final stats = hasSourceAccount ? null : ref.watch(profileReadingStatsProvider).asData?.value;
          final identity = ref.watch(profileIdentityProvider).asData?.value ?? ProfileIdentity.defaults;
          final appVersion = ref.watch(appVersionProvider).asData?.value ?? unavailableAppVersion;
          return ProfilePage(
            accountHeader: hasSourceAccount ? const SourceAccountHeader() : null,
            readingStats: stats,
            profileIdentity: identity,
            appVersion: appVersion,
            onToggleTheme: () {
              AppThemeModeScope.of(context).onToggleTheme(Theme.of(context).brightness);
            },
            onEditRequested: () {
              const EditProfileRoute().push(context);
            },
            onDestinationRequested: (AppNavigationDestination destination) {
              _goToDestination(context, destination);
            },
            onAboutRequested: () {
              const AboutRoute().push(context);
            },
            onFeedbackRequested: () {
              const FeedbackRoute().push(context);
            },
            onPluginCenterRequested: () {
              const PluginCenterRoute().push(context);
            },
            onPluginCacheRequested: () {
              const PluginCacheRoute().push(context);
            },
            onVideoDownloadsRequested: () => _openVideoDownloads(context),
            tvRemoteShortcut: Platform.isAndroid || Platform.isIOS ? const CompanionRemoteShortcut() : null,
            onImportExportRequested: () {
              const ImportExportRoute().push(context);
            },
            onLanSyncRequested: () {
              const ProfileSettingPlaceholderRoute(settingId: 'data-backup').push(context);
            },
            onPendingSettingRequested: (String settingId) {
              ProfileSettingPlaceholderRoute(settingId: settingId).push(context);
            },
            onDiagnosticsRequested: () {
              const DiagnosticsRoute().push(context);
            },
          );
        },
      ),
    );
  }
}

/// Edits the profile card's local-only display identity.
class EditProfileRoute extends GoRouteData with $EditProfileRoute {
  const EditProfileRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return EditProfilePage(onBackRequested: () => _returnToProfile(context));
  }
}

/// The profile-owned about surface.
class AboutRoute extends GoRouteData with $AboutRoute {
  const AboutRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    final canOpenDataDirectories = Platform.isWindows || Platform.isMacOS;
    return Consumer(
      builder: (BuildContext context, WidgetRef ref, Widget? child) => AboutPage(
        appVersion: ref.watch(appVersionProvider).asData?.value ?? unavailableAppVersion,
        onBackRequested: () => _returnToProfile(context),
        onDestinationRequested: (AppNavigationDestination destination) {
          _goToDestination(context, destination);
        },
        onItemRequested: (String itemId) {
          AboutItemRoute(itemId: itemId).push(context);
        },
        resolveAppDataDirectory: canOpenDataDirectories ? getApplicationSupportDirectory : null,
        onOpenRuntimeDataDirectory: canOpenDataDirectories ? () => ref.read(pluginRuntimePrivateDirectoryProvider.notifier).open() : null,
        onCheckForUpdate: () => ref.read(githubApkUpdateCoordinatorProvider).checkForUpdate(force: true),
        onInstallUpdate: (GitHubApkRelease release) => showGitHubApkUpdateInstallProgress(
          context,
          (onProgress) => ref.read(githubApkUpdateCoordinatorProvider).install(release, onProgress: onProgress),
        ),
      ),
    );
  }
}

/// A completed third-level page under the profile's about page.
class AboutItemRoute extends GoRouteData with $AboutItemRoute {
  const AboutItemRoute({required this.itemId});

  final String itemId;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return Consumer(
      builder: (BuildContext context, WidgetRef ref, Widget? child) => AboutItemPage(
        itemId: itemId,
        appVersion: ref.watch(appVersionProvider).asData?.value ?? unavailableAppVersion,
        onBackRequested: () {
          if (context.canPop()) {
            context.pop();
            return;
          }
          const AboutRoute().go(context);
        },
        onFeedbackRequested: () {
          const FeedbackRoute().push(context);
        },
      ),
    );
  }
}

/// The profile-owned local-only feedback form.
class FeedbackRoute extends GoRouteData with $FeedbackRoute {
  const FeedbackRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return FeedbackPage(
      onBackRequested: () => _returnToProfile(context),
      onDestinationRequested: (AppNavigationDestination destination) {
        _goToDestination(context, destination);
      },
    );
  }
}

/// Runtime-backed data-source management reached from profile settings.
class PluginCenterRoute extends GoRouteData with $PluginCenterRoute {
  const PluginCenterRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return PluginRuntimeStatusPage(
      onBackRequested: () => _returnToProfile(context),
      onDestinationRequested: (AppNavigationDestination destination) {
        _goToDestination(context, destination);
      },
      onDiscoverSource: (pluginId) => _openSourcePreview(context, pluginId, search: false),
      onSearchSource: (pluginId) => _openSourcePreview(context, pluginId, search: true),
      onSourcePressed: (String pluginId) {
        PluginSourceDetailRoute(pluginId: pluginId).push(context);
      },
      onDiagnosticsRequested: () => const DiagnosticsRoute().push<void>(context),
      onCacheRequested: () => const PluginCacheRoute().push<void>(context),
      onRuntimeStatusRequested: () {
        const PluginRuntimeHealthRoute().push(context);
      },
      onVerifyAllRequested: () {
        const PluginSourceVerificationRoute().push(context);
      },
    );
  }
}

/// Production App self-check for one enabled source or every enabled source.
class PluginSourceVerificationRoute extends GoRouteData with $PluginSourceVerificationRoute {
  const PluginSourceVerificationRoute({this.pluginId});

  final String? pluginId;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return SourceVerificationPage(
      pluginId: pluginId,
      onSourceRequested: (id) => PluginSourceDetailRoute(pluginId: id).push<void>(context),
      onBackRequested: () {
        if (context.canPop()) {
          context.pop();
          return;
        }
        const PluginCenterRoute().go(context);
      },
    );
  }
}

/// Runtime-owned Node and data-source health overview.
class PluginRuntimeHealthRoute extends GoRouteData with $PluginRuntimeHealthRoute {
  const PluginRuntimeHealthRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return PluginRuntimeHealthPage(
      onSourceVerificationRequested: () => const PluginSourceVerificationRoute().push<void>(context),
      onBackRequested: () {
        if (context.canPop()) {
          context.pop();
          return;
        }
        const PluginCenterRoute().go(context);
      },
    );
  }
}

/// Runtime-backed detail for one data-source projection.
class PluginSourceDetailRoute extends GoRouteData with $PluginSourceDetailRoute {
  const PluginSourceDetailRoute({required this.pluginId});

  final String pluginId;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return PluginRuntimeSourceDetailPage(
      pluginId: pluginId,
      onDiscoverSource: (id) => _openSourcePreview(context, id, search: false),
      onSearchSource: (id) => _openSourcePreview(context, id, search: true),
      onVerificationRequested: (String pluginId) {
        PluginSourceVerificationRoute(pluginId: pluginId).push(context);
      },
      onBackRequested: () {
        if (context.canPop()) {
          context.pop();
          return;
        }
        const PluginCenterRoute().go(context);
      },
    );
  }
}

/// Unified cache maintenance reached from profile settings.
class PluginCacheRoute extends GoRouteData with $PluginCacheRoute {
  const PluginCacheRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return CacheManagementPage(
      onBackRequested: () => _returnToProfile(context),
      onVideoDownloadsRequested: () => _openVideoDownloads(context),
      onDestinationRequested: (AppNavigationDestination destination) {
        _goToDestination(context, destination);
      },
    );
  }
}

Future<void> _openVideoDownloads(BuildContext context) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => const SourceVideoDownloadsPage(onPlay: openCachedSourceVideoPlayer, onPlayTorrent: openTorrentVideoPlayer),
  ),
);

/// Selective local import/export reached from profile settings.
class ImportExportRoute extends GoRouteData with $ImportExportRoute {
  const ImportExportRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return ImportExportPage(onBackRequested: () => _returnToProfile(context));
  }
}

/// Dedicated diagnostics viewer reached from profile tools.
class DiagnosticsRoute extends GoRouteData with $DiagnosticsRoute {
  const DiagnosticsRoute();

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return DiagnosticsViewerPage(
      onSourceVerificationRequested: () => const PluginSourceVerificationRoute().push<void>(context),
      onRuntimeHealthRequested: () => const PluginRuntimeHealthRoute().push<void>(context),
      onBackRequested: () => _returnToProfile(context),
      onDestinationRequested: (AppNavigationDestination destination) {
        _goToDestination(context, destination);
      },
    );
  }
}

/// Setting categories and detail pages share stable URLs and push one level at a time.
class ProfileSettingPlaceholderRoute extends GoRouteData with $ProfileSettingPlaceholderRoute {
  const ProfileSettingPlaceholderRoute({required this.settingId});

  final String settingId;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    if (settingId == 'data-backup') {
      return LanSyncPage(
        onBackRequested: () => _returnToProfile(context),
        onDestinationRequested: (AppNavigationDestination destination) {
          _goToDestination(context, destination);
        },
      );
    }
    if (settingId == 'tv-companion') return CompanionPage(onBackRequested: () => _returnToProfile(context));
    return ProfileSettingPlaceholderPage(
      settingId: settingId,
      onBackRequested: () => _returnToProfile(context),
      onSettingRequested: (id) {
        switch (id) {
          case 'source-management':
            const PluginCenterRoute().push(context);
          case 'downloads-cache':
            const PluginCacheRoute().push(context);
          case 'import-export':
            const ImportExportRoute().push(context);
          case 'diagnostics':
            const DiagnosticsRoute().push(context);
          default:
            ProfileSettingPlaceholderRoute(settingId: id).push(context);
        }
      },
      onDestinationRequested: (AppNavigationDestination destination) {
        _goToDestination(context, destination);
      },
    );
  }
}

void _returnToProfile(BuildContext context) {
  if (context.canPop()) {
    context.pop();
    return;
  }
  const ProfileRoute().go(context);
}

void _returnToLibrary(BuildContext context) {
  if (context.canPop()) {
    context.pop();
    return;
  }
  const LibraryRoute().go(context);
}

/// A reader intent route carrying only the host-owned stable book identifier.
///
/// The destination resolves [bookId] through the app-owned reader launcher;
/// source data, content, and state-store dependencies never travel in a route.
@TypedGoRoute<ReaderRoute>(path: '/reader/:bookId')
class ReaderRoute extends GoRouteData with $ReaderRoute {
  /// Creates an intent to open a reader session for [bookId].
  const ReaderRoute({required this.bookId});

  /// Stable host-owned library identifier, never source content or a URL.
  final String bookId;

  @override
  Widget build(BuildContext context, GoRouterState state) {
    return ReaderDestinationPage(bookId: bookId);
  }
}

class _UnknownRoutePage extends StatelessWidget {
  const _UnknownRoutePage();

  @override
  Widget build(BuildContext context) {
    return MotionScaffold(
      appBar: MotionAppBarSurface(child: AppBar(title: const Text('页面不存在'))),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('请求的页面无法打开，请返回书架后重试。', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                if (TvModeScope.isEnabled(context))
                  TvFocusable(autofocus: true, onPressed: () => _returnToLibrary(context), child: Text(context.canPop() ? '返回上一页' : '返回书架'))
                else
                  FilledButton(onPressed: () => _returnToLibrary(context), child: Text(context.canPop() ? '返回上一页' : '返回书架')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Owns a temporary source session without replacing the user's main destinations.
Future<void> _openSourcePreview(BuildContext context, String pluginId, {required bool search}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => SourcePreviewPage(
        sourceId: pluginId,
        initiallySearch: search,
        discoveryBuilder: (previewContext, openSearch) =>
            const DiscoveryRoute().buildContent(previewContext, onSearchRequested: (_) => openSearch()),
        searchBuilder: (previewContext) => SearchRoute(sourceId: pluginId).buildContent(previewContext),
      ),
    ),
  );
}

@TypedGoRoute<LocalImportRoute>(path: '/local-import')
class LocalImportRoute extends GoRouteData with $LocalImportRoute {
  const LocalImportRoute();
  @override
  Widget build(BuildContext context, GoRouterState state) =>
      LocalImportPage(onReaderRequested: (id) => ReaderRoute(bookId: id).push(context));
}

@TypedGoRoute<LocalDocumentDetailRoute>(path: '/local-document/:itemId')
class LocalDocumentDetailRoute extends GoRouteData with $LocalDocumentDetailRoute {
  const LocalDocumentDetailRoute({required this.itemId});
  final String itemId;
  @override
  Widget build(BuildContext context, GoRouterState state) => LocalDocumentDetailPage(
    itemId: itemId,
    importPageBuilder: (_) => LocalImportPage(onReaderRequested: (id) => ReaderRoute(bookId: id).push(context)),
    onBackRequested: () => _returnToLibrary(context),
    onReaderRequested: (id) => ReaderRoute(bookId: id).push(context),
  );
}
