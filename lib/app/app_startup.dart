/// Deferred application adapters for the resources owned by the startup controller.
/// Source-backed shelf saves and reader launches receive one lifecycle-scoped
/// prefetch coordinator from bootstrap so their per-book work stays single-flight.
/// The deferred cover loader likewise owns one disposable, proxy-aware HTTP
/// session for the surrounding ProviderScope instead of rebuilding per cover.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/app/app_content_library_source_prefetcher_coordinator.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/lifecycle/app_startup.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/library/application/library_overview_loader.dart';
import 'package:mg_read/features/library/application/library_book_remover.dart';
import 'package:mg_read/features/library/application/library_book_visibility_changer.dart';
import 'package:mg_read/features/library/application/library_book_detail_launcher.dart';
import 'package:mg_read/features/library/application/library_book_refresher.dart';
import 'package:mg_read/features/library/domain/library_item_summary.dart';
import 'package:mg_read/features/library/data/content_library_overview_loader.dart';
import 'package:mg_read/features/library/data/content_library_book_remover.dart';
import 'package:mg_read/features/library/data/content_library_book_visibility_changer.dart';
import 'package:mg_read/features/library/data/content_library_book_detail_launcher.dart';
import 'package:mg_read/features/library/data/content_library_book_refresher.dart';
import 'package:mg_read/features/library/domain/library_overview.dart';
import 'package:mg_read/features/profile/application/profile_reading_stats_loader.dart';
import 'package:mg_read/features/profile/data/content_library_profile_reading_stats_loader.dart';
import 'package:mg_read/features/profile/domain/profile_reading_stats.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/data/content_library_bookshelf_membership.dart';
import 'package:mg_read/features/discovery/data/content_library_source_cover_persistence.dart';
import 'package:mg_read/features/network_proxy/application/flutter_network_proxy_manager.dart';
import 'package:mg_read/features/network_proxy/application/network_proxy_settings.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/application/shelf_reader_launch_coordinator.dart';
import 'package:mg_read/features/reader/data/content_library_local_reader.dart';
import 'package:mg_read/features/reader/data/content_library_source_comic_reader.dart';
import 'package:mg_read/features/reader/data/content_library_source_comic_reader_launcher.dart';
import 'package:mg_read/features/reader/data/content_library_source_text_reader.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';

export 'package:mg_read/core/lifecycle/app_startup.dart';

/// Stable diagnostics capability ports. They are attached once persistent
/// diagnostics opens, so routes do not need a ProviderScope replacement.
final class DeferredDiagnosticsPorts implements DiagnosticsQuery, DiagnosticsCapture, DiagnosticsMaintenance, DiagnosticsLogArchive {
  DeferredDiagnosticsPorts({DiagnosticsLogArchive? coldArchive}) : _archive = coldArchive;

  DiagnosticsQuery? _query;
  DiagnosticsCapture? _capture;
  DiagnosticsMaintenance? _maintenance;
  DiagnosticsLogArchive? _archive;

  void attach(AppDiagnosticsService service) {
    _query = service;
    _capture = service;
    _maintenance = service;
    _archive = service;
  }

  Future<T> _unavailable<T>() => Future<T>.error(StateError('diagnostics_unavailable'));

