/// Content Library-backed text reader launcher and session adapter.
///
/// Durable chapter bodies remain owned by Content Library. The live adapter
/// keeps at most two recently used bodies within a 128 KiB logical UTF-16
/// budget, without scanning or encoding text on the first-content path.
/// Remote reads use bounded retries; shared loads expire so a stalled request
/// cannot keep later page turns attached to the same Future indefinitely.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/features/reader/application/reader_launch_failure.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/application/shelf_reader_launch_coordinator.dart';
import 'package:mg_read/features/reader/data/bounded_reader_session_cache.dart';
import 'package:mg_read/features/reader/data/content_library_text_reader_state_store.dart';
import 'package:mg_read/features/reader/data/novel_chapter_request.dart';
import 'package:mg_read/features/reader/data/novel_chapter_reads.dart';

/// Opens an online novel with app-owned reading state and a typed source gateway.
///
/// Whole-book cache requests are handed to the app-global task controller;
/// each selected chapter is committed through the immutable library session.
///
/// Shelf launches use the app-owned fixed catalog upper bound and only ask the
/// source gateway for the selected chapter when its local body is unavailable.
/// Both normal and prewarmed requests must retain the app-owned cached cover;
/// [ReaderEntryTransition] deliberately performs no network cover request.
final class ContentLibrarySourceTextReader implements LibraryReaderLauncher, LocalShelfReaderPrewarmer {
  const ContentLibrarySourceTextReader(
    this._library,
    this._gateway, [
    this._prefetcher,
    this._settings,
    this._chapterCacheTasks,
    this._bookRefreshCapability,
  ]);

  final ContentLibrary _library;
  final SourceContentGateway _gateway;
  final ContentLibrarySourcePrefetcher? _prefetcher;
  final AppSettingsManager? _settings;
  final ChapterCacheTaskController? _chapterCacheTasks;
  final ReaderBookRefreshCapability? _bookRefreshCapability;

  @override
  Future<NovelReaderLaunchRequest> launch(String libraryItemId, {SourceReaderEntry? entry}) async {
    final itemId = LibraryItemId(libraryItemId);
    var session = await _library.openNovelReaderSession(itemId);
    var item = session?.item ?? await _library.getLibraryItem(itemId);
    if (item == null) {
      throw _failure(ReaderLaunchFailureReason.shelfItemMissing, AppErrorCode.notFound);
    }
    if (item.kind != ContentKind.novel) {
      throw _failure(ReaderLaunchFailureReason.unsupportedContentKind, AppErrorCode.unsupported);
    }
    ContentLibraryPrefetchedNovelChapter? prefetchedChapter;
    if (_prefetcher?.hasInFlight(item.id.value) == true) {
      try {
        await _prefetcher!.prepareForReading(item);
        prefetchedChapter = _prefetcher.takePreparedChapter(item.id.value);
      } on Object {
        // A failed background warm-up is retried through the typed gateway.
      }
      item = await _library.getLibraryItem(item.id) ?? item;
      session = await _library.openNovelReaderSession(item.id);
    }
    if (session == null && entry != null) {
      throw _failure(ReaderLaunchFailureReason.sourceCatalogEmpty, AppErrorCode.notFound);
    }
    final request = session == null
        ? await _launchLiveSession(item, item.source)
        : await _launchLocalSession(item, session, entry: entry, prefetchedChapter: prefetchedChapter);
    final cover = entry?.coverBytes;
    if (cover != null && cover.isNotEmpty) return request.withEntryCoverBytes(cover);
    return _attachCachedCover(item, request);
  }

  @override
  Future<NovelReaderLaunchRequest?> warmLocal(String libraryItemId) async {
    final session = await _library.openNovelReaderSession(LibraryItemId(libraryItemId));
    if (session == null) return null;
    final item = session.item;
    final target = session.initialChapter;
    final content = await session.readContent(target);
    if (content is! NovelChapterContent) return null;
    final request = _buildSessionRequest(
      item: item,
      source: item.source,
      session: session,
      initialEntry: target,
      initialContent: content,
      preparationKind: ReaderLaunchPreparationKind.memory,
    );
    return _attachCachedCover(item, request);
  }

