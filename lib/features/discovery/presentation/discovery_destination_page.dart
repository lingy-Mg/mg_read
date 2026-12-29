/// Runtime 驱动的发现页入口。
///
/// 职责：
/// - 将发现页不可变状态接线到 Runtime 内容渲染器。
/// - 将详情、书架和数据源选择委派给各自应用服务。
///
/// 注意：
/// - 页面不在 build 中进行 IO；内部层级由 controller 栈而非 GoRouter 管理。
/// - 子页面只接收其层级状态，数据源选择仅显示在顶级发现页。
/// - TV 同层分类加载时保留当前快照，使分类焦点和遥控移动持续有效。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'dart:io';
import 'tv_discovery_sources_page.dart';
import 'package:mg_read/shared/presentation/tv_source_navigation_scope.dart';

import 'source_preview_page.dart';
import 'source_debug_page.dart';
import '../application/source_login_cookies.dart';
import 'widgets/source_login_cookie_dialog.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/motion/app_content_transition.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/shared/presentation/widgets/tv_search_shortcuts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_remover.dart';
import 'package:mg_read/features/discovery/application/discovery_source_selection_store.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';
import 'package:mg_read/features/discovery/presentation/source_picker_sheet.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_top_action.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/source_account/application/source_account.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/source_branding.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/app_page_title.dart';

/// Runtime-backed discovery destination that keeps transport out of widgets.
class DiscoveryDestinationPage extends ConsumerWidget {
  const DiscoveryDestinationPage({
    required this.onDestinationRequested,
    this.onSearchRequested,
    this.onSourceManagementRequested,
    this.onTextChapterRequested,
    this.onComicChapterRequested,
    this.onAudioChapterRequested,
    this.onVideoEpisodeRequested,
    super.key,
  });

  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final ValueChanged<String?>? onSearchRequested;
  final VoidCallback? onSourceManagementRequested;
  final SourceTextChapterRequested? onTextChapterRequested;
  final SourceComicChapterRequested? onComicChapterRequested;
  final SourceAudioChapterRequested? onAudioChapterRequested;
  final SourceVideoEpisodeRequested? onVideoEpisodeRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(discoveryPageControllerProvider);
    final controller = ref.read(discoveryPageControllerProvider.notifier);
    ref.listen(discoveryPageControllerProvider, (previous, next) {
      if (next.result != null && next.error != null && next.error != previous?.error) {
        ScaffoldMessenger.of(context).showMotionSnackBar(
          context,
          SnackBar(
            content: const Text('刷新失败，已保留原有内容。'),
            action: SnackBarAction(label: '重试', onPressed: () => unawaited(controller.refresh())),
          ),
        );
      }
    });

    final selectedSource = _selectedSource(state);
    final openSearch = onSearchRequested == null ? null : () => onSearchRequested!(null);
    final outerNavigation = TvSourceNavigationScope.maybeOf(context);
    if (TvModeScope.isEnabled(context) &&
        !SourcePreviewScope.active(context) &&
        outerNavigation != null &&
        !outerNavigation.showContent &&
        outerNavigation.entries.isNotEmpty) {
      return TvDiscoverySourcesPage(
        state: state,
        onSelected: (id) => unawaited(controller.selectSource(id)),
        onDestinationRequested: onDestinationRequested,
        onRefresh: () => unawaited(controller.retry()),
        onSearch: openSearch,
        onManage: onSourceManagementRequested,
      );
    }
    if (selectedSource != null &&
        (state.result != null ||
            state.status == DiscoveryPageStatus.loadingContent ||
            state.status == DiscoveryPageStatus.failure ||
            state.status == DiscoveryPageStatus.empty)) {
      return _TvDiscoveryLifecycle(
        child: _DiscoveryRuntimeLayer(
          visualDepth: 0,
          onDestinationRequested: onDestinationRequested,
          onSearchRequested: onSearchRequested,
          onSourceManagementRequested: onSourceManagementRequested,
          onTextChapterRequested: onTextChapterRequested,
          onComicChapterRequested: onComicChapterRequested,
          onAudioChapterRequested: onAudioChapterRequested,
          onVideoEpisodeRequested: onVideoEpisodeRequested,
        ),
      );
    }

