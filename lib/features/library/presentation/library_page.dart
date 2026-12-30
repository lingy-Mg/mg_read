/// 首页书架页面。
///
/// 职责：
/// - 将书架生命周期状态映射为首页展示和显式用户回调。
/// - 按内容类型编排继续阅读/播放、阅读预热、书架删除与隐私可见性变更。
///
/// 注意：
/// - 书架持久化只通过 application 窄用例和 Content Library adapter 执行。
/// - 页面异步回调在路由离开后不得继续导航。
/// - 首屏等待可见封面解码；目录自动检查与阅读预热在首屏显示后启动。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'package:mg_read/shared/presentation/app_navigation_activity.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_theme_mode_scope.dart';
import 'package:mg_read/core/lifecycle/app_startup.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/library/application/library_book_detail_launcher.dart';
import 'package:mg_read/features/library/application/library_book_refresher.dart';
import 'package:mg_read/features/library/application/library_book_refresh_operation.dart';
import 'package:mg_read/features/library/application/library_book_removal_operation.dart';
import 'package:mg_read/features/library/application/library_book_visibility_changer.dart';
import 'package:mg_read/features/library/application/library_catalog_refresh_coordinator.dart';
import 'package:mg_read/features/library/application/library_entry_destination.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';
import 'package:mg_read/features/library/application/library_page_state.dart';
import 'package:mg_read/features/library/domain/library_item_summary.dart';
import 'package:mg_read/features/library/presentation/library_home_view_data.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/features/library/presentation/library_media_entry_data.dart';
import 'package:mg_read/features/library/presentation/widgets/library_home_shell.dart';
import 'package:mg_read/features/library/presentation/tv_library_data.dart';
import 'package:mg_read/features/library/presentation/widgets/tv_library_shell.dart';
import 'package:mg_read/features/library/presentation/widgets/library_first_frame.dart';
import 'package:mg_read/features/library/presentation/widgets/library_reader_launch_error.dart';
import 'package:mg_read/features/media/application/source_audio_playback_service.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';
import 'package:mg_read/features/reader/application/shelf_reader_launch_coordinator.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_loading_state.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';

typedef LibraryAudioChapterRequested =
    Future<void> Function({
      required PluginContentDetail detail,
      required PluginChaptersResult firstCatalogPage,
      required PluginChapterSummary chapter,
      required String pluginVersion,
      String? libraryItemId,
    });

typedef LibraryVideoEpisodeRequested =
    Future<void> Function({
      required PluginContentDetail detail,
      required PluginChaptersResult firstCatalogPage,
      required PluginChapterSummary chapter,
      String? libraryItemId,
    });

/// The library landing page driven by immutable lifecycle and display state.
class LibraryPage extends ConsumerWidget {
  /// Creates the library landing page.
  ///
  /// [previewData] is a test-only display override. Production empty states
  /// always render the first-run bookshelf experience.
  const LibraryPage({
    this.previewData,
    this.callbacks = const LibraryHomeCallbacks(),
    this.onDestinationRequested,
    this.onReaderRequested,
    this.onAudioChapterRequested,
    this.onVideoEpisodeRequested,
    this.onBookDetailRequested,
    this.onPrivacyLibraryRequested,
    this.onReadingHistoryRequested,
    this.onManageSourcesRequested,
    this.onImportLocalRequested,
    this.onDiagnosticsRequested,
    this.onLocalDocumentRequested,
    super.key,
  });

  final LibraryHomeViewData? previewData;
  final LibraryHomeCallbacks callbacks;

  /// Lets the app layer own switching among top-level destinations.
  final ValueChanged<AppNavigationDestination>? onDestinationRequested;

  /// Lets the app layer resolve a persisted shelf item for reading.
  final ValueChanged<String>? onReaderRequested;

  /// Opens a persisted audio source through the dedicated audio-player host.
  final LibraryAudioChapterRequested? onAudioChapterRequested;