  Future<NovelReaderLaunchRequest> _attachCachedCover(LibraryItem item, NovelReaderLaunchRequest request) async {
    final bytes = await _readCachedCover(item);
    return bytes == null ? request : request.withEntryCoverBytes(bytes);
  }

  Future<List<int>?> _readCachedCover(LibraryItem item) async {
    try {
      final url = item.coverUrl;
      if (url == null) return null;
      final source = item.source;
      final bytes = await _library.readCover(
        CoverKey(pluginId: source.pluginId, pluginVersion: source.pluginVersion, remoteContentId: source.remoteContentId, coverUrl: url),
      );
      return bytes == null || bytes.isEmpty ? null : bytes;
    } on Object {
      // Cache damage or a miss must not turn a usable shelf reading session
      // into a launch failure; only the entry transition loses its artwork.
      return null;
    }
  }

  Future<NovelReaderLaunchRequest> _launchLocalSession(
    LibraryItem item,
    NovelReaderSession session, {
    SourceReaderEntry? entry,
    ContentLibraryPrefetchedNovelChapter? prefetchedChapter,
  }) async {
    final chapterId = entry?.chapterId;
    final target = chapterId == null ? session.initialChapter : await session.itemByRemoteIdentity(chapterId);
    if (target == null) {
      throw _failure(ReaderLaunchFailureReason.sourceCatalog, AppErrorCode.notFound);
    }
    ReadableContent? content;
    var preparationKind = ReaderLaunchPreparationKind.persistent;
    var networkPreparationElapsed = Duration.zero;
    Future<void>? initialWrite = prefetchedChapter?.persistence;
    if (prefetchedChapter?.chapterId == target.remoteIdentity) {
      content = NovelChapterContent(text: prefetchedChapter!.text);
      preparationKind = ReaderLaunchPreparationKind.memory;
    } else {
      initialWrite = null;
      content = await session.readContent(target);
    }
    if (content is! NovelChapterContent) {
      final networkStopwatch = Stopwatch()..start();
      var reusedInFlight = false;
      if (_prefetcher?.hasInFlight(item.id.value) == true) {
        try {
          await _prefetcher!.prepareForReading(item);
          content = await session.readContent(target);
          reusedInFlight = content is NovelChapterContent;
        } on Object {
          // Continue with the targeted chapter request below.
        }
      }
      if (!reusedInFlight) {
        final chapter = await _resolve(
          ReaderLaunchFailureReason.sourceContentKind,
          () => NovelChapterReads.forLibrary(_library, _gateway).load(item, target.remoteIdentity),
        );
        initialWrite = chapter.persistence;
        content = NovelChapterContent(text: chapter.content.text!);
      }
      preparationKind = ReaderLaunchPreparationKind.network;
      networkStopwatch.stop();
      networkPreparationElapsed = networkStopwatch.elapsed;
    }
    final preparedContent = content;
    if (preparedContent is! NovelChapterContent) {
      throw _failure(ReaderLaunchFailureReason.sourceContentKind, AppErrorCode.notFound);
    }
    return _buildSessionRequest(
      item: item,
      source: item.source,
      session: session,
      initialEntry: target,
      initialContent: preparedContent,
      entry: entry,
      preparationKind: preparationKind,
      networkPreparationElapsed: networkPreparationElapsed,
      initialWrite: initialWrite,
    );
  }