    final content = switch (state.status) {
      DiscoveryPageStatus.loadingSources => const _DiscoveryStateContent(
        key: Key('discovery-loading-sources'),
        icon: Icons.extension_rounded,
        title: '正在读取可用数据源',
        message: 'Runtime 正在返回已启用的插件列表。',
        loading: true,
      ),
      DiscoveryPageStatus.loadingContent => const _DiscoveryStateContent(
        key: Key('discovery-loading-content'),
        icon: Icons.explore_rounded,
        title: '正在加载发现内容',
        message: '插件正在生成分区、榜单和分类。',
        loading: true,
      ),
      DiscoveryPageStatus.noSources => _DiscoveryStateContent(
        key: const Key('discovery-no-sources'),
        icon: Icons.extension_off_rounded,
        title: '没有可用数据源',
        message: '请安装或启用支持小说、漫画、音频或视频的数据源。',
        actionLabel: '管理数据源',
        onAction: onSourceManagementRequested,
      ),
      DiscoveryPageStatus.empty => _DiscoveryStateContent(
        key: const Key('discovery-empty'),
        icon: Icons.inbox_outlined,
        title: '当前数据源没有发现内容',
        message: '插件返回了空分区；这不是缺失字段，也不会用演示数据替代。',
        actionLabel: '刷新',
        onAction: () => unawaited(controller.refresh()),
      ),
      DiscoveryPageStatus.failure => _DiscoveryStateContent(
        key: const Key('discovery-failure'),
        icon: Icons.error_outline_rounded,
        title: _sourceErrorTitle(state.error!),
        message: '${_sourceErrorDetail(state.error!)}\n稳定错误码：${state.error!.code.wireValue}',
        actionLabel: '重试',
        onAction: () => unawaited(controller.retry()),
      ),
      DiscoveryPageStatus.loaded => throw StateError('Handled above.'),
    };

    final tvNavigation = TvModeScope.isEnabled(context) && !SourcePreviewScope.active(context);
    final navigation = AppBottomNavigation(selected: AppNavigationDestination.discover, onSelected: onDestinationRequested);
    final page = _TvDiscoveryLifecycle(
      child: TvFocusRegion(
        child: MotionScaffold(
          extendBody: !TvModeScope.isEnabled(context),
          appBar: tvNavigation
              ? PreferredSize(
                  preferredSize: navigation.preferredSize,
                  child: Focus(canRequestFocus: false, onKeyEvent: _enterEmptyDiscovery, child: navigation),
                )
              : MotionAppBarSurface(
                  child: AppBar(
                    toolbarHeight: AppSpacing.pageHeaderHeight,
                    title: const AppPageTitle(title: '发现'),
                    actions: [
                      if (openSearch != null)
                        DiscoveryTopAction(
                          key: const Key('discovery-search-action'),
                          tooltip: '搜索',
                          icon: Icons.search_rounded,
                          onPressed: openSearch,
                        ),
                    ],
                  ),
                ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.section),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (tvNavigation && openSearch != null) ...[
                        TvDiscoverySearchAction(onPressed: openSearch),
                        const SizedBox(height: AppSpacing.section),
                      ],
                      AppContentTransition(child: content),
                    ],
                  ),
                ),
              ),
            ),
          ),
          bottomNavigationBar: TvModeScope.isEnabled(context) || SourcePreviewScope.active(context)
              ? null
              : SafeArea(
                  top: false,
                  child: AppBottomNavigation(
                    selected: AppNavigationDestination.discover,
                    onSelected: (destination) {
                      if (destination != AppNavigationDestination.discover) {
                        onDestinationRequested(destination);
                      }
                    },
                  ),
                ),
        ),
      ),
    );
    return TvSearchShortcuts(onSearch: openSearch, child: page);
  }

  // The wider management button can be horizontally closer to the tab than
  // the search action above it. Enter the first row before ordinary traversal.
  KeyEventResult _enterEmptyDiscovery(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || event.logicalKey != LogicalKeyboardKey.arrowDown) return KeyEventResult.ignored;
    final search = node.nearestScope?.traversalDescendants
        .where((candidate) => candidate.context?.findAncestorWidgetOfExactType<TvDiscoverySearchAction>() != null)
        .firstOrNull;
    if (search == null) return KeyEventResult.ignored;
    requestTvFocus(search);
    return KeyEventResult.handled;
  }
}