  /// Opens a persisted video source through the dedicated video-player host.
  final LibraryVideoEpisodeRequested? onVideoEpisodeRequested;

  /// Lets the app layer open a persisted shelf item's detail surface.
  final ValueChanged<String>? onBookDetailRequested;

  /// Lets the app route own navigation to the private bookshelf.
  final VoidCallback? onPrivacyLibraryRequested;

  /// Lets the app route own navigation to the reading-history page.
  final VoidCallback? onReadingHistoryRequested;

  /// Lets the app route own navigation to data-source management.
  final VoidCallback? onManageSourcesRequested;
  final VoidCallback? onImportLocalRequested;
  final VoidCallback? onDiagnosticsRequested;
  final ValueChanged<String>? onLocalDocumentRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appSettingsStatusProvider);
    final AppThemeModeScope themeModeScope = AppThemeModeScope.of(context);
    final AppSettingsManager settings = ref.read(appSettingsProvider);
    final bool tvMode = settings.get(AppSettingKeys.tvMode);
    final LibraryHomeLayoutMode initialLayoutMode = LibraryHomeLayoutMode.fromSetting(settings.snapshot.get(AppSettingKeys.homeLayoutMode));
    final LibraryHomeCoverMetadataMode initialCoverMetadataMode = LibraryHomeCoverMetadataMode.fromSetting(
      settings.snapshot.get(AppSettingKeys.homeCoverMetadataMode),
    );
    final Set<String> blurredCoverBookIds = settings.snapshot.get(AppSettingKeys.blurredCoverBookIds).toSet();
    final LibraryPageState state = ref.watch(libraryPageControllerProvider);
    final LibraryPageController controller = ref.read(libraryPageControllerProvider.notifier);
    final LibraryBookVisibilityChanger? visibilityChanger = ref.read(libraryBookVisibilityChangerProvider);
    final DiagnosticsManager diagnostics = ref.read(diagnosticsManagerProvider);
    final ShelfReaderLaunchState readerLaunch = ref.watch(shelfReaderLaunchCoordinatorProvider);
    final ShelfReaderLaunchCoordinator readerCoordinator = ref.read(shelfReaderLaunchCoordinatorProvider.notifier);
    final SourceAudioPlaybackService audioPlayback = ref.read(sourceAudioPlaybackServiceProvider.notifier);
    final AppStartupController startup = ref.read(appStartupControllerProvider);

    if (state.status == LibraryPageStatus.initialLoading) {
      return _LibraryLoadingState(showAnimation: !startup.ownsLoadingAnimation);
    }
    if (state.overview == null) {
      return LibraryFirstFrame(
        onReady: () => startup.signalLibraryTerminalFrame(resultState: 'failure'),
        child: _LibraryFailureState(onDiagnosticsRequested: onDiagnosticsRequested, error: state.error!, onRetry: controller.refresh),
      );
    }

    final LibraryHomeViewData data = state.overview!.isEmpty
        ? previewData ?? LibraryHomeViewData.empty()
        : LibraryHomeViewData.fromLocalOverview(
            state.overview!,
            blurredBookIds: blurredCoverBookIds,
            showUnreadBadges: settings.get(AppSettingKeys.bookshelfUnreadBadgeEnabled),
          );
    final ValueChanged<AppNavigationDestination>? destinationRequested = onDestinationRequested;
    final ValueChanged<String>? readerRequested = onReaderRequested;
    final ValueChanged<String>? bookDetailRequested = onBookDetailRequested;
    final LibraryBookDetailLauncher? detailLauncher = ref.read(libraryBookDetailLauncherProvider);
    final LibraryBookRefresher? bookRefresher = ref.read(libraryBookRefresherProvider);
    final LibraryCatalogRefreshCoordinator? catalogRefreshCoordinator = ref.read(libraryCatalogRefreshCoordinatorProvider);
    if (catalogRefreshCoordinator != null) {
      final List<String> bookIds = state.overview!.items.map((item) => item.id).toList(growable: false);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await startup.waitForSuccessfulLibraryTerminalFrame();
        if (!context.mounted || startup.isClosed) return;
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted || startup.isClosed) return;
        unawaited(
          catalogRefreshCoordinator.maybeRefresh(
            bookIds: bookIds,
            onChanged: (changedBookIds) async {
              if (!context.mounted) return;
              ref.read(libraryCatalogChangeProvider.notifier).publish(changedBookIds);
              await controller.silentRefresh();
            },
          ),
        );
      });
    }
    final LibraryBookRefreshOperation? bookRefreshOperation = bookRefresher == null
        ? null
        : LibraryBookRefreshOperation(refresher: bookRefresher, diagnostics: diagnostics);
    Future<void> refreshShelf() async {
      final operation = bookRefreshOperation;
      if (operation != null && state.overview!.items.isNotEmpty) {
        final report = await operation.refreshBatch(state.overview!.items.map((item) => item.id));
        if (report.failed == 0 && report.skipped == 0) catalogRefreshCoordinator?.markCheckedNow();
        if (context.mounted) {
          ScaffoldMessenger.of(
            context,
          ).showMotionSnackBar(context, SnackBar(content: Text('刷新完成：成功 ${report.succeeded}，失败 ${report.failed}，跳过 ${report.skipped}')));
        }
      }
      await controller.refresh();
    }

    final SourceContentGateway sourceGateway = ref.read(sourceContentGatewayProvider);
    void prepareAndOpen(String bookId) {
      final callback = readerRequested;
      if (callback == null) return;
      final intent = readerCoordinator.beginIntent(bookId);
      final navigation = ref.read(appNavigationActivityProvider);
      final revision = navigation.revision;
      unawaited(() async {
        final prepared = await readerCoordinator.prepare(bookId);
        if (!context.mounted || navigation.revision != revision || !readerCoordinator.isIntentCurrent(intent)) {
          readerCoordinator.cancel(bookId, resultState: 'shelfDisposed');
          return;
        }
        if (!prepared) {
          if (ref.read(shelfReaderLaunchCoordinatorProvider).bookId != bookId) return;
          if (context.mounted) {
            final failure = ref.read(shelfReaderLaunchCoordinatorProvider).failure;
            showLibraryReaderLaunchError(
              context,
              error: failure?.error,
              message: failure?.error.detail?.trim().isNotEmpty == true
                  ? failure!.error.detail!
                  : failure?.reason.userMessage ?? '阅读内容准备失败，请稍后重试。',
              onRetry: () => prepareAndOpen(bookId),
            );
          }
          return;
        }
        if (!readerCoordinator.claimNavigation(bookId)) return;
        callback(bookId);
      }());
    }

    final LibraryBookRemovalOperation? removalOperation = ref.read(libraryBookRemovalOperationProvider);
    late LibraryHomeCallbacks resolvedCallbacks;
    Future<void> refreshBook(LibraryBookListItemViewData book) async {
      final operation = bookRefreshOperation;
      if (operation == null) throw StateError('Book refresh is unavailable.');
      final request = book.coverRequest;
      await operation.refresh(book.id);
      if (request != null) {
        BookCoverMemoryCache.remove(request);
        try {
          final refreshedCover = ref.refresh(bookCoverBytesProvider(request).future);
          await refreshedCover;
        } on Object {
          // The refreshed metadata remains usable when one cover request fails;
          // the cover widget will retain its normal fallback state.
        }
      }
      await controller.refresh();
    }

    Future<void> toggleBookCoverBlur(LibraryBookListItemViewData book) async {
      final Set<String> nextIds = settings.get(AppSettingKeys.blurredCoverBookIds).toSet();
      if (!nextIds.add(book.id)) {
        nextIds.remove(book.id);
      }
      final List<String> sortedIds = nextIds.toList()..sort();
      await settings.set(AppSettingKeys.blurredCoverBookIds, sortedIds);
    }

    Future<void> openBookDetail(LibraryBookListItemViewData book) async {
      final externalCallback = bookDetailRequested;
      if (externalCallback != null) {
        externalCallback(book.id);
        return;
      }
      if (detailLauncher == null) {
        if (context.mounted) ScaffoldMessenger.of(context).showMotionSnackBar(context, const SnackBar(content: Text('书籍详情暂不可用。')));
        return;
      }
      final LibraryItemSummary? summary = state.overview!.items.cast<LibraryItemSummary?>().firstWhere(
        (item) => item?.id == book.id,
        orElse: () => null,
      );
      final seed = detailLauncher
          .load(book.id)
          .then<SourceContentDetailSeed>(
            (detail) => SourceContentDetailSeed(
              pluginId: detail.pluginId,
              pluginVersion: detail.pluginVersion,
              id: detail.remoteContentId,
              initialDetail: detail.initialDetail,
              initialCatalog: detail.initialCatalog,
            ),
          );
      await showDeferredSourceContentDetailSheet(
        context,
        seed: seed,
        previewDetail: libraryDetailPreview(summary, book),
        previewPluginVersion: summary?.coverPluginVersion ?? book.coverRequest?.pluginVersion ?? 'unknown',
        gateway: sourceGateway,
        shelfState: SourceDetailShelfState.alreadyAdded,
        isCoverBlurred: book.isCoverBlurred,
        onTextChapterRequested:
            ({
              required source,
              required resume,
              required detail,
              required firstCatalogPage,
              required chapter,
              required entryCoverBytes,
            }) async {
              prepareAndOpen(book.id);
            },
        onAudioChapterRequested: ({required detail, required firstCatalogPage, required chapter, required pluginVersion}) {
          final callback = onAudioChapterRequested;
          if (callback == null) return Future<void>.error(StateError('An audio-player host has not been registered.'));
          return callback(
            detail: detail,
            firstCatalogPage: firstCatalogPage,
            chapter: chapter,
            pluginVersion: pluginVersion,
            libraryItemId: book.id,
          );
        },
        onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) {
          final callback = onVideoEpisodeRequested;
          if (callback == null) return Future<void>.error(StateError('A video-player host has not been registered.'));
          return callback(detail: detail, firstCatalogPage: firstCatalogPage, chapter: chapter, libraryItemId: book.id);
        },
        onStartReading: () async => prepareAndOpen(book.id),
        onShelfAction: (SourceShelfAction action) async {
          switch (action) {
            case SourceShelfAction.refresh:
              await refreshBook(book);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showMotionSnackBar(context, SnackBar(content: Text('《${book.title}》已刷新')));
              }
            case SourceShelfAction.setPrivate:
              await resolvedCallbacks.onSetBookPrivate?.call(book);
            case SourceShelfAction.cancelPrivate:
              break;
            case SourceShelfAction.toggleCoverBlur:
              await resolvedCallbacks.onToggleBookCoverBlur?.call(book);
            case SourceShelfAction.delete:
              await resolvedCallbacks.onDeleteBook?.call(book);
          }
        },
      );
    }

    void requestBookDetail(LibraryBookListItemViewData book) {
      if (state.overview?.items.any((item) => item.id == book.id && item.isLocalDocument) == true) {
        onLocalDocumentRequested?.call(book.id);
        return;
      }
      final externalCallback = bookDetailRequested;
      if (externalCallback != null) {
        externalCallback(book.id);
        return;
      }
      unawaited(openBookDetail(book));
    }

    Future<void> openShelfAudio(LibraryBookListItemViewData book) async {
      if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final intent = readerCoordinator.beginIntent(book.id);
      final navigation = ref.read(appNavigationActivityProvider);
      final revision = navigation.revision;
      bool current() => navigation.revision == revision && readerCoordinator.isIntentCurrent(intent);

      final item = state.overview!.items.cast<LibraryItemSummary?>().firstWhere(
        (candidate) => candidate?.id == book.id,
        orElse: () => null,
      );
      if (audioPlayback.revealExistingForShelfItem(libraryItemId: book.id, contentId: item?.coverRemoteContentId ?? book.id)) {
        return;
      }
      final callback = onAudioChapterRequested;
      if (callback == null || detailLauncher == null) {
        await openBookDetail(book);
        return;
      }
      try {
        final immediateEntry = immediateLibraryMediaEntry(item, book);
        if (immediateEntry != null) {
          await callback(
            detail: immediateEntry.detail,
            firstCatalogPage: immediateEntry.catalog,
            chapter: immediateEntry.chapter,
            pluginVersion: item?.coverPluginVersion ?? book.coverRequest?.pluginVersion ?? 'unknown',
            libraryItemId: book.id,
          );
          return;
        }
        final seed = await detailLauncher.load(book.id);
        if (!current()) return;
        final entry = persistedLibraryMediaEntry(detail: seed.initialDetail, catalog: seed.initialCatalog, book: book);
        await callback(
          detail: entry.detail,
          firstCatalogPage: entry.catalog,
          chapter: entry.chapter,
          pluginVersion: item?.coverPluginVersion ?? book.coverRequest?.pluginVersion ?? 'unknown',
          libraryItemId: book.id,
        );
      } on Object catch (error) {
        if (context.mounted && current()) {
          ScaffoldMessenger.of(
            context,
          ).showMotionSnackBar(context, SnackBar(content: Text(_shelfMediaFailureMessage('无法打开上次的听书进度，请检查网络后重试。', error))));
        }
      }
    }

    Future<void> openShelfVideo(LibraryBookListItemViewData book) async {
      if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final intent = readerCoordinator.beginIntent(book.id);
      final navigation = ref.read(appNavigationActivityProvider);
      final revision = navigation.revision;
      bool current() => navigation.revision == revision && readerCoordinator.isIntentCurrent(intent);

      final callback = onVideoEpisodeRequested;
      if (callback == null || detailLauncher == null) {
        await openBookDetail(book);
        return;
      }
      try {
        final item = state.overview!.items.cast<LibraryItemSummary?>().firstWhere(
          (candidate) => candidate?.id == book.id,
          orElse: () => null,
        );
        final immediateEntry = immediateLibraryMediaEntry(item, book);
        if (immediateEntry != null) {
          await callback(
            detail: immediateEntry.detail,
            firstCatalogPage: immediateEntry.catalog,
            chapter: immediateEntry.chapter,
            libraryItemId: book.id,
          );
          return;
        }
        final seed = await detailLauncher.load(book.id);
        if (!current()) return;
        final entry = persistedLibraryMediaEntry(detail: seed.initialDetail, catalog: seed.initialCatalog, book: book);
        await callback(detail: entry.detail, firstCatalogPage: entry.catalog, chapter: entry.chapter, libraryItemId: book.id);
      } on Object catch (error) {
        if (context.mounted && current()) {
          ScaffoldMessenger.of(
            context,
          ).showMotionSnackBar(context, SnackBar(content: Text(_shelfMediaFailureMessage('无法打开上次的视频进度，请检查网络后重试。', error))));
        }
      }
    }

    void openShelfEntry(LibraryBookListItemViewData book) {
      final item = state.overview!.items.cast<LibraryItemSummary?>().firstWhere(
        (candidate) => candidate?.id == book.id,
        orElse: () => null,
      );
      switch (libraryEntryDestination(item?.contentKind ?? ContentKind.novel)) {
        case LibraryEntryDestination.reader:
          prepareAndOpen(book.id);
        case LibraryEntryDestination.audioPlayer:
          unawaited(openShelfAudio(book));
        case LibraryEntryDestination.videoPlayer:
          unawaited(openShelfVideo(book));
      }
    }

    resolvedCallbacks = callbacks.copyWith(
      onNavigationSelected: destinationRequested == null
          ? callbacks.onNavigationSelected
          : (AppNavigationDestination destination) {
              callbacks.onNavigationSelected?.call(destination);
              destinationRequested(destination);
            },
      onDiscover: destinationRequested == null
          ? callbacks.onDiscover
          : () {
              callbacks.onDiscover?.call();
              destinationRequested(AppNavigationDestination.discover);
            },
      onOpenBook: bookDetailRequested == null
          ? readerRequested == null
                ? callbacks.onOpenBook
                : (book) {
                    callbacks.onOpenBook?.call(book);
                    openShelfEntry(book);
                  }
          : (book) {
              callbacks.onOpenBook?.call(book);
              requestBookDetail(book);
            },
      onBookDetail: (book) {
        callbacks.onBookDetail?.call(book);
        requestBookDetail(book);
      },
      onBookLongPress: callbacks.onBookLongPress ?? openBookDetail,
      onRefreshBook: bookRefresher == null
          ? callbacks.onRefreshBook
          : (book) async {
              await callbacks.onRefreshBook?.call(book);
              await refreshBook(book);
            },
      onContinueReading: data.continueReading == null
          ? callbacks.onContinueReading
          : () {
              callbacks.onContinueReading?.call();
              final bookId = data.continueReading!.bookId;
              final book = data.books.cast<LibraryBookListItemViewData?>().firstWhere(
                (candidate) => candidate?.id == bookId,
                orElse: () => null,
              );
              if (book != null) {
                openShelfEntry(book);
              } else {
                prepareAndOpen(bookId);
              }
            },
      onDeleteBook: removalOperation == null
          ? null
          : (book) async {
              await callbacks.onDeleteBook?.call(book);
              readerCoordinator.invalidate(book.id);
              await removalOperation.removeBook(book.id);
            },
      onSetBookPrivate: visibilityChanger == null
          ? null
          : (book) async {
              await callbacks.onSetBookPrivate?.call(book);
              controller.beginRemoval(book.id);
              try {
                await visibilityChanger.setBookVisibility(book.id, LibraryVisibility.private);
                controller.commitRemoval(book.id);
              } on Object {
                controller.rollbackRemoval(book.id);
                rethrow;
              }
            },
      onToggleBookCoverBlur: callbacks.onToggleBookCoverBlur ?? toggleBookCoverBlur,
      onPrivacyLibraryRequested: onPrivacyLibraryRequested == null
          ? callbacks.onPrivacyLibraryRequested
          : () {
              callbacks.onPrivacyLibraryRequested?.call();
              onPrivacyLibraryRequested!();
            },
      onReadingHistory: onReadingHistoryRequested == null
          ? callbacks.onReadingHistory
          : () {
              callbacks.onReadingHistory?.call();
              onReadingHistoryRequested!();
            },
      onImportLocal: onImportLocalRequested ?? callbacks.onImportLocal,
      onManageSources: onManageSourcesRequested == null
          ? callbacks.onManageSources
          : () {
              callbacks.onManageSources?.call();
              onManageSourcesRequested!();
            },
    );
    final currentId = data.continueReading?.bookId;
    final readerWarmBookIds = <String>[
      if (currentId != null &&
          state.overview!.items.any(
            (item) => item.id == currentId && (item.contentKind == ContentKind.novel || item.contentKind == ContentKind.manga),
          ))
        currentId,
      for (final item in state.overview!.items)
        if (item.id != currentId && (item.contentKind == ContentKind.novel || item.contentKind == ContentKind.manga)) item.id,
    ].take(3).toList(growable: false);
    return LibraryFirstFrame(
      onReady: () => startup.signalLibraryTerminalFrame(resultState: state.overview!.isEmpty ? 'empty' : 'ready'),
      child: _ShelfReaderLifecycleHost(
        startup: startup,
        warmBookIds: tvMode ? const [] : readerWarmBookIds,
        contentGeneration: state.overview!,
        coordinator: readerCoordinator,
        child: tvMode
            ? TvLibraryShell(
                data: TvLibraryData(data, state.overview!.items),
                callbacks: resolvedCallbacks,
                onDetail: openBookDetail,
                onPlay: (book) async {
                  if (book.contentKind == ContentKind.video) {
                    await openShelfVideo(book);
                  } else if (book.contentKind == ContentKind.audio) {
                    await openShelfAudio(book);
                  } else {
                    openShelfEntry(book);
                  }
                },
                onRefresh: refreshShelf,
                errorNotice: state.hasFailure
                    ? _LibraryErrorCard(
                        onDiagnosticsRequested: onDiagnosticsRequested,
                        error: state.error!,
                        onRetry: refreshShelf,
                        hasRetainedData: true,
                      )
                    : null,
              )
            : LibraryHomeShell(
                data: data,
                initialLayoutMode: initialLayoutMode,
                onLayoutModeChanged: (LibraryHomeLayoutMode mode) => settings.set(AppSettingKeys.homeLayoutMode, mode.settingValue),
                initialCoverMetadataMode: initialCoverMetadataMode,
                callbacks: resolvedCallbacks,
                preparingBookId: readerLaunch.status == ShelfReaderPreparationStatus.preparing ? readerLaunch.bookId : null,
                isRefreshing: state.status == LibraryPageStatus.refreshing,
                onRefresh: refreshShelf,
                onToggleTheme: () {
                  themeModeScope.onToggleTheme(Theme.of(context).brightness);
                },
                errorNotice: state.hasFailure
                    ? _LibraryErrorCard(
                        onDiagnosticsRequested: onDiagnosticsRequested,
                        error: state.error!,
                        onRetry: refreshShelf,
                        hasRetainedData: true,
                      )
                    : null,
              ),
      ),
    );
  }
}