  /// A newly added item fetches catalog first, then overlaps its one catalog
  /// transaction with the target chapter network request.
  Future<NovelReaderLaunchRequest> _launchLiveSession(LibraryItem item, LibraryItemSource source) async {
    final networkStopwatch = Stopwatch()..start();
    final remoteCatalog = await _resolve(
      ReaderLaunchFailureReason.sourceCatalog,
      () => _gateway.getChapters(pluginId: source.pluginId, id: source.remoteContentId),
    );
    if (remoteCatalog.items.isEmpty) {
      throw _failure(ReaderLaunchFailureReason.sourceCatalogEmpty, AppErrorCode.notFound);
    }
    final savedProgress = await _library.loadProgress(item.id);
    final requestedChapterId =
        savedProgress is LibraryReadingProgress && remoteCatalog.items.any((chapter) => chapter.id == savedProgress.chapterId)
        ? savedProgress.chapterId
        : remoteCatalog.items.first.id;
    final catalogFuture = _library.syncNovelCatalog(
      itemId: item.id,
      chapters: remoteCatalog.items
          .map(
            (chapter) => SourceNovelCatalogChapter(
              remoteIdentity: chapter.id,
              title: chapter.title,
              index: chapter.order,
              wordCount: chapter.wordCount,
              chapterUrl: chapter.url,
            ),
          )
          .toList(growable: false),
    );
    final chapter = await _resolve(
      ReaderLaunchFailureReason.sourceContentKind,
      () => NovelChapterReads.forLibrary(_library, _gateway).load(item, requestedChapterId, catalogReady: catalogFuture),
    );
    final localSession = await _library.openNovelReaderSession(item.id);
    if (localSession == null) {
      throw StateError('Catalog append was not committed.');
    }
    final initialEntry = await localSession.itemByRemoteIdentity(requestedChapterId);
    if (initialEntry == null) throw StateError('Requested chapter no longer exists.');
    final initialContent = chapter.content;
    networkStopwatch.stop();
    final initialWrite = chapter.persistence;
    return _buildSessionRequest(
      item: item,
      source: source,
      session: localSession,
      initialEntry: initialEntry,
      initialContent: NovelChapterContent(text: initialContent.text!),
      preparationKind: ReaderLaunchPreparationKind.network,
      networkPreparationElapsed: networkStopwatch.elapsed,
      initialWrite: initialWrite,
    );
  }

  NovelReaderLaunchRequest _buildSessionRequest({
    required LibraryItem item,
    required LibraryItemSource source,
    required NovelReaderSession session,
    required CatalogEntry initialEntry,
    required NovelChapterContent initialContent,
    required ReaderLaunchPreparationKind preparationKind,
    SourceReaderEntry? entry,
    Duration networkPreparationElapsed = Duration.zero,
    Future<void>? initialWrite,
  }) {
    final chapterAccess = _SessionNovelChapterAccess(
      library: _library,
      session: session,
      item: item,
      source: source,
      gateway: _gateway,
      cacheTasks: _chapterCacheTasks,
      initialEntry: initialEntry,
      initialContent: initialContent,
      initialWrite: initialWrite,
    );
    final dataSource = _SessionTextReaderDataSource(
      library: _library,
      item: item,
      session: session,
      chapterAccess: chapterAccess,
      sourceKind: preparationKind == ReaderLaunchPreparationKind.network ? ReaderBookSourceKind.remote : ReaderBookSourceKind.local,
    );
    final stateStore = ContentLibraryTextReaderStateStore(
      _library,
      itemId: item.id,
      settings: _settings,
      initialProgress: session.progress,
      selectedChapter: entry?.chapterId == null ? null : dataSource.chapterInfo(initialEntry),
      progressAlreadyLoaded: true,
    );
    return NovelReaderLaunchRequest(
      bookId: item.id.value,
      dataSource: dataSource,
      stateStore: stateStore,
      seed: ReaderSessionSeed(
        book: dataSource.bookInfo,
        initialChapter: dataSource.chapterInfo(initialEntry),
        initialContent: dataSource.chapterContent(initialEntry, initialContent),
        catalogTotal: session.catalogCount,
      ),
      chapterPreloadCount: _settings?.get(AppSettingKeys.novelPreloadChapterCount) ?? 1,
      observer: _TimedReaderObserver(stateStore, null),
      extensions: ReaderExtensions(
        chapterStateCapability: chapterAccess,
        chapterCacheCapability: _chapterCacheTasks == null ? null : chapterAccess,
        chapterRefreshCapability: chapterAccess,
        bookRefreshCapability: item.isOnShelf ? _bookRefreshCapability : null,
        onAddToBookshelf: item.isOnShelf ? null : entry?.onAddToBookshelf,
      ),
      estimatedWarmBytes: utf8.encode(initialContent.text).length,
      preparationKind: preparationKind,
      networkPreparationElapsed: preparationKind == ReaderLaunchPreparationKind.network ? networkPreparationElapsed : Duration.zero,
    );
  }

