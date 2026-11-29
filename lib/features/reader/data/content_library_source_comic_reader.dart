/// Content Library-backed comic catalog, manifest and image session adapter.
///
/// Runtime supplies catalogs and regenerable manifests; Content Library owns
/// the catalog, URL-safe manifest, progress, bookmarks, and persistent images.
/// Stable manifest page IDs support resuming at a fraction within an image.
/// Session resource state and request single-flights stay in this file. Live
/// manifests use a three-entry LRU so visiting chapters cannot grow session
/// memory without bound. An injected fetcher remains caller-owned; otherwise
/// the extracted HTTP transport is disposed with this data source.
/// Durable or still-valid refreshable manifests open locally; session-only or
/// expired manifests refresh through Runtime before their resources are used.
/// A dead worker or expired resource permits one manifest refresh for regenerable pages.
/// State and transport remain re-exported for existing app composition callers.
library;

import 'package:mg_read/core/content_limits.dart';
import 'dart:typed_data';

import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/application/source_manga_projection.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/data/bounded_reader_session_cache.dart';
import 'package:mg_read/features/reader/data/comic_image_transport.dart';
import 'package:mg_read/features/reader/data/content_library_comic_image_cache.dart';

import 'content_library_comic_reader_state_store.dart';

export 'comic_image_transport.dart';
export 'content_library_comic_reader_state_store.dart';

