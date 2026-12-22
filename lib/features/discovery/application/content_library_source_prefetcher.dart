/// Lifecycle-scoped source prefetch. Catalog/body work is best effort and cannot
/// restore removed shelf entries; metadata commits require the original revision.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/persisted_source_detail.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/application/source_manga_projection.dart';
import 'package:mg_read/features/reader/data/novel_chapter_reads.dart';
import 'package:mg_read/features/reader/data/novel_chapter_request.dart';

typedef MangaShelfWarmOperation =
    Future<int> Function({required LibraryItem item, required List<PluginChapterSummary> chapters, required int followingChapterCount});

/// Warms the app-owned source data immediately after a book is added.
///
/// Novel and manga share catalog, configured chapter-body and detail work.
/// A validated novel body or manga manifest releases the waiting reader.
/// Image warming and subsequent chapters continue in the background.
/// Detail-page seeds bypass duplicate detail/catalog Runtime calls while
/// preserving the same persistence path. Audio and video are intentionally
/// outside this reader-owned pipeline.
final class ContentLibrarySourcePrefetcher {
  ContentLibrarySourcePrefetcher(
    this._library,
    this._gateway, {
    AppSettingsManager? settings,
    MangaShelfWarmOperation? mangaWarm,
    DiagnosticsManager? diagnostics,
  }) : _settings = settings,
       _mangaWarm = mangaWarm,
       _diagnostics = diagnostics;

  final ContentLibrary _library;
  final SourceContentGateway _gateway;
  final AppSettingsManager? _settings;
  final MangaShelfWarmOperation? _mangaWarm;
  final DiagnosticsManager? _diagnostics;
  final Map<String, Future<void>> _active = <String, Future<void>>{};
  final Map<String, PluginInvocationCancellation> _initial = {};
  final Map<String, Completer<void>> _readable = <String, Completer<void>>{};
  final Map<String, ContentLibraryPrefetchedNovelChapter> _prepared = <String, ContentLibraryPrefetchedNovelChapter>{};

  /// Starts one deduplicated warm-up without blocking the add-to-shelf UI.
  void start(LibraryItem item, {PluginContentDetail? initialDetail, PluginChaptersResult? initialCatalog}) {
    final source = item.source;
    if (item.kind != ContentKind.novel && item.kind != ContentKind.manga) return;
    final key = item.id.value;
    if (_active.containsKey(key)) return;
    final readable = Completer<void>();
    // A best-effort warm-up may fail before any reader is waiting. Keep the
    // error available to an explicit prepareForReading caller while handling
    // the otherwise-unobserved completer future.
    unawaited(readable.future.catchError((Object error, StackTrace stack) {}));
    _readable[key] = readable;
    final priority = _initial[key] = PluginInvocationCancellation(priority: PluginInvocationPriority.prefetch);
    final task = _run(item, source, readable, priority, initialDetail: initialDetail, initialCatalog: initialCatalog);
    _active[key] = task;
    unawaited(
      task.then<void>(
        (_) => _active.remove(key),
        onError: (Object error, StackTrace stack) {
          _active.remove(key);
        },
      ),
    );
  }

  /// Reuses an in-flight add-to-shelf warm-up only until a readable body is
  /// available. Optional detail projection work continues in the background.
  Future<void> prepareForReading(LibraryItem item) {
    start(item);
    _initial[item.id.value]?.promote(PluginInvocationPriority.foreground);
    return _readable[item.id.value]?.future ?? Future<void>.value();
  }

  /// Takes a memory body prepared for the reader while persistence is pending.
  ContentLibraryPrefetchedNovelChapter? takePreparedChapter(String libraryItemId) => _prepared.remove(libraryItemId);

  bool hasInFlight(String libraryItemId) => _active.containsKey(libraryItemId) || _readable.containsKey(libraryItemId);

  /// Waits for an already-started warm-up, mainly for host lifecycle tests.
  Future<void> waitFor(String libraryItemId) => _active[libraryItemId] ?? Future<void>.value();