  Future<T> _resolve<T>(ReaderLaunchFailureReason reason, Future<T> Function() action) async {
    try {
      return await action();
    } on ReaderLaunchFailure {
      rethrow;
    } on Object catch (error) {
      throw ReaderLaunchFailure(reason: reason, error: AppError.fromUnknown(error));
    }
  }

  ReaderLaunchFailure _failure(ReaderLaunchFailureReason reason, AppErrorCode code) =>
      ReaderLaunchFailure(reason: reason, error: AppError.fromCode(code));
}

/// Preserves host callbacks while synchronizing foreground reading duration.
final class _TimedReaderObserver extends ReaderObserver {
  const _TimedReaderObserver(this._stateStore, this._delegate);

  final ContentLibraryTextReaderStateStore _stateStore;
  final ReaderObserver? _delegate;

  @override
  Future<void> onSessionStarted(String bookId) async {
    _stateStore.startSession();
    await _delegate?.onSessionStarted(bookId);
  }

  @override
  Future<void> onSessionEnded(String bookId, ReaderProgress? progress) async {
    _stateStore.finishSession();
    await _delegate?.onSessionEnded(bookId, progress);
  }

  @override
  Future<void> onLifecycleChanged(ReaderLifecycleState state, ReaderProgress? progress) async {
    _stateStore.onLifecycleChanged(state);
    await _delegate?.onLifecycleChanged(state, progress);
  }

  @override
  Future<void> onChapterChanged(ReaderChapterInfo chapter) async {
    await _delegate?.onChapterChanged(chapter);
  }

  @override
  Future<void> onFirstContentPresented(ReaderFirstContentPresentation presentation) async {
    await _delegate?.onFirstContentPresented(presentation);
  }

  @override
  Future<void> onFailure(ReaderFailure failure) async {
    await _delegate?.onFailure(failure);
  }

  @override
  Future<void> onExitRequested(ReaderProgress? progress) async {
    await _delegate?.onExitRequested(progress);
  }
}