  @override
  Future<DiagnosticPage<DiagnosticSession>> listSessions({
    DiagnosticSessionFilter filter = const DiagnosticSessionFilter(),
    DiagnosticCursor? cursor,
    int limit = 100,
  }) => _query?.listSessions(filter: filter, cursor: cursor, limit: limit) ?? _unavailable();
  @override
  Future<DiagnosticPage<DiagnosticEvent>> listEvents({required DiagnosticEventFilter filter, DiagnosticCursor? cursor, int limit = 100}) =>
      _query?.listEvents(filter: filter, cursor: cursor, limit: limit) ?? _unavailable();
  @override
  Future<DiagnosticEvent?> getEvent(String eventId) => _query?.getEvent(eventId) ?? _unavailable();
  @override
  Future<List<DiagnosticAttachmentDescriptor>> listAttachments(String eventId) => _query?.listAttachments(eventId) ?? _unavailable();
  @override
  Stream<List<int>> openAttachment(String attachmentId, {DiagnosticByteRange? range}) =>
      _query?.openAttachment(attachmentId, range: range) ?? const Stream<List<int>>.empty();
  @override
  Future<DiagnosticPage<DiagnosticStructuredNode>> listStructuredNodes(
    String attachmentId, {
    required String path,
    DiagnosticCursor? cursor,
    int limit = 100,
  }) => _query?.listStructuredNodes(attachmentId, path: path, cursor: cursor, limit: limit) ?? _unavailable();
  @override
  Future<DiagnosticSession> startCapture(DiagnosticCapturePolicy policy) => _capture?.startCapture(policy) ?? _unavailable();
  @override
  Future<void> stopCapture(String sessionId) => _capture?.stopCapture(sessionId) ?? _unavailable();
  @override
  Future<DiagnosticAttachmentDescriptor> captureAttachment({
    required String eventId,
    required String kind,
    required String mediaType,
    required String formatId,
    required int formatVersion,
    required Stream<List<int>> bytes,
    String? charset,
    String? schemaId,
    int? schemaVersion,
  }) =>
      _capture?.captureAttachment(
        eventId: eventId,
        kind: kind,
        mediaType: mediaType,
        formatId: formatId,
        formatVersion: formatVersion,
        bytes: bytes,
        charset: charset,
        schemaId: schemaId,
        schemaVersion: schemaVersion,
      ) ??
      _unavailable();
  @override
  Future<DiagnosticMaintenanceResult> enforceRetention(DiagnosticRetentionPolicy policy) =>
      _maintenance?.enforceRetention(policy) ?? _unavailable();
  @override
  Future<void> deleteSession(String sessionId) => _maintenance?.deleteSession(sessionId) ?? _unavailable();
  @override
  Future<DiagnosticExportResult> exportBundle({required DiagnosticExportSelection selection, required DiagnosticExportPolicy policy}) =>
      _maintenance?.exportBundle(selection: selection, policy: policy) ?? _unavailable();
  @override
  Future<List<DiagnosticLogFile>> listLogFiles() => _archive?.listLogFiles() ?? _unavailable();
  @override
  Future<DiagnosticPage<DiagnosticEvent>> listLogEvents(String fileId, {DiagnosticCursor? cursor, int limit = 100}) =>
      _archive?.listLogEvents(fileId, cursor: cursor, limit: limit) ?? _unavailable();
  @override
  Future<DiagnosticEvent?> getLogEvent(String fileId, String eventId) => _archive?.getLogEvent(fileId, eventId) ?? _unavailable();
  @override
  Future<List<DiagnosticAttachmentDescriptor>> listLogAttachments(String fileId, String eventId) =>
      _archive?.listLogAttachments(fileId, eventId) ?? _unavailable();
  @override
  Stream<List<int>> openLogAttachment(String fileId, String attachmentId, {DiagnosticByteRange? range}) =>
      _archive?.openLogAttachment(fileId, attachmentId, range: range) ?? const Stream<List<int>>.empty();
  @override
  Future<void> deleteLogFile(String fileId) => _archive?.deleteLogFile(fileId) ?? _unavailable();
  @override
  Future<DiagnosticExportResult> exportLogFile(String fileId) => _archive?.exportLogFile(fileId) ?? _unavailable();
}

/// Content-library adapter that waits for startup resources instead of
/// returning an empty overview while the real library is still opening.
final class DeferredLibraryOverviewLoader implements LibraryOverviewLoader {
  const DeferredLibraryOverviewLoader(this.controller);
  final AppStartupController controller;

  @override
  Future<LibraryOverview> load({LibraryVisibility visibility = LibraryVisibility.normal}) async {
    final library = await controller.contentLibrary;
    return ContentLibraryOverviewLoader(library).load(visibility: visibility);
  }
}