  Future<void> _run(
    LibraryItem item,
    LibraryItemSource source,
    Completer<void> readable,
    PluginInvocationCancellation priority, {
    PluginContentDetail? initialDetail,
    PluginChaptersResult? initialCatalog,
  }) async {
    final diagnostics = _diagnostics;
    final span = diagnostics?.startSpan(
      AppDiagnosticEvents.readerPrefetch,
      attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
        'contentKind': DiagnosticValue.string(item.kind.code),
        'resultState': DiagnosticValue.string('started'),
      }),
    );
    var catalogCount = 0;
    var cachedChapterCount = 0;
    try {
      final seededDetail = initialDetail?.pluginId == source.pluginId && initialDetail?.summary.id == source.remoteContentId
          ? initialDetail
          : null;
      final seededCatalog = initialCatalog?.pluginId == source.pluginId ? initialCatalog : null;
      final detailFuture = seededDetail == null ? _loadDetail(source) : Future<PluginContentDetail?>.value(seededDetail);
      final catalogResult =
          seededCatalog ??
          await runCancellableSourceRequest<PluginChaptersResult>(
            _gateway,
            priority,
            () => _gateway.getChapters(pluginId: source.pluginId, id: source.remoteContentId),
          );
      if (catalogResult.items.isEmpty) {
        if (!readable.isCompleted) {
          readable.completeError(StateError('Source catalog is empty.'));
        }
        span?.complete(
          attributes: _attributes(contentKind: item.kind, catalogCount: 0, cachedChapterCount: 0, resultState: 'empty'),
        );
        return;
      }

      final chapterId = catalogResult.items.first.id;
      switch (item.kind) {
        case ContentKind.novel:
          final catalogWrite = _library.syncNovelCatalog(itemId: item.id, chapters: _toNovelCatalog(catalogResult.items));
          final first = await NovelChapterReads.forLibrary(
            _library,
            _gateway,
          ).load(item, chapterId, subscriber: priority, catalogReady: catalogWrite);
          catalogCount = await catalogWrite;
          final persistence = first.persistence;
          final prepared = ContentLibraryPrefetchedNovelChapter(chapterId: chapterId, text: first.content.text!, persistence: persistence);
          _prepared[item.id.value] = prepared;
          unawaited(
            persistence.then<void>(
              (_) {
                if (identical(_prepared[item.id.value], prepared)) _prepared.remove(item.id.value);
              },
              onError: (Object error, StackTrace stack) {
                if (identical(_prepared[item.id.value], prepared)) _prepared.remove(item.id.value);
              },
            ),
          );
          if (!readable.isCompleted) readable.complete();
          await persistence;
          cachedChapterCount = 1;
          cachedChapterCount += await _warmFollowingNovelChapters(item, catalogResult.items);
        case ContentKind.manga:
          final results = await Future.wait<Object>([
            _library.syncMangaCatalog(itemId: item.id, chapters: _toMangaCatalog(catalogResult.items)),
            runCancellableSourceRequest(
              _gateway,
              priority,
              () => _gateway.getContent(pluginId: source.pluginId, id: source.remoteContentId, chapterId: chapterId),
            ),
          ]);
          catalogCount = results.first as int;
          final projection = projectSourceMangaChapter(results.last as PluginChapterContent, chapterId);
          final session = await _library.openMangaReaderSession(item.id);
          final entry = await session?.itemByRemoteIdentity(chapterId);
          if (entry == null) throw StateError('Synchronized manga chapter is unavailable.');
          await _library.cacheMangaChapter(entryId: entry.id, pages: projection.descriptors);
          if (!readable.isCompleted) readable.complete();
          final mangaWarm = _mangaWarm;
          if (mangaWarm == null) {
            cachedChapterCount = 1;
          } else {
            cachedChapterCount = await mangaWarm(item: item, chapters: catalogResult.items, followingChapterCount: _followingChapterCount);
          }
        case ContentKind.audio || ContentKind.video:
          throw StateError('Media does not use reader prefetch.');
      }

      // Catalog and first body are the reading readiness boundary.  Detail is
      // a best-effort shelf projection and must not keep a shelf tap waiting
      // after the first readable chapter is already durable.
      if (!readable.isCompleted) readable.complete();

      final detail = await detailFuture;
      if (detail != null) {
        await _library.updateExistingLibraryItem(
          item,
          BookshelfAddRequest(
            title: detail.summary.title.isEmpty ? item.title : detail.summary.title,
            author: detail.summary.author ?? item.author,
            kind: item.kind,
            pluginId: source.pluginId,
            pluginVersion: source.pluginVersion,
            remoteContentId: source.remoteContentId,
            coverUrl: detail.summary.coverUrl ?? item.coverUrl,
            coverOrientation: switch (detail.summary.coverOrientation) {
              PluginCoverOrientation.landscape => CoverOrientation.landscape,
              PluginCoverOrientation.portrait => CoverOrientation.portrait,
              PluginCoverOrientation.square => CoverOrientation.square,
            },
            sourceName: detail.sourceName.isEmpty ? item.sourceName : detail.sourceName,
            sourceUrl: detail.catalogUrl ?? detail.summary.url ?? item.sourceUrl,
            description: detail.summary.description,
            language: detail.summary.language,
            accessCode: detail.summary.access.code,
            wordCount: detail.summary.wordCount,
            chapterCount: detail.summary.chapterCount,
            publishedAt: detail.summary.publishedAt,
            updatedAt: detail.summary.updatedAt,
            statusLabel: _statusLabel(detail.summary.status),
            latestChapterId: detail.summary.latestChapter?.id,
            latestChapterTitle: detail.summary.latestChapter?.title,
            latestChapterUrl: detail.summary.latestChapter?.url,
            latestChapterUpdatedAt: detail.summary.latestChapter?.updatedAt,
            categories: detail.summary.categories,
            tags: detail.summary.tags,
            attributes: <LibraryItemAttribute>[
              for (final attribute in detail.summary.attributes)
                LibraryItemAttribute(key: attribute.key, label: attribute.label, value: attribute.value),
            ],
            sourceDetail: encodePersistedSourceDetail(detail),
            labels: <String>[
              ...detail.summary.categories,
              ...detail.summary.tags,
              for (final attribute in detail.summary.attributes) attribute.value,
            ],
          ),
        );
      }
      span?.complete(
        attributes: _attributes(
          contentKind: item.kind,
          catalogCount: catalogCount,
          cachedChapterCount: cachedChapterCount,
          resultState: 'complete',
        ),
      );
    } on Object {
      if (!readable.isCompleted) {
        readable.completeError(StateError('Reader preparation failed.'));
      }
      span?.fail(
        attributes: _attributes(
          contentKind: item.kind,
          catalogCount: catalogCount,
          cachedChapterCount: cachedChapterCount,
          resultState: catalogCount == 0 ? 'failed' : 'partial',
          errorCode: 'prefetch_failed',
        ),
      );
      // This is intentionally best effort. A later reader launch retries the
      // source and preserves whatever catalog/body data already committed.
    } finally {
      _readable.remove(item.id.value);
      _initial.remove(item.id.value);
    }
  }

  int get _followingChapterCount {
    final settings = _settings;
    if (settings == null || !settings.supports(AppSettingKeys.novelPreloadChapterCount)) {
      return 0;
    }
    return settings.get(AppSettingKeys.novelPreloadChapterCount);
  }

  Future<int> _warmFollowingNovelChapters(LibraryItem item, List<PluginChapterSummary> chapters) async {
    var cached = 0;
    final reads = NovelChapterReads.forLibrary(_library, _gateway);
    final background = PluginInvocationCancellation(priority: PluginInvocationPriority.prefetch);
    final int end = (1 + _followingChapterCount).clamp(1, chapters.length);
    for (var index = 1; index < end; index++) {
      if ((await _library.getLibraryItem(item.id))?.state != 'active') break;
      final chapter = chapters[index];
      try {
        final read = await reads.load(item, chapter.id, subscriber: background);
        await read.persistence;
        cached++;
      } on Object catch (error) {
        if (chapterNeedsInteraction(error)) break;
        // Shelf warming is best effort per chapter. A later reader preload can
        // retry one failed chapter without discarding the chapters already saved.
      }
    }
    return cached;
  }

  Future<PluginContentDetail?> _loadDetail(LibraryItemSource source) async {
    try {
      return await runCancellableSourceRequest(
        _gateway,
        PluginInvocationCancellation(priority: PluginInvocationPriority.prefetch),
        () => _gateway.getDetail(pluginId: source.pluginId, id: source.remoteContentId),
      );
    } on Object {
      return null;
    }
  }

  List<SourceNovelCatalogChapter> _toNovelCatalog(Iterable<PluginChapterSummary> chapters) => [
    for (var index = 0; index < chapters.length; index += 1)
      SourceNovelCatalogChapter(
        remoteIdentity: chapters.elementAt(index).id,
        title: chapters.elementAt(index).title,
        index: index,
        wordCount: chapters.elementAt(index).wordCount,
        chapterUrl: chapters.elementAt(index).url,
      ),
  ];

  List<MangaChapterDescriptor> _toMangaCatalog(Iterable<PluginChapterSummary> chapters) => [
    for (final chapter in chapters)
      MangaChapterDescriptor(remoteIdentity: chapter.id, title: chapter.title, index: chapter.order, pages: const <MangaPageDescriptor>[]),
  ];

  String? _statusLabel(PluginContentStatus status) => switch (status) {
    PluginContentStatus.ongoing => '连载',
    PluginContentStatus.completed => '已完结',
    PluginContentStatus.hiatus => '暂停更新',
    PluginContentStatus.unknown => null,
  };

  DiagnosticObjectValue _attributes({
    required ContentKind contentKind,
    required int catalogCount,
    required int cachedChapterCount,
    required String resultState,
    String? errorCode,
  }) => DiagnosticObjectValue(<String, DiagnosticValue>{
    'contentKind': DiagnosticValue.string(contentKind.code),
    'chapterCount': DiagnosticValue.int64(catalogCount),
    'cachedChapterCount': DiagnosticValue.int64(cachedChapterCount),
    'resultState': DiagnosticValue.string(resultState),
    if (errorCode != null) 'errorCode': DiagnosticValue.string(errorCode),
  });
}

/// One validated first chapter shared with a reader before its cache write ends.
final class ContentLibraryPrefetchedNovelChapter {
  const ContentLibraryPrefetchedNovelChapter({required this.chapterId, required this.text, required this.persistence});

  final String chapterId;
  final String text;
  final Future<void> persistence;
}