/// Preserves an actual source/runtime reason at the shelf media entry point.
/// The fallback is retained only when the producing layer supplied no detail.
String _shelfMediaFailureMessage(String fallback, Object error) {
  final AppError normalized = AppError.fromUnknown(error);
  final String? detail = normalized.detail?.trim();
  if (detail != null && detail.isNotEmpty) return detail;
  final String? location = normalized.location?.trim();
  return <String>[fallback, '错误码：${normalized.code.wireValue}', if (location != null && location.isNotEmpty) '失败位置：$location'].join('\n');
}

/// Bridges app lifecycle and memory pressure to the process-local warm LRU.
class _ShelfReaderLifecycleHost extends StatefulWidget {
  const _ShelfReaderLifecycleHost({
    required this.startup,
    required this.warmBookIds,
    required this.contentGeneration,
    required this.coordinator,
    required this.child,
  });

  final AppStartupController startup;
  final List<String> warmBookIds;
  final Object contentGeneration;
  final ShelfReaderLaunchCoordinator coordinator;
  final Widget child;

  @override
  State<_ShelfReaderLifecycleHost> createState() => _ShelfReaderLifecycleHostState();
}

class _ShelfReaderLifecycleHostState extends State<_ShelfReaderLifecycleHost> with WidgetsBindingObserver {
  String _warmSignature = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleWarm();
  }

  @override
  void didUpdateWidget(covariant _ShelfReaderLifecycleHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.contentGeneration, widget.contentGeneration)) {
      widget.coordinator.clearWarmCache();
      _warmSignature = '';
    }
    _scheduleWarm();
  }

  void _scheduleWarm() {
    final signature = widget.warmBookIds.join('\u0000');
    if (signature == _warmSignature) return;
    _warmSignature = signature;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await widget.startup.waitForSuccessfulLibraryTerminalFrame();
      if (!mounted || widget.startup.isClosed) return;
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && signature == _warmSignature) unawaited(widget.coordinator.warm(widget.warmBookIds));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached || state == AppLifecycleState.hidden) {
      widget.coordinator.clearWarmCache();
    }
  }

  @override
  void didHaveMemoryPressure() {
    widget.coordinator.clearWarmCache();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _LibraryLoadingState extends StatelessWidget {
  const _LibraryLoadingState({required this.showAnimation});

  final bool showAnimation;

  @override
  Widget build(BuildContext context) {
    return MotionScaffold(
      body: SafeArea(
        child: showAnimation
            ? const AppLoadingState(label: '正在加载书架', message: '正在加载书架')
            : Semantics(label: '正在加载书架', child: const SizedBox.shrink()),
      ),
    );
  }
}

class _LibraryFailureState extends StatelessWidget {
  const _LibraryFailureState({this.onDiagnosticsRequested, required this.error, required this.onRetry});

  final VoidCallback? onDiagnosticsRequested;
  final AppError error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return MotionScaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.section),
              child: _LibraryErrorCard(onDiagnosticsRequested: onDiagnosticsRequested, error: error, onRetry: onRetry),
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryErrorCard extends StatelessWidget {
  const _LibraryErrorCard({this.onDiagnosticsRequested, required this.error, required this.onRetry, this.hasRetainedData = false});

  final VoidCallback? onDiagnosticsRequested;
  final AppError error;
  final Future<void> Function() onRetry;
  final bool hasRetainedData;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer,
          borderRadius: AppRadii.surface,
          border: Border.all(color: theme.colorScheme.error),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.comfortable),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_errorTitle(error), style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onErrorContainer)),
              const SizedBox(height: AppSpacing.compact),
              Text(_errorDescription(error), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onErrorContainer)),
              if (hasRetainedData) ...<Widget>[
                const SizedBox(height: AppSpacing.compact),
                Text('已保留上次成功加载的数据。', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onErrorContainer)),
              ],
              if (error.retryable || onDiagnosticsRequested != null) ...[
                const SizedBox(height: AppSpacing.comfortable),
                Wrap(
                  spacing: AppSpacing.regular,
                  runSpacing: AppSpacing.compact,
                  children: [
                    if (error.retryable) FilledButton(onPressed: () => unawaited(onRetry()), child: const Text('重试')),
                    if (onDiagnosticsRequested != null) OutlinedButton(onPressed: onDiagnosticsRequested, child: const Text('问题诊断')),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _errorTitle(AppError error) {
  return switch (error.category) {
    AppErrorCategory.retryableTemporary => '暂时无法完成请求',
    AppErrorCategory.runtimeUnavailable => '运行环境不可用',
    AppErrorCategory.pluginUnavailable => '插件不可用',
    AppErrorCategory.interactionRequired => '需要用户交互',
    AppErrorCategory.contentUnavailable => '内容不可用',
    AppErrorCategory.storagePressure => '存储空间不足',
    AppErrorCategory.incompatible => '版本不兼容',
    AppErrorCategory.cancelled => '操作已取消',
    AppErrorCategory.unknownSafe => '无法安全完成请求',
  };
}

String _errorDescription(AppError error) {
  return switch (error.category) {
    AppErrorCategory.retryableTemporary => '请稍后重试。',
    AppErrorCategory.runtimeUnavailable => '请重启应用后重试。如果仍无法使用，请查看问题诊断。',
    AppErrorCategory.pluginUnavailable => '请在数据源管理中检查插件状态。',
    AppErrorCategory.interactionRequired => '当前版本尚未提供所需的交互能力。',
    AppErrorCategory.contentUnavailable => '请返回上一层并选择其他可用内容。',
    AppErrorCategory.storagePressure => '请释放可再生缓存或存储空间后重试。',
    AppErrorCategory.incompatible => '请更新应用或恢复兼容的插件版本。',
    AppErrorCategory.cancelled => '当前页面保持最近的稳定状态。',
    AppErrorCategory.unknownSafe => '请稍后重试；如问题持续出现，请在诊断页面查看稳定错误码。',
  };
}