/// Configures TV browsing after dependency changes, outside the build phase.
class _TvDiscoveryLifecycle extends ConsumerStatefulWidget {
  const _TvDiscoveryLifecycle({required this.child});
  final Widget child;

  @override
  ConsumerState<_TvDiscoveryLifecycle> createState() => _TvDiscoveryLifecycleState();
}

class _TvDiscoveryLifecycleState extends ConsumerState<_TvDiscoveryLifecycle> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TvModeScope.isEnabled(context);
    scheduleMicrotask(() {
      if (mounted) ref.read(discoveryPageControllerProvider.notifier).configureTvMode(enabled);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Keeps one visual discovery layer bound to one controller snapshot depth.
///
/// A child layer is placed on the root Navigator only for Android's predictive
/// back preview. The controller remains the authority for document snapshots,
/// generations and final back commits.
class _DiscoveryRuntimeLayer extends ConsumerWidget {
  const _DiscoveryRuntimeLayer({
    required this.visualDepth,
    required this.onDestinationRequested,
    required this.onSearchRequested,
    required this.onSourceManagementRequested,
    required this.onTextChapterRequested,
    required this.onComicChapterRequested,
    required this.onAudioChapterRequested,
    required this.onVideoEpisodeRequested,
    this.isPredictiveBackRoute = false,
  });

  final int visualDepth;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final ValueChanged<String?>? onSearchRequested;
  final VoidCallback? onSourceManagementRequested;
  final SourceTextChapterRequested? onTextChapterRequested;
  final SourceComicChapterRequested? onComicChapterRequested;
  final SourceAudioChapterRequested? onAudioChapterRequested;
  final SourceVideoEpisodeRequested? onVideoEpisodeRequested;
  final bool isPredictiveBackRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(discoveryPageControllerProvider);
    final controller = ref.read(discoveryPageControllerProvider.notifier);
    final bookshelfMembership = ref.watch(bookshelfMembershipProvider);
    final selectedSource = _selectedSource(state);
    if (selectedSource == null) return const SizedBox.shrink();
    if (isPredictiveBackRoute && visualDepth > state.navigationDepth) {
      // A login change also revokes the routes that mirrored private pages.
      if (ModalRoute.isCurrentOf(context) == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted &&
              ModalRoute.isCurrentOf(context) == true &&
              ref.read(discoveryPageControllerProvider).navigationDepth < visualDepth) {
            Navigator.pop(context);
          }
        });
      }
      return const SizedBox.shrink();
    }

    final bool isCoveredByChild = visualDepth < state.navigationDepth;
    final retained = visualDepth < state.retainedParents.length ? state.retainedParents[visualDepth] : null;
    final PluginDiscoveryDocumentResult? displayedResult = isCoveredByChild
        ? visualDepth < state.retainedParents.length
              ? state.retainedParents[visualDepth]
              : state.previousResult
        : state.result ?? (TvModeScope.isEnabled(context) && retained?.pluginId == state.selectedSourceId ? retained : null);
    final bool isActiveLayer = !isCoveredByChild;
    final bool canNavigateBack = visualDepth > 0;

    Future<void> openContent(PluginContentSummary content) {
      final result = displayedResult;
      if (result == null) return Future<void>.value();
      final pluginId = state.selectedSourceId!;
      final saver = ref.read(discoveryBookshelfSaverProvider);
      final remover = ref.read(discoveryBookshelfRemoverProvider);
      final currentMembership = ref.read(bookshelfMembershipProvider);
      return showSourceContentDetailSheet(
        context,
        gateway: ref.read(sourceContentGatewayProvider),
        pluginId: pluginId,
        pluginVersion: selectedSource.pluginVersion,
        id: content.id,
        initialContent: content,
        initialSourceName: selectedSource.displayName,
        relatedContents: _discoveryContentSummaries(result),
        onTextChapterRequested: onTextChapterRequested,
        onComicChapterRequested: onComicChapterRequested,
        onAudioChapterRequested: onAudioChapterRequested,
        onVideoEpisodeRequested: onVideoEpisodeRequested,
        shelfState: currentMembership.contains(pluginId: pluginId, title: content.title)
            ? SourceDetailShelfState.alreadyAdded
            : SourceDetailShelfState.canAdd,
        onAddToShelf: (detail, catalog) => saver.save(source: selectedSource, detail: detail, catalog: catalog),
        onRemoveFromShelf: remover == null ? null : () => remover.remove(pluginId: pluginId, title: content.title),
        onRecommendationRequested: openContent,
      );
    }

    Future<void> manageCookies() async {
      final cookies = HgemeLoginCookies(PluginRuntime());
      final imported = await showDialog<bool>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        barrierDismissible: false,
        builder: (_) => SourceLoginCookieDialog(onCopy: cookies.copy, onImport: cookies.restore),
      );
      if (!context.mounted || imported == null) return;
      ScaffoldMessenger.of(
        context,
      ).showMotionSnackBar(context, SnackBar(content: Text(imported ? 'Cookie 已导入，登录验证成功。' : '已复制登录 Cookie，使用后请清空剪贴板。')));
      if (imported && ref.read(discoveryPageControllerProvider).selectedSourceId == HgemeLoginCookies.sourceId) {
        if (ref.read(sourceAccountProvider)?.source.id == HgemeLoginCookies.sourceId) ref.invalidate(sourceAccountProvider);
        await controller.reloadAfterAccountChange(HgemeLoginCookies.sourceId);
      }
    }

    return RuntimeDiscoveryPage(
      result: displayedResult,
      siteSessionAction:
          selectedSource.id == HgemeLoginCookies.sourceId &&
              isActiveLayer &&
              !canNavigateBack &&
              !SourcePreviewScope.active(context) &&
              (Platform.isWindows || Platform.isAndroid)
          ? TextButton.icon(
              key: const Key('discovery-site-cookies'),
              label: const Text('导入或导出登录 Cookie'),
              icon: const Icon(Icons.cookie_outlined, size: 18),
              onPressed: manageCookies,
            )
          : null,
      tvNavigation: TvModeScope.isEnabled(context) && visualDepth == 0 ? controller.tvNavigation : null,
      tvPrimaryTarget: controller.tvPrimaryTarget,
      paginationIdentity: (state.selectedSourceId, state.target, visualDepth),
      sourceName: selectedSource.displayName,
      sourceIcon: SourceIcon(
        sourceId: selectedSource.id,
        displayName: selectedSource.displayName,
        iconUrl: selectedSource.iconUrl,
        size: 18,
        borderRadius: 5,
      ),
      onDestinationRequested: onDestinationRequested,
      // The landing page searches all sources. A category starts in its own source.
      onSearchRequested: onSearchRequested == null ? null : () => onSearchRequested!(canNavigateBack ? state.selectedSourceId : null),
      onSourcePressed: () => unawaited(_selectDiscoverySource(context, ref, state, controller, onSourceManagementRequested)),
      onTabSelected: (target) =>
          unawaited(controller.tvNavigation == null ? controller.selectTab(target) : controller.selectTvFilter(target)),
      onCategorySelected: (target) => _pushCategoryRoute(context, ref, controller, target),
      isInBookshelf: (content) => bookshelfMembership.contains(pluginId: state.selectedSourceId!, title: content.title),
      onContentPressed: (content) => unawaited(openContent(content)),
      onRefreshRequested: () {
        final account = ref.exists(sourceAccountProvider) ? ref.read(sourceAccountProvider) : null;
        if (account != null && account.waiting && account.source.id == selectedSource.id && account.source.account!.usesForm) {
          unawaited(ref.read(sourceAccountProvider.notifier).refresh());
        } else {
          unawaited(controller.refresh());
        }
      },
      onLoadMore: (collection) => unawaited(controller.loadMore(collection)),
      canNavigateBack: canNavigateBack,
      onBackRequested: isPredictiveBackRoute ? () => Navigator.of(context).pop() : controller.goBack,
      loadingCollectionId: isActiveLayer ? state.loadingCollectionId : null,
      navigationDepth: visualDepth,
      allowsRoutePop: isPredictiveBackRoute,
      isContentLoading: isActiveLayer && state.status == DiscoveryPageStatus.loadingContent,
      contentIsEmpty: isActiveLayer && state.status == DiscoveryPageStatus.empty,
      contentFailureMessage: isActiveLayer && state.status == DiscoveryPageStatus.failure ? _sourceErrorTitle(state.error!) : null,
      contentFailureDetail: isActiveLayer && state.status == DiscoveryPageStatus.failure ? _sourceErrorDetail(state.error!) : null,
      contentFailureCode: isActiveLayer && state.status == DiscoveryPageStatus.failure ? state.error!.code.wireValue : null,
      contentFailureCopyPayload: isActiveLayer && state.status == DiscoveryPageStatus.failure
          ? _sourceErrorCopyPayload(source: selectedSource, error: state.error!)
          : null,
    );
  }

  void _pushCategoryRoute(BuildContext context, WidgetRef ref, DiscoveryPageController controller, String target) {
    unawaited(controller.openCategory(target));
    final int childDepth = ref.read(discoveryPageControllerProvider).navigationDepth;
    if (childDepth <= visualDepth) return;
    Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext routeContext) => UncontrolledProviderScope(
          container: ProviderScope.containerOf(context),
          child: _DiscoveryPredictiveBackChildPage(
            visualDepth: childDepth,
            onDestinationRequested: onDestinationRequested,
            onSearchRequested: onSearchRequested,
            onSourceManagementRequested: onSourceManagementRequested,
            onTextChapterRequested: onTextChapterRequested,
            onComicChapterRequested: onComicChapterRequested,
            onAudioChapterRequested: onAudioChapterRequested,
            onVideoEpisodeRequested: onVideoEpisodeRequested,
          ),
        ),
      ),
    );
  }
}

