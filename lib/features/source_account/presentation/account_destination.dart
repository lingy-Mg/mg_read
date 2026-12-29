/// 站点栏目复用发现组件和详情。所有路径都必须匹配当前来源及其导航声明。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/application/active_source.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_remover.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import '../application/source_account.dart';
import 'account_header.dart';

// Keep scroll position alongside the shared page, only for the current identity.
final _accountScrollProvider = Provider.family<PageStorageBucket, (String, String)>((ref, page) {
  ref.watch(sourceAccountProvider);
  return PageStorageBucket();
});

class AccountDestination extends ConsumerWidget {
  const AccountDestination({
    required this.sourceId,
    required this.itemId,
    required this.onNavigate,
    required this.onTextChapterRequested,
    required this.onComicChapterRequested,
    required this.onVideoEpisodeRequested,
    required this.onAudioChapterRequested,
    super.key,
  });
  final String sourceId;
  final String itemId;
  final ValueChanged<AppNavigationDestination> onNavigate;
  final SourceTextChapterRequested onTextChapterRequested;
  final SourceComicChapterRequested onComicChapterRequested;
  final SourceVideoEpisodeRequested onVideoEpisodeRequested;
  final SourceAudioChapterRequested onAudioChapterRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(sourceAccountProvider);
    final item = account?.resolve(itemId);
    if (account == null || account.source.id != sourceId || item == null) {
      final loading =
          ref.watch(availablePluginSourcesProvider).isLoading ||
          ref.watch(restoredSourceIdProvider).isLoading ||
          (account?.source.id == sourceId && account!.checkingIdentity);
      if (!loading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
          final latest = ref.read(sourceAccountProvider);
          if (latest?.source.id == sourceId && (latest!.checkingIdentity || latest.resolve(itemId) != null)) return;
          if (AccountShortcut.isChild(itemId) && Navigator.canPop(context)) {
            Navigator.pop(context);
            return;
          }
          onNavigate(ref.read(activeSourceProvider) == null ? AppNavigationDestination.home : AppNavigationDestination.discover);
        });
      }
      return loading
          ? const MotionScaffold(
              body: SafeArea(
                child: Center(child: MotionCircularProgressIndicator(semanticsLabel: '正在确认账号')),
              ),
            )
          : const SizedBox.shrink();
    }
    if (!account.signedIn) {
      return MotionScaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.comfortable),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: SourceAccountHeader(destinationLabel: item.label),
              ),
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: AppBottomNavigation(selected: AppNavigationDestination.discover, onSelected: onNavigate),
        ),
      );
    }
    final source = account.source;
    final provider = accountPageProvider((source.id, item.target));
    final page = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final membership = ref.watch(bookshelfMembershipProvider);
    final document = page.document;

    Future<void> open(PluginContentSummary content) {
      if (!identical(ref.read(sourceAccountProvider)?.source, source)) return Future.value();
      final saver = ref.read(discoveryBookshelfSaverProvider);
      final remover = ref.read(discoveryBookshelfRemoverProvider);
      return showSourceContentDetailSheet(
        context,
        gateway: ref.read(sourceContentGatewayProvider),
        pluginId: source.id,
        pluginVersion: source.pluginVersion,
        id: content.id,
        initialContent: content,
        initialSourceName: source.displayName,
        onTextChapterRequested: onTextChapterRequested,
        onComicChapterRequested: onComicChapterRequested,
        onVideoEpisodeRequested: onVideoEpisodeRequested,
        onAudioChapterRequested: onAudioChapterRequested,
        shelfState: membership.contains(pluginId: sourceId, title: content.title)
            ? SourceDetailShelfState.alreadyAdded
            : SourceDetailShelfState.canAdd,
        onAddToShelf: (detail, catalog) => saver.save(source: source, detail: detail, catalog: catalog),
        onRemoveFromShelf: remover == null ? null : () => remover.remove(pluginId: sourceId, title: content.title),
        onRecommendationRequested: open,
      );
    }

    return PageStorage(
      bucket: ref.watch(_accountScrollProvider((source.id, item.target))),
      child: RuntimeDiscoveryPage(
        key: ValueKey((source.id, item.id)),
        accountTitle: item.label,
        sourceName: source.displayName,
        result: document,
        onDestinationRequested: onNavigate,
        onSourcePressed: () => onNavigate(AppNavigationDestination.discover),
        onTabSelected: (_) {},
        onCategorySelected: (_) {},
        onContentPressed: (content) => unawaited(open(content)),
        onRefreshRequested: () => unawaited(controller.load()),
        onLoadMore: (collection) => unawaited(controller.load(collection)),
        isInBookshelf: (content) => membership.contains(pluginId: sourceId, title: content.title),
        loadingCollectionId: page.loadingId,
        // The page provider schedules its first request after build. Keep the
        // destination and its loading state visible until that request starts.
        isContentLoading: (document == null && page.error == null) || (page.busy && page.loadingId == null),
        contentFailureMessage: page.error,
        contentIsEmpty: document != null && document.document.components.isEmpty,
        navigationDepth: item.profileOnly ? 1 : 0,
        canNavigateBack: item.profileOnly,
        allowsRoutePop: item.profileOnly,
        onBackRequested: () {
          if (item.profileOnly && Navigator.canPop(context)) {
            Navigator.pop(context);
          } else {
            onNavigate(item.profileOnly ? AppNavigationDestination.profile : AppNavigationDestination.discover);
          }
        },
      ),
    );
  }
}