/// Host-side cache and mutable state exposed through the reader's public API.
final class _SessionNovelChapterAccess
    implements ReaderChapterStateCapability, ReaderChapterCacheCapability, ReaderChapterRefreshCapability {
  static const int _maximumMemoryWeight = 128 * 1024;

  _SessionNovelChapterAccess({
    required this.library,
    required this.session,
    required this.item,
    required this.source,
    required this.gateway,
    required this.cacheTasks,
    required CatalogEntry initialEntry,
    required NovelChapterContent initialContent,
    Future<void>? initialWrite,
  }) {
    // Remote content remains immediately readable from session memory, but it
    // is only reported as cached after the background object-store write has
    // actually succeeded.
    if (initialWrite == null) {
      _cachedChapterIds.add(initialEntry.remoteIdentity);
    } else {
      _trackInitialWrite(initialEntry.remoteIdentity, initialWrite);
    }
    _memoryByRemoteId[initialEntry.remoteIdentity] = initialContent.text;
  }

  final ContentLibrary library;
  NovelReaderSession session;
  final LibraryItem item;
  final LibraryItemSource source;
  final SourceContentGateway gateway;
  final ChapterCacheTaskController? cacheTasks;
  final BoundedReaderSessionCache<String, String> _memoryByRemoteId = BoundedReaderSessionCache<String, String>(
    maxEntries: 2,
    maxWeight: _maximumMemoryWeight,
    // Dart String.length is O(1). This UTF-16 payload estimate avoids
    // re-encoding a whole chapter on the reader's first-content path.
    weightOf: (String _, String text) => text.length * 2,
  );
  final Set<String> _readChapterIds = <String>{};
  final Set<String> _cachedChapterIds = <String>{};
  final Set<String> _failedChapterIds = <String>{};
  late final _reads = NovelChapterReads.forLibrary(library, gateway);
  final Map<String, Future<void>> _writing = <String, Future<void>>{};

  Future<NovelReaderSession?> refreshSession() async {
    final refreshed = await library.openNovelReaderSession(item.id);
    if (refreshed == null) return null;
    session = refreshed;
    return refreshed;
  }

  Future<PluginChapterContent> load(String chapterId, [PluginInvocationCancellation? subscriber]) async {
    final entry = await session.itemByRemoteIdentity(chapterId);
    if (entry == null) throw ArgumentError.value(chapterId, 'chapterId', 'Unknown chapter.');
    final memory = _memoryByRemoteId[chapterId];
    if (memory != null) return _pluginContent(entry, memory);
    try {
      final read = await _reads.load(item, chapterId, subscriber: subscriber);
      _memoryByRemoteId[chapterId] = read.content.text!;
      _failedChapterIds.remove(chapterId);
      if (read.fromDisk) {
        _cachedChapterIds.add(chapterId);
      } else {
        _trackInitialWrite(chapterId, read.persistence);
      }
      return read.content;
    } on Object {
      if (subscriber?.isCancelled != true) _failedChapterIds.add(chapterId);
      rethrow;
    }
  }

  @override
  Future<TextChapterContent> refreshChapter(String bookId, String chapterId) async {
    _requireBook(bookId);
    final entry = await session.itemByRemoteIdentity(chapterId);
    if (entry == null) throw ArgumentError.value(chapterId, 'chapterId', 'Unknown chapter.');
    final refreshed = await _reads.load(item, chapterId, refresh: true);
    await _trackWrite(chapterId, refreshed.persistence);
    final text = refreshed.content.text!;
    _memoryByRemoteId[chapterId] = text;
    _cachedChapterIds.add(chapterId);
    _failedChapterIds.remove(chapterId);
    return _SessionTextReaderDataSource.chapterContentFor(entry, NovelChapterContent(text: text), title: refreshed.content.title);
  }

  Future<void> _trackWrite(String chapterId, Future<void> write) {
    _writing[chapterId] = write;
    return write.whenComplete(() {
      if (identical(_writing[chapterId], write)) _writing.remove(chapterId);
    });
  }

  void _trackInitialWrite(String chapterId, Future<void> write) {
    final tracked = _trackWrite(chapterId, write);
    unawaited(
      tracked.then<void>(
        (_) {
          _cachedChapterIds.add(chapterId);
          _failedChapterIds.remove(chapterId);
        },
        onError: (Object error, StackTrace stack) {
          _cachedChapterIds.remove(chapterId);
          _failedChapterIds.add(chapterId);
        },
      ),
    );
  }

  PluginChapterContent _pluginContent(CatalogEntry entry, String text) => PluginChapterContent(
    pluginId: source.pluginId,
    sourceName: item.sourceName ?? '书架缓存',
    contentKind: PluginContentKind.novel,
    chapterId: entry.remoteIdentity,
    title: entry.title,
    updatedAt: null,
    text: text,
    pages: const <PluginMangaPage>[],
  );

  @override
  Future<Map<String, ReaderChapterState>> loadChapterStates(String bookId, List<String> chapterIds) async {
    _requireBook(bookId);
    final progress = session.progress;
    final entries = await session.itemsByRemoteIdentities(chapterIds);
    final states = <String, ReaderChapterState>{};
    for (final chapterId in chapterIds) {
      final entry = entries[chapterId];
      if (entry == null) continue;
      states[chapterId] = ReaderChapterState(
        chapterId: chapterId,
        availability: _availability(entry),
        wordCount: entry.wordCount,
        hasBeenRead: _readChapterIds.contains(chapterId) || (progress != null && entry.index <= progress.chapterIndex),
      );
    }
    return states;
  }

  @override
  Future<void> markRead(String bookId, String chapterId) async {
    _requireBook(bookId);
    _readChapterIds.add(chapterId);
  }

  @override
  Future<void> startCaching(String bookId, ReaderChapterCacheRequest request) async {
    _requireBook(bookId);
    final tasks = cacheTasks;
    if (tasks == null) throw StateError('Chapter caching is unavailable.');
    if (request.chapterCount > session.catalogCount) {
      throw RangeError.range(request.chapterCount, 0, session.catalogCount, 'request.chapterCount');
    }
    final subscription = PluginInvocationCancellation(priority: PluginInvocationPriority.download);
    tasks.start(
      bookTitle: item.title,
      total: request.chapterCount,
      concurrency: request.concurrency,
      delay: request.delay,
      cacheChapter: (index) => _cacheChapterAtIndex(index, subscription),
      verificationSource: (pluginId: source.pluginId, pluginName: item.sourceName ?? source.pluginId),
      onCancel: subscription.cancel,
    );
  }

  Future<ChapterCacheItemResult> _cacheChapterAtIndex(int index, PluginInvocationCancellation subscription) async {
    final entry = await session.itemAtIndex(index);
    if (entry == null) throw RangeError.index(index, List<void>.filled(session.catalogCount, null));
    final chapterId = entry.remoteIdentity;
    if (entry.contentStatus == 'ready' || _cachedChapterIds.contains(chapterId)) {
      return ChapterCacheItemResult.alreadyCached;
    }
    try {
      final writing = _writing[chapterId];
      if (writing != null) {
        await writing;
        return ChapterCacheItemResult.alreadyCached;
      }
      if (subscription.isCancelled) throw cancelledChapterRequest;
      final memory = _memoryByRemoteId[chapterId];
      if (memory != null) {
        await _trackWrite(chapterId, session.refreshChapter(entry: entry, text: memory));
      } else {
        final read = await _reads.load(item, chapterId, subscriber: subscription);
        await read.persistence;
        if (read.fromDisk) return ChapterCacheItemResult.alreadyCached;
      }
      _cachedChapterIds.add(chapterId);
      _failedChapterIds.remove(chapterId);
      return ChapterCacheItemResult.downloaded;
    } on Object catch (error) {
      if (chapterNeedsInteraction(error)) return ChapterCacheItemResult.interactionRequired;
      if (!subscription.isCancelled) _failedChapterIds.add(chapterId);
      rethrow;
    }
  }

  ReaderChapterAvailability _availability(CatalogEntry entry) {
    if (entry.contentStatus == 'ready' || _cachedChapterIds.contains(entry.remoteIdentity)) {
      return ReaderChapterAvailability.downloaded;
    }
    if (_reads.isLoading(item, entry.remoteIdentity) || _writing.containsKey(entry.remoteIdentity)) {
      return ReaderChapterAvailability.downloading;
    }
    if (_failedChapterIds.contains(entry.remoteIdentity)) {
      return ReaderChapterAvailability.failed;
    }
    return ReaderChapterAvailability.notDownloaded;
  }

  ReaderChapterAvailability availabilityFor(CatalogEntry entry) => _availability(entry);

  void _requireBook(String bookId) {
    if (bookId != item.id.value) {
      throw ArgumentError.value(bookId, 'bookId', 'Unexpected reader book ID.');
    }
  }
}