/// A locally routed child layer that lets Android preview the retained parent.
class _DiscoveryPredictiveBackChildPage extends ConsumerWidget {
  const _DiscoveryPredictiveBackChildPage({
    required this.visualDepth,
    required this.onDestinationRequested,
    required this.onSearchRequested,
    required this.onSourceManagementRequested,
    required this.onTextChapterRequested,
    required this.onComicChapterRequested,
    required this.onAudioChapterRequested,
    required this.onVideoEpisodeRequested,
  });

  final int visualDepth;
  final ValueChanged<AppNavigationDestination> onDestinationRequested;
  final ValueChanged<String?>? onSearchRequested;
  final VoidCallback? onSourceManagementRequested;
  final SourceTextChapterRequested? onTextChapterRequested;
  final SourceComicChapterRequested? onComicChapterRequested;
  final SourceAudioChapterRequested? onAudioChapterRequested;
  final SourceVideoEpisodeRequested? onVideoEpisodeRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) => PopScope<void>(
    canPop: true,
    onPopInvokedWithResult: (bool didPop, _) {
      if (didPop) ref.read(discoveryPageControllerProvider.notifier).goBack();
    },
    child: _DiscoveryRuntimeLayer(
      visualDepth: visualDepth,
      onDestinationRequested: onDestinationRequested,
      onSearchRequested: onSearchRequested,
      onSourceManagementRequested: onSourceManagementRequested,
      onTextChapterRequested: onTextChapterRequested,
      onComicChapterRequested: onComicChapterRequested,
      onAudioChapterRequested: onAudioChapterRequested,
      onVideoEpisodeRequested: onVideoEpisodeRequested,
      isPredictiveBackRoute: true,
    ),
  );
}