final class DeferredLibraryBookRemover implements LibraryBookRemover {
  const DeferredLibraryBookRemover(this._get, {required this.onRemoved});
  final ContentLibraryGetter _get;
  final void Function(String bookId) onRemoved;
  @override
  Future<void> removeBook(String bookId) async {
    await ContentLibraryBookRemover(await _get()).removeBook(bookId);
    onRemoved(bookId);
  }
}

final class DeferredLibraryBookVisibilityChanger implements LibraryBookVisibilityChanger {
  const DeferredLibraryBookVisibilityChanger(this._get);
  final ContentLibraryGetter _get;
  @override
  Future<void> setBookVisibility(String bookId, LibraryVisibility visibility) async =>
      ContentLibraryBookVisibilityChanger(await _get()).setBookVisibility(bookId, visibility);
}

final class DeferredLibraryBookDetailLauncher implements LibraryBookDetailLauncher {
  const DeferredLibraryBookDetailLauncher(this._get);
  final ContentLibraryGetter _get;
  @override
  Future<LibraryBookDetailLaunchData> load(String bookId) async => ContentLibraryBookDetailLauncher(await _get()).load(bookId);
}

final class DeferredLibraryBookRefresher implements LibraryBookRefresher, LibraryBookRefreshReporter, LibraryCatalogOnlyRefresher {
  DeferredLibraryBookRefresher(this._get, this._gateway);
  final ContentLibraryGetter _get;
  final SourceContentGateway _gateway;
  ContentLibraryBookRefresher? _delegate;

  Future<ContentLibraryBookRefresher> _resolve() async {
    final library = await _get();
    return _delegate ??= ContentLibraryBookRefresher(
      library,
      _gateway,
      mayStartAutomatic: () {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        return lifecycle == null || lifecycle == AppLifecycleState.resumed;
      },
    );
  }

  @override
  Future<void> refresh(String bookId) async => (await _resolve()).refresh(bookId);

  @override
  Future<bool> refreshAndReport(String bookId) async => (await _resolve()).refreshAndReport(bookId);

  @override
  Future<bool> refreshCatalogOnly(String bookId) async => (await _resolve()).refreshCatalogOnly(bookId);
}

final class DeferredProfileReadingStatsLoader implements ProfileReadingStatsLoader {
  const DeferredProfileReadingStatsLoader(this._get);
  final ContentLibraryGetter _get;
  @override
  Future<ProfileReadingStats> load() async => ContentLibraryProfileReadingStatsLoader(await _get()).load();
}

final class DeferredBookshelfMembershipLoader implements BookshelfMembershipLoader {
  const DeferredBookshelfMembershipLoader(this._get);
  final ContentLibraryGetter _get;
  @override
  Future<Iterable<BookshelfMembershipEntry>> load() async => ContentLibraryBookshelfMembershipLoader(await _get()).load();
}

final class DeferredBookCoverBytesLoader implements BookCoverBytesLoader {
  DeferredBookCoverBytesLoader(this._get, this._proxyManager, {this.resolveResource});

  final Future<Uri> Function(Uri)? resolveResource;

  final ContentLibraryGetter _get;
  final FlutterNetworkProxyManager _proxyManager;
  ContentLibrarySourceCoverPersistence? _persistence;
  Future<ContentLibrarySourceCoverPersistence>? _persistenceLoading;
  bool _disposed = false;

  @override
  Future<List<int>?> resolve(BookCoverRequest request) async => request.isLocal
      ? (await _get()).readLocalDocumentCover(LibraryItemId(request.remoteContentId))
      : (await _ensurePersistence()).resolve(request);

  Future<ContentLibrarySourceCoverPersistence> _ensurePersistence() async {
    if (_disposed) throw StateError('Deferred book cover loader is disposed.');
    final current = _persistence;
    if (current != null) return current;
    final active = _persistenceLoading;
    if (active != null) return active;
    final operation = _createPersistence();
    _persistenceLoading = operation;
    try {
      final created = await operation;
      if (_disposed) {
        await created.dispose();
        throw StateError('Deferred book cover loader is disposed.');
      }
      return _persistence = created;
    } finally {
      if (identical(_persistenceLoading, operation)) _persistenceLoading = null;
    }
  }