final class _SessionTextReaderDataSource implements TextReaderDataSource, ReaderCatalogRefreshDataSource, ScheduledTextReaderDataSource {
  _SessionTextReaderDataSource({
    required this.library,
    required this.item,
    required this.session,
    required this.chapterAccess,
    required this.sourceKind,
  });

  final ContentLibrary library;
  LibraryItem item;
  NovelReaderSession session;
  final _SessionNovelChapterAccess chapterAccess;
  final ReaderBookSourceKind sourceKind;

  ReaderBookInfo get bookInfo => ReaderBookInfo(
    id: item.id.value,
    title: item.title,
    author: item.author,
    description: item.description,
    sourceName: item.sourceName ?? '书架缓存',
    sourceUrl: item.sourceUrl,
    coverUrl: item.coverUrl,
    wordCount: item.wordCount,
    chapterCount: item.chapterCount ?? session.catalogCount,
    statusLabel: item.statusLabel,
    latestChapterTitle: item.latestChapterTitle,
    latestChapterUrl: item.latestChapterUrl,
    labels: item.labels,
    sourceKind: sourceKind,
  );

  @override
  Future<ReaderBookInfo> loadBookInfo(String bookId) async {
    _requireBook(bookId);
    return bookInfo;
  }

  @override
  Future<void> refreshCatalog(String bookId) async {
    _requireBook(bookId);
    final refreshed = await chapterAccess.refreshSession();
    if (refreshed != null) session = refreshed;
    item = await library.getLibraryItem(item.id) ?? item;
  }

