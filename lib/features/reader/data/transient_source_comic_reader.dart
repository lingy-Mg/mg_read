/// Route-lifetime comic reader adapter for discovery/detail previews.
///
/// The catalog, live URLs and reading position belong to the route. Downloaded
/// images use the shared, bounded disk cache under the remote work's identity.
/// One lazy HttpClient belongs to this route unless a caller-owned fetcher is
/// injected, and route disposal closes only the client owned here.
library;

import 'dart:typed_data';

import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/content_limits.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/application/source_manga_projection.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/data/bounded_reader_session_cache.dart';
import 'package:mg_read/features/reader/data/comic_image_transport.dart';
import 'package:mg_read/features/reader/data/content_library_comic_image_cache.dart';

/// Serves one discovery/detail comic session without requiring a shelf item.
final class TransientSourceComicReaderDataSource
    implements
        ComicReaderDataSource,
        ComicReaderImageCacheStateDataSource,
        ComicReaderImageReloadDataSource,
        ComicReaderChapterReloadDataSource,
        DisposableReaderDataSource {
  TransientSourceComicReaderDataSource({
    required this.detail,
    required this.catalog,
    required this.gateway,
    Future<ContentLibrary> Function()? loadLibrary,
    ComicImageFetcher? fetcher,
    ComicHttpClientFactory? httpClientFactory,
  }) : assert(fetcher == null || httpClientFactory == null),
       _externalFetcher = fetcher,
       _httpClientOwner = fetcher == null ? createComicImageHttpClientOwner(httpClientFactory) : null,
       _imageCache = loadLibrary == null
           ? null
           : ContentLibraryComicImageCache(
               loadLibrary,
               sourceMangaPreviewCacheId(pluginId: detail.pluginId, remoteContentId: detail.summary.id),
             ) {
    _chapters = List<PluginChapterSummary>.unmodifiable(catalog.items);
  }

  final PluginContentDetail detail;
  final PluginChaptersResult catalog;
  final SourceContentGateway gateway;
  final ComicImageFetcher? _externalFetcher;
  final ComicImageHttpClientOwner? _httpClientOwner;
  final ContentLibraryComicImageCache? _imageCache;
  late final List<PluginChapterSummary> _chapters;
  final BoundedReaderSessionCache<String, _TransientChapterManifest> _manifests =
      BoundedReaderSessionCache<String, _TransientChapterManifest>(maxEntries: 3);
  final Map<String, Future<_TransientChapterManifest>> _manifestLoads = <String, Future<_TransientChapterManifest>>{};
  final _imageLoads = ComicImageRequests();
  bool _disposed = false;

  @override
  Future<ComicBookInfo> loadBookInfo(String bookId) async {
    _checkBook(bookId);
    final summary = detail.summary;
    return ComicBookInfo(
      id: summary.id,
      title: summary.title,
      author: summary.author,
      description: summary.description,
      sourceName: detail.sourceName,
      sourceUrl: detail.catalogUrl ?? summary.url,
      sourceKind: ReaderBookSourceKind.remote,
    );
  }

  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 50}) async {
    _checkBook(bookId);
    final start = _cursorOffset(cursor);
    final end = (start + pageSize.clamp(1, 500)).clamp(0, _chapters.length);
    final items = <ComicChapterInfo>[for (var index = start; index < end; index += 1) _chapterInfo(index)];
    return ComicChapterCatalogPage(
      items: items,
      total: _chapters.length,
      hasMore: end < _chapters.length,
      nextCursor: end < _chapters.length ? 'transient:$end' : null,
    );
  }

  @override
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index) async {
    _checkBook(bookId);
    if (index < 0 || index >= _chapters.length) {
      throw RangeError.index(index, _chapters);
    }
    return _chapterInfo(index);
  }

  @override
  Future<ComicChapterContent> loadChapterContent(String bookId, String chapterId) async {
    _checkBook(bookId);
    return (await _manifest(chapterId)).content;
  }

  @override
  Future<ComicChapterContent> reloadChapterContent(String bookId, String chapterId) {
    _checkBook(bookId);
    return _imageLoads.reloadChapter(chapterId, () async {
      _ensureActive();
      final previous = _manifests[chapterId];
      final refreshed = await _manifest(chapterId, forceRefresh: true);
      final pages = {
        if (previous != null)
          for (final image in previous.content.images) (pageId: image.id, contentVersion: previous.version),
        for (final image in refreshed.content.images) (pageId: image.id, contentVersion: refreshed.version),
      };
      _ensureActive();
      await _imageCache?.clearChapter(chapterId, pages);
      return refreshed.content;
    });
  }

  Future<_TransientChapterManifest> _manifest(String chapterId, {bool forceRefresh = false}) async {
    final cached = _manifests[chapterId];
    if (!forceRefresh && cached != null) return cached;
    final active = _manifestLoads[chapterId];
    if (active != null) return active;
    final task = _loadManifest(chapterId);
    _manifestLoads[chapterId] = task;
    try {
      return await task;
    } finally {
      if (identical(_manifestLoads[chapterId], task)) _manifestLoads.remove(chapterId);
    }
  }

  Future<_TransientChapterManifest> _loadManifest(String chapterId) async {
    final PluginChapterContent remote;
    try {
      remote = await gateway.getContent(pluginId: detail.pluginId, id: detail.summary.id, chapterId: chapterId);
    } on ReaderFailure {
      rethrow;
    } on Object catch (error) {
      throw ReaderFailure(
        ReaderFailureKind.data,
        '漫画章节暂时无法加载，请检查数据源或网络后重试。',
        code: 'source_comic_chapter_load_failed',
        location: '请求漫画章节内容',
        cause: error,
      );
    }
    _ensureActive();
    if (remote.contentKind != PluginContentKind.manga || remote.chapterId != chapterId || remote.pages.isEmpty) {
      throw const ReaderFailure(ReaderFailureKind.data, '数据源没有返回有效的漫画图片清单。', code: 'source_comic_manifest_invalid', location: '解析漫画章节图片清单');
    }
    final projection = projectSourceMangaChapter(remote, chapterId);
    final version = projection.descriptors.first.contentVersion;
    final manifest = _TransientChapterManifest(
      version: version,
      pages: {for (final page in remote.pages) page.id: page},
      content: ComicChapterContent(
        chapterId: chapterId,
        title: remote.title ?? _chapterById(chapterId).title,
        contentVersion: '$version',
        images: [
          for (final (index, page) in projection.descriptors.indexed)
            ComicImageInfo(
              id: page.pageId,
              index: index,
              width: page.width,
              height: page.height,
              contentType: page.mimeType,
              contentVersion: '$version',
            ),
        ],
      ),
    );
    _manifests[chapterId] = manifest;
    return manifest;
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

  Future<Uint8List> _loadImageBytes(String chapterId, String imageId, {required bool reload}) async {
    _ensureActive();
    var manifest = await _manifest(chapterId);
    var page = manifest.page(imageId);
    if (page == null) throw StateError('Source comic image is not in the chapter.');
    final cached = reload ? null : await _imageCache?.read(chapterId: chapterId, pageId: imageId, version: manifest.version);
    _ensureActive();
    if (cached != null) return cached;
    var refreshed = false;
    if (manifest.needsRefresh(page)) {
      manifest = await _refreshManifest(chapterId, manifest);
      refreshed = true;
      page = manifest.page(imageId);
      if (page == null) throw StateError('Source comic image is not in the refreshed chapter.');
    }
    Uint8List bytes;
    try {
      bytes = await _fetchImage(page.url);
    } on Object catch (error) {
      if (refreshed ||
          !shouldRefreshComicResourceAfterFailure(error, regenerable: page.resourcePolicy != PluginMangaPageResourcePolicy.durable)) {
        throw _imageFailure(error);
      }
      manifest = await _refreshManifest(chapterId, manifest);
      page = manifest.page(imageId);
      if (page == null) throw StateError('Source comic image is not in the refreshed chapter.');
      try {
        bytes = await _fetchImage(page.url);
      } on Object catch (retryError) {
        throw _imageFailure(retryError);
      }
    }
    _ensureActive();
    if (bytes.isEmpty || bytes.lengthInBytes > ContentLimits.imageBytes) {
      throw _imageFailure(StateError('Source comic image has an invalid byte length.'));
    }
    await _imageCache?.save(chapterId: chapterId, pageId: imageId, version: manifest.version, bytes: bytes, mimeType: page.mimeType);
    return bytes;
  }

  @override
  Future<bool> isImagePersistentlyCached(String bookId, String chapterId, String imageId) async {
    _checkBook(bookId);
    final cache = _imageCache;
    if (cache == null) return false;
    final manifest = await _manifest(chapterId);
    if (manifest.page(imageId) == null) return false;
    return await cache.read(chapterId: chapterId, pageId: imageId, version: manifest.version) != null;
  }

  Future<_TransientChapterManifest> _refreshManifest(String chapterId, _TransientChapterManifest stale) async {
    final current = _manifests[chapterId];
    if (current != null && !identical(current, stale)) return current;
    try {
      return await _manifest(chapterId, forceRefresh: true);
    } on ReaderFailure catch (error) {
      throw ReaderFailure(
        ReaderFailureKind.image,
        '漫画图片清单暂时无法刷新，请稍后重试。',
        code: 'source_comic_image_manifest_refresh_failed',
        location: '刷新漫画图片清单',
        cause: error,
      );
    }
  }

  Future<Uint8List> _fetchImage(Uri uri) async {
    final current = await resolveSourceResource(gateway, uri);
    return _externalFetcher?.call(current) ?? _httpClientOwner!.fetch(current);
  }

  ReaderFailure _imageFailure(Object error) => ReaderFailure(
    ReaderFailureKind.image,
    '漫画图片暂时无法加载，请检查网络后重试。',
    code: 'source_comic_image_load_failed',
    location: '下载漫画图片',
    cause: error,
  );

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _manifests.clear();
    _manifestLoads.clear();
    _imageLoads.clear();
    await _httpClientOwner?.dispose();
  }

  ComicChapterInfo _chapterInfo(int index) {
    final chapter = _chapters[index];
    return ComicChapterInfo(id: chapter.id, title: chapter.title, index: index, availability: ReaderChapterAvailability.notDownloaded);
  }

  PluginChapterSummary _chapterById(String chapterId) =>
      _chapters.firstWhere((chapter) => chapter.id == chapterId, orElse: () => throw ArgumentError.value(chapterId, 'chapterId'));

  int _cursorOffset(String? cursor) {
    if (cursor == null) return 0;
    final match = RegExp(r'^transient:(\d+)$').firstMatch(cursor);
    final offset = int.tryParse(match?.group(1) ?? '');
    if (offset == null || offset < 0 || offset > _chapters.length) {
      throw StateError('Transient comic catalog cursor is invalid.');
    }
    return offset;
  }

  void _checkBook(String bookId) {
    _ensureActive();
    if (bookId != detail.summary.id) throw ArgumentError.value(bookId, 'bookId');
  }

  void _ensureActive() {
    if (_disposed) throw StateError('Comic reader data source is disposed.');
  }
}