  Future<ContentLibrarySourceCoverPersistence> _createPersistence() async => ContentLibrarySourceCoverPersistence(
    await _get(),
    resolveResource: resolveResource,
    clientFactory: () => _proxyManager.createHttpClient(NetworkProxyTraffic.cover),
    clientConfigurationKey: () => _proxyManager.proxyUriFor(NetworkProxyTraffic.cover),
  );

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final current = _persistence;
    if (current != null) {
      await current.dispose();
      return;
    }
    final loading = _persistenceLoading;
    if (loading == null) return;
    try {
      await (await loading).dispose();
    } on Object {
      // A late initialization observes disposal and closes its own client.
    }
  }
}

final class DeferredDiscoveryBookshelfSaver implements DiscoveryBookshelfSaver {
  DeferredDiscoveryBookshelfSaver(
    this._get,
    this._gateway,
    this._membership, {
    required this.prefetchers,
    this.onMutationStarted,
    this.onMutationCommitted,
    this.onMutationFailed,
  });
  ContentLibraryDiscoveryBookshelfSaver? _delegate;
  ContentLibrary? _library;
  final ContentLibraryGetter _get;
  final SourceContentGateway _gateway;
  final BookshelfMembershipController _membership;
  final AppContentLibrarySourcePrefetcherCoordinator prefetchers;
  final void Function(DiscoveryBookshelfMutation mutation)? onMutationStarted;
  final void Function(DiscoveryBookshelfMutation mutation, LibraryItemSummary item)? onMutationCommitted;
  final void Function(DiscoveryBookshelfMutation mutation)? onMutationFailed;

  @override
  Future<void> save({
    required PluginSourceDescriptor source,
    PluginContentSummary? content,
    PluginContentDetail? detail,
    PluginChaptersResult? catalog,
  }) async {
    final library = await _get();
    if (!identical(_library, library)) {
      _library = library;
      _delegate = null;
    }
    final saver = _delegate ??= ContentLibraryDiscoveryBookshelfSaver(
      library,
      prefetcher: prefetchers.resolve(library, _gateway),
      membership: _membership,
      onMutationStarted: onMutationStarted,
      onMutationCommitted: (mutation, item) {
        _membership.markAdded(
          itemId: item.id.value,
          pluginId: mutation.request.pluginId,
          title: item.title,
          remoteContentId: item.source.remoteContentId,
        );
        onMutationCommitted?.call(
          mutation,
          LibraryItemSummary(
            id: item.id.value,
            title: item.title,
            contentKind: item.kind,
            author: item.author,
            coverUrl: item.coverUrl,
            coverOrientation: item.coverOrientation,
            coverPluginId: item.source.pluginId,
            coverPluginVersion: item.source.pluginVersion,
            coverRemoteContentId: item.source.remoteContentId,
            sourceName: item.sourceName,
            sourceUrl: item.sourceUrl,
            description: item.description,
            language: item.language,
            accessCode: item.accessCode,
            wordCount: item.wordCount,
            chapterCount: item.chapterCount,
            publishedAt: item.publishedAt,
            updatedAt: item.updatedAt,
            statusLabel: item.statusLabel,
            latestChapterId: item.latestChapterId,
            latestChapterTitle: item.latestChapterTitle,
            latestChapterUrl: item.latestChapterUrl,
            latestChapterUpdatedAt: item.latestChapterUpdatedAt,
            categories: item.categories,
            tags: item.tags,
            attributes: <LibraryItemSummaryAttribute>[
              for (final attribute in item.attributes)
                LibraryItemSummaryAttribute(key: attribute.key, label: attribute.label, value: attribute.value),
            ],
          ),
        );
      },
      onMutationFailed: onMutationFailed,
    );
    await saver.save(source: source, content: content, detail: detail, catalog: catalog);
  }
}