  @override
  Future<ChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 100}) async {
    _requireBook(bookId);
    final page = await session.page(after: cursor, limit: pageSize.clamp(1, 500));
    return ChapterCatalogPage(
      items: [for (final entry in page.items) chapterInfo(entry)],
      total: session.catalogCount,
      hasMore: page.nextCursor != null,
      nextCursor: page.nextCursor,
    );
  }

  @override
  Future<ReaderChapterInfo> loadChapterAtIndex(String bookId, int index) async {
    _requireBook(bookId);
    final entry = await session.itemAtIndex(index);
    if (entry == null) throw RangeError.index(index, session.catalogCount);
    return chapterInfo(entry);
  }

  @override
  Future<TextChapterContent> loadChapterContent(String bookId, String chapterId) => _loadChapter(bookId, chapterId);

  @override
  Future<TextChapterContent> loadScheduledChapter(String bookId, String chapterId, ValueListenable<ReaderChapterPriority?> priority) async {
    try {
      return await runReaderChapterLoad(priority, (owner) => _loadChapter(bookId, chapterId, owner));
    } on ReaderFailure {
      rethrow;
    } on Object catch (error) {
      if (priority.value == null || error == cancelledChapterRequest) rethrow;
      final source = item.source;
      throw ReaderFailure(
        ReaderFailureKind.data,
        '小说正文暂时无法加载，请检查数据源或网络后重试。',
        code: 'source_text_content_load_failed',
        location: '请求小说章节正文',
        cause: AppError.fromUnknown(
          error,
        ).withContext(location: 'source=${source.pluginId}; book=${source.remoteContentId}; chapter=$chapterId'),
      );
    }
  }

  Future<TextChapterContent> _loadChapter(String bookId, String chapterId, [PluginInvocationCancellation? subscriber]) async {
    _requireBook(bookId);
    final content = await chapterAccess.load(chapterId, subscriber);
    final entry = await session.itemByRemoteIdentity(chapterId);
    return chapterContentFor(
      entry,
      NovelChapterContent(text: content.text ?? ''),
      chapterId: chapterId,
      title: content.title,
      contentVersion: content.updatedAt?.toUtc().toIso8601String(),
    );
  }

  ReaderChapterInfo chapterInfo(CatalogEntry entry) => ReaderChapterInfo(
    id: entry.remoteIdentity,
    title: entry.title,
    index: entry.index,
    availability: chapterAccess.availabilityFor(entry),
    wordCount: entry.wordCount,
  );

  TextChapterContent chapterContent(CatalogEntry entry, NovelChapterContent content) => chapterContentFor(entry, content);

  static TextChapterContent chapterContentFor(
    CatalogEntry? entry,
    NovelChapterContent content, {
    String? chapterId,
    String? title,
    String? contentVersion,
  }) {
    final id = chapterId ?? entry!.remoteIdentity;
    return TextChapterContent(
      chapterId: id,
      title: title ?? entry?.title ?? id,
      paragraphs: _readerParagraphs(id, content.text),
      contentVersion: contentVersion ?? entry?.contentVersion.toString(),
      chapterUrl: entry?.chapterUrl?.toString(),
    );
  }

  void _requireBook(String bookId) {
    if (bookId != item.id.value) {
      throw ArgumentError.value(bookId, 'bookId');
    }
  }
}

List<TextParagraph> _readerParagraphs(String chapterId, String text) {
  final paragraphs = <TextParagraph>[];
  for (final line in text.split(RegExp(r'\r?\n\s*\r?\n'))) {
    final value = line.trim();
    if (value.isEmpty) continue;
    paragraphs.add(TextParagraph(id: '$chapterId:paragraph:${paragraphs.length}', text: value));
  }
  return paragraphs.isEmpty ? <TextParagraph>[TextParagraph(id: '$chapterId:paragraph:0', text: '')] : paragraphs;
}