final class _TransientChapterManifest {
  const _TransientChapterManifest({required this.content, required this.pages, required this.version});

  final ComicChapterContent content;
  final Map<String, PluginMangaPage> pages;
  final int version;

  PluginMangaPage? page(String imageId) => pages[imageId];

  bool needsRefresh(PluginMangaPage page) =>
      page.resourcePolicy == PluginMangaPageResourcePolicy.refreshable && !page.expiresAt!.isAfter(DateTime.now().toUtc());
}

/// Route-lifetime state for an unsaved discovery comic session.
final class TransientComicReaderStateStore implements ComicReaderStateStore {
  ComicReaderProgress? _progress;
  ComicReaderPreferences? _preferences;

  @override
  Future<ComicReaderProgress?> loadProgress(String bookId) async => _progress;

  @override
  Future<void> saveProgress(String bookId, ComicReaderProgress progress) async => _progress = progress;

  @override
  Future<ComicReaderPreferences?> loadPreferences() async => _preferences;

  @override
  Future<void> savePreferences(ComicReaderPreferences preferences) async => _preferences = preferences;

  @override
  Future<List<ComicReaderBookmark>> loadBookmarks(String bookId) async => const <ComicReaderBookmark>[];

  @override
  Future<void> addBookmark(ComicReaderBookmark bookmark) async {}

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}
}