final class DeferredLibraryReaderLauncher implements SourceReaderLauncher, LocalShelfReaderPrewarmer {
  const DeferredLibraryReaderLauncher(
    this._get,
    this._gateway,
    this._prefetchers, [
    this._settings,
    this._chapterCacheTasks,
    this._proxyManager,
    this._bookRefreshCapability,
  ]);
  final ContentLibraryGetter _get;
  final SourceContentGateway _gateway;
  final AppContentLibrarySourcePrefetcherCoordinator _prefetchers;
  final AppSettingsManager? _settings;
  final ChapterCacheTaskController? _chapterCacheTasks;
  final FlutterNetworkProxyManager? _proxyManager;
  final ReaderBookRefreshCapability? _bookRefreshCapability;

  @override
  Future<ReaderLaunchRequest> launchSource({
    required BookshelfAddRequest book,
    required PluginChaptersResult catalog,
    required SourceReaderEntry entry,
  }) async {
    if ((book.kind != ContentKind.novel && book.kind != ContentKind.manga) ||
        catalog.pluginId != book.pluginId ||
        catalog.items.isEmpty ||
        (entry.chapterId != null && !catalog.items.any((chapter) => chapter.id == entry.chapterId))) {
      throw ArgumentError('Invalid source reader catalog or chapter.');
    }
    final library = await _get();
    final item = await library.ensureReadingItem(book);
    // Sync appends unseen chapters. A shorter or reordered source response
    // cannot displace the durable anchor or discard earlier chapter bodies.
    switch (item.kind) {
      case ContentKind.novel:
        await library.syncNovelCatalog(itemId: item.id, chapters: sourceNovelCatalog(catalog.items));
        return _textReader(library).launch(item.id.value, entry: entry);
      case ContentKind.manga:
        await library.syncMangaCatalog(itemId: item.id, chapters: sourceMangaCatalog(catalog.items));
        return _comicReader(library).launch(item.id.value, entry: entry);
      case ContentKind.audio || ContentKind.video:
        throw StateError('Media must be opened through its player host.');
    }
  }

  @override
  Future<ReaderLaunchRequest> launch(String libraryItemId) async {
    final library = await _get();
    final item = await library.getLibraryItem(LibraryItemId(libraryItemId));
    if (item == null) {
      return _textReader(library).launch(libraryItemId);
    }
    if (item.source.isLocal) return ContentLibraryLocalReader(library, _settings).launch(libraryItemId);
    return switch (item.kind) {
      ContentKind.novel => _textReader(library).launch(libraryItemId),
      ContentKind.manga => _comicReader(library).launch(libraryItemId),
      ContentKind.audio || ContentKind.video => throw StateError('Media shelf items must be opened through their player host.'),
    };
  }

  @override
  Future<ReaderLaunchRequest?> warmLocal(String libraryItemId) async {
    final library = await _get();
    final item = await library.getLibraryItem(LibraryItemId(libraryItemId));
    if (item == null || item.source.isLocal) return null;
    return switch (item.kind) {
      ContentKind.novel => _textReader(library).warmLocal(libraryItemId),
      ContentKind.manga => _comicReader(library).warmLocal(libraryItemId),
      ContentKind.audio || ContentKind.video => null,
    };
  }

  ContentLibrarySourceTextReader _textReader(ContentLibrary library) => ContentLibrarySourceTextReader(
    library,
    _gateway,
    _prefetchers.resolve(library, _gateway),
    _settings,
    _chapterCacheTasks,
    _bookRefreshCapability,
  );

  ContentLibrarySourceComicReader _comicReader(ContentLibrary library) => ContentLibrarySourceComicReader(
    library,
    _gateway,
    prefetcher: _prefetchers.resolve(library, _gateway),
    settings: _settings,
    httpClientFactory: _proxyManager == null ? null : createProxyAwareComicHttpClientFactory(_proxyManager),
    bookRefreshCapability: _bookRefreshCapability,
  );
}