/// Content Library adapter for a source-backed comic session.
final class ContentLibraryComicReaderDataSource
    implements
        ComicReaderDataSource,
        ComicReaderImageCacheStateDataSource,
        ComicReaderImageReloadDataSource,
        ComicReaderChapterReloadDataSource,
        ComicReaderPreciseProgressDataSource,
        DisposableReaderDataSource,
        ReaderCatalogRefreshDataSource {
  ContentLibraryComicReaderDataSource({
    required this.library,
    required this.gateway,
    required this.item,
    ComicImageFetcher? fetcher,
    ComicHttpClientFactory? httpClientFactory,
  }) : assert(fetcher == null || httpClientFactory == null),
       _externalFetcher = fetcher,
       _httpClientOwner = fetcher == null ? createComicImageHttpClientOwner(httpClientFactory) : null;

  static const _maximumImageBytes = ContentLimits.imageBytes;

  final ContentLibrary library;
  final SourceContentGateway gateway;
  LibraryItem item;
  late final _shelfImages = ContentLibraryComicImageCache(() async => library, item.id);
  late final _previewImages = ContentLibraryComicImageCache(
    () async => library,
    sourceMangaPreviewCacheId(pluginId: item.source.pluginId, remoteContentId: item.source.remoteContentId),
  );
  final ComicImageFetcher? _externalFetcher;
  final ComicImageHttpClientOwner? _httpClientOwner;
  _CatalogSnapshot? _catalog;
  Future<_CatalogSnapshot>? _catalogLoading;
  final BoundedReaderSessionCache<String, _ChapterManifest> _manifests = BoundedReaderSessionCache<String, _ChapterManifest>(maxEntries: 3);
  final Map<String, Future<_ChapterManifest>> _runtimeManifestLoads = <String, Future<_ChapterManifest>>{};
  final _imageLoads = ComicImageRequests();
  final Map<String, Uint8List> _preparedImages = <String, Uint8List>{};
  bool _usedNetwork = false;
  bool _disposed = false;

  /// Resolves the target manifest and reuses any cached opening image.
  /// Network image requests belong to the progressive reader after navigation.
  Future<({int estimatedBytes, ReaderLaunchPreparationKind kind, Duration networkElapsed})> prepareFirstContent() async {
    _ensureActive();
    await ContentLibraryComicReaderStateStore.progressQueueFor(library).waitFor(item.id.value);
    _ensureActive();
    _usedNetwork = false;
    final stopwatch = Stopwatch()..start();
    final session = (await _ensureCatalog()).session;
    var estimatedBytes = 0;
    if (session != null) {
      final chapterId = session.initialChapter.remoteIdentity;
      final manifest = await _persistedManifest(chapterId) ?? await _runtimeManifest(chapterId);
      estimatedBytes = await _warmOpeningImage(manifest, session.progress) ?? 0;
    }
    stopwatch.stop();
    return (
      estimatedBytes: estimatedBytes,
      kind: _usedNetwork ? ReaderLaunchPreparationKind.network : ReaderLaunchPreparationKind.persistent,
      networkElapsed: _usedNetwork ? stopwatch.elapsed : Duration.zero,
    );
  }

  /// Warms a locally cached manifest and the image shown on entry.
  Future<int?> warmLocalFirstContent() async {
    _ensureActive();
    await ContentLibraryComicReaderStateStore.progressQueueFor(library).waitFor(item.id.value);
    _ensureActive();
    final session = await library.openMangaReaderSession(item.id);
    if (session == null) return null;
    _catalog = _CatalogSnapshot(session, synchronized: false);
    final entry = session.initialChapter;
    final stored = await session.readContent(entry);
    if (stored is! MangaChapterContent || stored.pages.isEmpty) return null;
    final manifest = _ChapterManifest(
      chapterId: entry.remoteIdentity,
      title: entry.title,
      pages: stored.pages,
      sessionOnlyUrls: const <String, Uri>{},
    );
    _manifests[entry.remoteIdentity] = manifest;
    return _warmOpeningImage(manifest, session.progress);
  }

  Future<int?> _warmOpeningImage(_ChapterManifest manifest, LibraryMangaReadingProgress? progress) async {
    final page = _resumePage(manifest, progress);
    final bytes = await _readCachedImage(manifest.chapterId, page);
    if (bytes == null) return null;
    _preparedImages['${manifest.chapterId}\u0000${page.pageId}'] = bytes;
    return bytes.lengthInBytes;
  }

  MangaPage _resumePage(_ChapterManifest manifest, LibraryMangaReadingProgress? progress) {
    if (progress != null && progress.chapterId == manifest.chapterId && progress.imageFraction >= 0 && progress.imageFraction <= 1) {
      final page = manifest.page(progress.imageId);
      if (page != null) return page;
    }
    return manifest.pages.first;
  }

  @override
  Future<ComicBookInfo> loadBookInfo(String bookId) async {
    _checkBook(bookId);
    return ComicBookInfo(
      id: item.id.value,
      title: item.title,
      author: item.author,
      description: item.description,
      sourceName: item.sourceName,
      sourceUrl: item.sourceUrl,
      sourceKind: ReaderBookSourceKind.remote,
    );
  }

  @override
  Future<void> refreshCatalog(String bookId) async {
    _checkBook(bookId);
    final active = _catalogLoading;
    if (active != null) {
      try {
        await active;
      } on Object {
        // Reopen the durable catalog below even when the prior load failed.
      }
    }
    _catalog = null;
    _catalogLoading = null;
    item = await library.getLibraryItem(item.id) ?? item;
  }

  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 50}) async {
    _checkBook(bookId);
    final catalog = await _ensureCatalog();
    final session = catalog.session;
    if (session == null) {
      return ComicChapterCatalogPage(items: const <ComicChapterInfo>[], total: 0, hasMore: false);
    }
    final page = await session.page(after: cursor, limit: pageSize.clamp(1, 500));
    return ComicChapterCatalogPage(
      items: [for (final entry in page.items) _chapterInfo(entry)],
      total: session.catalogCount,
      hasMore: page.nextCursor != null,
      nextCursor: page.nextCursor,
    );
  }

  @override
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index) async {
    _checkBook(bookId);
    final session = (await _ensureCatalog()).session;
    if (session == null) throw RangeError.index(index, 0);
    final entry = await session.itemAtIndex(index);
    if (entry == null) throw RangeError.index(index, session.catalogCount);
    return _chapterInfo(entry);
  }

  @override
  Future<ComicChapterContent> loadChapterContent(String bookId, String chapterId) async {
    _checkBook(bookId);
    final persisted = await _persistedManifest(chapterId);
    if (persisted != null) return _readerContent(persisted);
    return _readerContent(await _runtimeManifest(chapterId));
  }

  @override
  Future<ComicChapterContent> reloadChapterContent(String bookId, String chapterId) {
    _checkBook(bookId);
    return _imageLoads.reloadChapter(chapterId, () async {
      _ensureActive();
      final previous = await _persistedManifest(chapterId);
      final refreshed = await _runtimeManifest(chapterId, forceRefresh: true);
      _ensureActive();
      final pages = {
        for (final page in [...?previous?.pages, ...refreshed.pages]) (pageId: page.pageId, contentVersion: page.contentVersion),
      };
      _preparedImages.removeWhere((key, _) => key.startsWith('$chapterId\u0000'));
      await _shelfImages.clearChapter(chapterId, pages);
      await _previewImages.clearChapter(chapterId, pages);
      return _readerContent(refreshed);
    });
  }

  @override
  Future<Uint8List> loadImageBytes(String bookId, String chapterId, String imageId) =>
      _requestImage(bookId, chapterId, imageId, reload: false);

  @override
  Future<Uint8List> reloadImageBytes(String bookId, String chapterId, String imageId) =>
      _requestImage(bookId, chapterId, imageId, reload: true);

  Future<Uint8List> _requestImage(String bookId, String chapterId, String imageId, {required bool reload}) {
    _checkBook(bookId);
    return _imageLoads.load(
      chapterId,
      imageId,
      reload: reload,
      fetch: (fresh) => _loadImageBytes(chapterId, imageId, reload: fresh),
    );
  }

  @override
  Future<bool> isImagePersistentlyCached(String bookId, String chapterId, String imageId) async {
    _checkBook(bookId);
    final manifest = _manifests[chapterId] ?? await _persistedManifest(chapterId);
    final page = manifest?.page(imageId);
    if (page == null) return false;
    return await _readCachedImage(chapterId, page) != null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _catalog = null;
    _catalogLoading = null;
    _manifests.clear();
    _runtimeManifestLoads.clear();
    _imageLoads.clear();
    _preparedImages.clear();
    await _httpClientOwner?.dispose();
  }

  Future<_CatalogSnapshot> _ensureCatalog({bool synchronize = false}) async {
    final current = _catalog;
    if (current != null && (!synchronize || current.synchronized)) return current;
    final active = _catalogLoading;
    if (active != null) {
      final loaded = await active;
      return synchronize && !loaded.synchronized ? _ensureCatalog(synchronize: true) : loaded;
    }
    final task = synchronize ? _syncCatalog() : _openOrSyncCatalog();
    _catalogLoading = task;
    try {
      return _catalog = await task;
    } finally {
      if (identical(_catalogLoading, task)) _catalogLoading = null;
    }
  }

  Future<_CatalogSnapshot> _openOrSyncCatalog() async {
    final session = await library.openMangaReaderSession(item.id);
    return session == null ? _syncCatalog() : _CatalogSnapshot(session, synchronized: false);
  }

  Future<_CatalogSnapshot> _syncCatalog() async {
    _usedNetwork = true;
    final source = _requireSource();
    final remote = await gateway.getChapters(pluginId: source.pluginId, id: source.remoteContentId);
    await library.syncMangaCatalog(
      itemId: item.id,
      chapters: [
        for (final chapter in remote.items)
          MangaChapterDescriptor(
            remoteIdentity: chapter.id,
            title: chapter.title,
            index: chapter.order,
            pages: const <MangaPageDescriptor>[],
          ),
      ],
    );
    if (remote.items.isEmpty) return const _CatalogSnapshot(null, synchronized: true);
    final session = await library.openMangaReaderSession(item.id);
    if (session == null) throw StateError('Content Library did not expose the synchronized manga catalog.');
    return _CatalogSnapshot(session, synchronized: true);
  }

  Future<_ChapterManifest> _runtimeManifest(String chapterId, {bool forceRefresh = false}) async {
    final cached = _manifests[chapterId];
    if (!forceRefresh && cached != null) return cached;
    final active = _runtimeManifestLoads[chapterId];
    if (active != null) return active;
    final task = _loadRuntimeManifest(chapterId);
    _runtimeManifestLoads[chapterId] = task;
    try {
      return await task;
    } finally {
      if (identical(_runtimeManifestLoads[chapterId], task)) _runtimeManifestLoads.remove(chapterId);
    }
  }

  Future<_ChapterManifest> _loadRuntimeManifest(String chapterId) async {
    final session = (await _ensureCatalog()).session;
    if (session == null) throw ArgumentError.value(chapterId, 'chapterId', 'Unknown chapter.');
    final entry = await session.itemByRemoteIdentity(chapterId);
    if (entry == null) throw ArgumentError.value(chapterId, 'chapterId', 'Unknown chapter.');
    final source = _requireSource();
    _usedNetwork = true;
    final remote = await gateway.getContent(pluginId: source.pluginId, id: source.remoteContentId, chapterId: chapterId);
    _ensureActive();
    final projection = projectSourceMangaChapter(remote, chapterId);
    var pages = _runtimePages(projection.descriptors);
    CatalogEntry? refreshedEntry;
    try {
      await library.cacheMangaChapter(entryId: entry.id, pages: projection.descriptors);
      refreshedEntry = await session.itemByRemoteIdentity(chapterId);
      final persisted = refreshedEntry == null ? null : await session.readContent(refreshedEntry);
      if (persisted is MangaChapterContent && persisted.pages.isNotEmpty) {
        pages = persisted.pages;
      }
    } on Object {
      // A persistence outage must not discard an already validated Runtime
      // manifest. The current session can still read it and retry caching later.
    }
    final manifest = _ChapterManifest(
      chapterId: chapterId,
      title: remote.title ?? refreshedEntry?.title ?? entry.title,
      pages: pages,
      sessionOnlyUrls: projection.sessionOnlyUrls,
    );
    _manifests[chapterId] = manifest;
    return manifest;
  }

  List<MangaPage> _runtimePages(Iterable<MangaPageDescriptor> descriptors) => [
    for (final descriptor in descriptors)
      MangaPage(
        pageId: descriptor.pageId,
        order: descriptor.order,
        resource: descriptor.resource,
        mimeType: descriptor.mimeType,
        width: descriptor.width,
        height: descriptor.height,
        byteLength: descriptor.byteLength,
        contentVersion: descriptor.contentVersion,
      ),
  ];

  Future<_ChapterManifest?> _persistedManifest(String chapterId) async {
    final existing = _manifests[chapterId];
    if (existing != null) return existing;
    final session = (await _ensureCatalog()).session;
    if (session == null) return null;
    final entry = await session.itemByRemoteIdentity(chapterId);
    if (entry == null) throw ArgumentError.value(chapterId, 'chapterId', 'Unknown chapter.');
    final content = await session.readContent(entry);
    if (content == null) return null;
    if (content is! MangaChapterContent || content.pages.isEmpty) {
      throw StateError('Content Library manga manifest is invalid.');
    }
    return _manifests[chapterId] = _ChapterManifest(
      chapterId: chapterId,
      title: entry.title,
      pages: content.pages,
      sessionOnlyUrls: const <String, Uri>{},
    );
  }

  Future<Uint8List> _loadImageBytes(String chapterId, String imageId, {required bool reload}) async {
    _ensureActive();
    var manifest = await _persistedManifest(chapterId);
    manifest ??= await _runtimeManifest(chapterId);
    var page = manifest.page(imageId);
    if (page == null) throw StateError('Comic image is not in the chapter manifest.');

    final key = '$chapterId\u0000$imageId';
    final prepared = _preparedImages.remove(key);
    if (!reload) {
      if (prepared != null) return prepared;
      final cached = await _readCachedImage(chapterId, page);
      if (cached != null) return cached;
    }
    _ensureActive();

    var uri = manifest.downloadUri(page);
    var refreshed = false;
    if (uri == null || manifest.needsRefresh(page)) {
      manifest = await _refreshRuntimeManifest(chapterId, manifest);
      refreshed = true;
      page = manifest.page(imageId);
      if (page == null) throw StateError('Comic image is not in the refreshed chapter manifest.');
      uri = manifest.downloadUri(page);
    }
    if (uri == null) throw StateError('Comic image URL is unavailable.');
    Uint8List bytes;
    try {
      _usedNetwork = true;
      bytes = await _fetchImage(uri);
    } on Object catch (error) {
      if (!refreshed &&
          shouldRefreshComicResourceAfterFailure(error, regenerable: page.resource.persistencePolicy != PersistencePolicy.durable)) {
        manifest = await _refreshRuntimeManifest(chapterId, manifest);
        page = manifest.page(imageId);
        if (page == null) throw StateError('Comic image is not in the refreshed chapter manifest.');
        uri = manifest.downloadUri(page);
        if (uri == null) throw StateError('Comic image URL is unavailable after refresh.');
        try {
          _usedNetwork = true;
          bytes = await _fetchImage(uri);
        } on Object catch (retryError) {
          throw _imageFailure(retryError);
        }
      } else {
        throw _imageFailure(error);
      }
    }
    if (bytes.isEmpty) throw StateError('Comic image is empty.');
    if (bytes.length > _maximumImageBytes) {
      throw StateError('Comic image is ${bytes.length} bytes; the limit is $_maximumImageBytes bytes.');
    }
    await _shelfImages.save(chapterId: chapterId, pageId: page.pageId, version: page.contentVersion, bytes: bytes, mimeType: page.mimeType);
    return bytes;
  }

  Future<Uint8List?> _readCachedImage(String chapterId, MangaPage page) async {
    final cached = await _shelfImages.read(chapterId: chapterId, pageId: page.pageId, version: page.contentVersion);
    if (cached != null) return cached;
    return _previewImages.read(chapterId: chapterId, pageId: page.pageId, version: page.contentVersion);
  }

  Future<_ChapterManifest> _refreshRuntimeManifest(String chapterId, _ChapterManifest stale) {
    final current = _manifests[chapterId];
    if (current != null && !identical(current, stale)) return Future<_ChapterManifest>.value(current);
    return _runtimeManifest(chapterId, forceRefresh: true);
  }

  Future<Uint8List> _fetchImage(Uri uri) async {
    final current = await resolveSourceResource(gateway, uri);
    return _externalFetcher?.call(current) ?? _httpClientOwner!.fetch(current);
  }

  ReaderFailure _imageFailure(Object error) => ReaderFailure(
    ReaderFailureKind.image,
    '漫画图片下载失败，请检查网络后重试。',
    code: 'library_comic_image_download_failed',
    location: '下载漫画图片',
    cause: error,
  );

  ComicChapterInfo _chapterInfo(CatalogEntry entry) => ComicChapterInfo(
    id: entry.remoteIdentity,
    title: entry.title,
    index: entry.index,
    availability: entry.contentStatus == 'ready' ? ReaderChapterAvailability.unknown : ReaderChapterAvailability.notDownloaded,
    manifestCached: entry.contentStatus == 'ready',
  );

  ComicChapterContent _readerContent(_ChapterManifest manifest) => ComicChapterContent(
    chapterId: manifest.chapterId,
    title: manifest.title,
    contentVersion: '${manifest.pages.first.contentVersion}',
    images: [
      for (final (index, page) in manifest.pages.indexed)
        ComicImageInfo(
          id: page.pageId,
          index: index,
          width: page.width,
          height: page.height,
          contentType: page.mimeType,
          byteLength: page.byteLength,
          contentVersion: '${page.contentVersion}',
        ),
    ],
  );

  LibraryItemSource _requireSource() => item.source;
  void _checkBook(String bookId) {
    _ensureActive();
    if (bookId != item.id.value) throw ArgumentError.value(bookId, 'bookId');
  }

  void _ensureActive() {
    if (_disposed) throw StateError('Comic reader data source is disposed.');
  }
}

final class _CatalogSnapshot {
  const _CatalogSnapshot(this.session, {required this.synchronized});
  final MangaReaderSession? session;
  final bool synchronized;
}

final class _ChapterManifest {
  const _ChapterManifest({required this.chapterId, required this.title, required this.pages, required this.sessionOnlyUrls});
  final String chapterId;
  final String title;
  final List<MangaPage> pages;
  final Map<String, Uri> sessionOnlyUrls;

  MangaPage? page(String pageId) {
    for (final page in pages) {
      if (page.pageId == pageId) return page;
    }
    return null;
  }

  Uri? downloadUri(MangaPage page) => switch (page.resource.persistencePolicy) {
    PersistencePolicy.sessionOnly => sessionOnlyUrls[page.pageId],
    PersistencePolicy.refreshable || PersistencePolicy.durable => page.resource.url,
  };

  bool needsRefresh(MangaPage page) =>
      page.resource.persistencePolicy == PersistencePolicy.refreshable && !page.resource.expiresAtUtc!.isAfter(DateTime.now().toUtc());
}