Future<void> _selectDiscoverySource(
  BuildContext context,
  WidgetRef ref,
  DiscoveryPageState state,
  DiscoveryPageController controller,
  VoidCallback? onSourceManagementRequested,
) async {
  final pinStore = ref.read(discoverySourceSelectionStoreProvider);
  final pinnedSourceIds = await pinStore.loadPinned();
  if (!context.mounted) return;
  final selected = await showDiscoverySourcePicker(
    context,
    sources: state.sources,
    selectedSourceId: state.selectedSourceId!,
    pinnedSourceIds: pinnedSourceIds,
    onPinChanged: (sourceId, pinned) => pinStore.setPinned(sourceId, pinned: pinned),
  );
  switch (selected) {
    case DiscoverySourceDebugRequested():
      if (!context.mounted) return;
      await showSourceDebugPage(context, gateway: ref.read(sourceContentGatewayProvider), sources: state.sources);
    case DiscoverySourceSelected(:final sourceId):
      await controller.selectSource(sourceId);
    case DiscoveryAllSourcesSelected():
      return;
    case DiscoverySourceManagementRequested():
      onSourceManagementRequested?.call();
    case DiscoverySourceWebViewActionRequested(:final sourceId, :final action):
      final source = state.sources.where((candidate) => candidate.id == sourceId).firstOrNull;
      if (source == null) return;
      try {
        await ref
            .read(pluginRuntimeGatewayProvider)
            .controlSourceWebView(
              pluginId: source.id,
              pluginName: source.displayName,
              action: switch (action) {
                DiscoverySourceWebViewAction.enterDebug => PluginWebViewDebugAction.enter,
                DiscoverySourceWebViewAction.show => PluginWebViewDebugAction.show,
                DiscoverySourceWebViewAction.exitDebug => PluginWebViewDebugAction.exit,
              },
            );
      } on AppError {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('WebView 窗口操作失败，请稍后重试。')));
        }
      }
    case null:
      return;
  }
}

PluginSourceDescriptor? _selectedSource(DiscoveryPageState state) {
  final selectedSourceId = state.selectedSourceId;
  if (selectedSourceId == null) return null;
  for (final source in state.sources) {
    if (source.id == selectedSourceId) return source;
  }
  return null;
}

Iterable<PluginContentSummary> _discoveryContentSummaries(PluginDiscoverResult result) sync* {
  switch (result) {
    case PluginDiscoveryAppendResult(:final items):
      yield* items.map((item) => item.content);
    case PluginDiscoveryDocumentResult(:final document):
      yield* _documentContentSummaries(document.components);
  }
}

Iterable<PluginContentSummary> _documentContentSummaries(Iterable<PluginDiscoveryComponent> components) sync* {
  for (final component in components) {
    switch (component) {
      case PluginDiscoveryContentCollectionComponent(:final items):
        yield* items.map((item) => item.content);
      case PluginDiscoveryGroupComponent(:final children):
        yield* _documentContentSummaries(children);
      case PluginDiscoverySectionComponent(:final children):
        yield* _documentContentSummaries(children);
      default:
        break;
    }
  }
}

class _DiscoveryStateContent extends StatelessWidget {
  const _DiscoveryStateContent({
    required this.icon,
    required this.title,
    required this.message,
    this.loading = false,
    this.actionLabel,
    this.onAction,
    super.key,
  });

  final IconData icon;
  final String title;
  final String message;
  final bool loading;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (loading) MotionCircularProgressIndicator(color: tokens.accent) else Icon(icon, size: 48, color: tokens.mutedText),
          const SizedBox(height: AppSpacing.comfortable),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.compact),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText),
          ),
          if (actionLabel != null && onAction != null) ...<Widget>[
            const SizedBox(height: AppSpacing.comfortable),
            FilledButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}

String _sourceErrorTitle(AppError error) => switch (error.category) {
  AppErrorCategory.runtimeUnavailable => '插件运行环境不可用',
  AppErrorCategory.pluginUnavailable => '当前插件不可用',
  AppErrorCategory.incompatible => '插件或 Runtime 版本不兼容',
  AppErrorCategory.cancelled => '已取消本次发现加载',
  AppErrorCategory.interactionRequired => '需要完成网站交互',
  AppErrorCategory.retryableTemporary => '暂时无法加载发现内容',
  _ => '无法安全加载发现内容',
};

String _sourceErrorDetail(AppError error) => <String>[
  '调用阶段：发现内容加载（source.discover.v1）',
  '原因：${_sourceErrorReason(error)}',
  '建议：${_sourceErrorNextStep(error)}',
  if (error.detail case final detail?) '技术详情：$detail',
  if (error.location case final location?) '诊断位置：$location',
].join('\n');

String _sourceErrorCopyPayload({required PluginSourceDescriptor source, required AppError error}) {
  final lines = <String>[
    'MgRead 发现内容诊断信息',
    '操作：加载发现内容',
    '失败能力：source.discover.v1',
    '数据源名称：${source.displayName}',
    '插件 ID：${source.id}',
    '插件版本：${source.pluginVersion}',
    '错误码：${error.code.wireValue}',
    '错误分类：${error.category.name}',
    '可重试：${error.retryable ? '允许' : '不建议'}',
    '用户原因：${_sourceErrorReason(error)}',
  ];
  if (error.retryAfter case final retryAfter?) lines.add('建议等待：${retryAfter.inMilliseconds}ms');
  if (error.traceId case final traceId?) lines.add('跟踪 ID：$traceId');
  if (error.detail case final detail? when detail.trim().isNotEmpty) lines.add('技术详情：${detail.trim()}');
  if (error.location case final location? when location.trim().isNotEmpty) lines.add('诊断位置：${location.trim()}');
  lines.add('页面详情：${_sourceErrorDetail(error)}');
  return lines.join('\n');
}

String _sourceErrorReason(AppError error) => switch (error.code) {
  AppErrorCode.invalidFormat => '数据源返回内容未通过 Runtime 格式或大小校验。',
  AppErrorCode.pluginExecutionFailed => '数据源执行发现请求时发生错误。',
  AppErrorCode.sourceAccessBlocked => '网站拒绝了当前访问，通常需要先完成安全验证。',
  AppErrorCode.interactionRequired => '当前请求需要在数据源的内置 WebView 中完成交互。',
  AppErrorCode.timeout => '数据源请求在限时内未完成。',
  AppErrorCode.cancelled => '请求在获得内容前被新的页面操作中止。',
  AppErrorCode.runtimeStartFailed when error.detail?.contains('启动参数') == true => 'Runtime 启动参数与当前应用版本不兼容。',
  AppErrorCode.runtimeUnavailable || AppErrorCode.runtimeStartFailed || AppErrorCode.runtimeNotReady => 'Runtime 启动失败，暂时无法读取数据源。',
  AppErrorCode.pluginNotFound || AppErrorCode.pluginDisabled || AppErrorCode.pluginDamaged => '当前数据源不可用。',
  _ => '请求未能安全完成。',
};

String _sourceErrorNextStep(AppError error) => switch (error.code) {
  AppErrorCode.runtimeStartFailed when error.detail?.contains('启动参数') == true => '更新或重新安装应用后重试；若仍失败，请复制错误码反馈。',
  AppErrorCode.sourceAccessBlocked || AppErrorCode.interactionRequired => '如已打开内置 WebView，请完成网站要求的验证或交互，返回此页后点“刷新”。',
  AppErrorCode.cancelled => '若刚切换了分类、数据源或返回页面，此中止是预期行为；停留在当前页后点“刷新”。',
  AppErrorCode.timeout || AppErrorCode.rateLimited || AppErrorCode.overloaded => '稍等片刻后点“刷新”；若持续出现，请查看下方诊断位置并更新数据源。',
  AppErrorCode.runtimeUnavailable ||
  AppErrorCode.runtimeStartFailed ||
  AppErrorCode.runtimeNotReady ||
  AppErrorCode.transportDisconnected => '重启应用后重试；若仍失败，请在数据源管理中检查 Runtime 状态。',
  AppErrorCode.pluginNotFound || AppErrorCode.pluginDisabled || AppErrorCode.pluginDamaged => '前往数据源管理确认插件已安装、启用且版本正确。',
  _ => '点“刷新”重试；若仍失败，请保留稳定错误码、技术详情和诊断位置以便定位。',
};
