import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/data/content_library_source_manga_prewarmer.dart';

import '../../../core/diagnostics/diagnostics_testkit.dart';
import '../../../core/settings/settings_testkit.dart';

void main() {
  test('adding a discovery book preserves the reading position without fetching chapter one', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-discovery-promote-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final gateway = _PrefetchGateway();
    final source = PluginSourceDescriptor(
      id: 'org.example.source',
      displayName: '预取数据源',
      pluginVersion: '1.0.0',
      contentKinds: [PluginContentKind.novel],
    );
    final detail = await gateway.getDetail(pluginId: source.id, id: 'book-discovery');
    final catalog = await gateway.getChapters(pluginId: source.id, id: detail.summary.id);
    final reading = await library.ensureReadingItem(sourceBookRequest(source, detail));
    await library.syncNovelCatalog(itemId: reading.id, chapters: sourceNovelCatalog(catalog.items));
    await library.cacheNovelChapter(itemId: reading.id, remoteChapterId: 'chapter:2', text: '已看过的正文。');
    await library.saveProgress(
      LibraryReadingProgress(
        itemId: reading.id,
        chapterId: 'chapter:2',
        paragraphId: 'p1',
        characterOffset: 3,
        chapterIndex: 1,
        chapterFraction: .25,
        bookFraction: .625,
        updatedAtUtc: DateTime.utc(2026),
      ),
    );
    expect((await library.listLibrary(const LibraryQuery())).items, isEmpty);

    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);
    await ContentLibraryDiscoveryBookshelfSaver(library, prefetcher: prefetcher).save(source: source, detail: detail, catalog: catalog);
    await prefetcher.waitFor(reading.id.value);

    final saved = (await library.listLibrary(const LibraryQuery())).items.single;
    expect(saved.id.value, reading.id.value);
    final session = (await library.openNovelReaderSession(saved.id))!;
    expect(session.catalogCount, 2);
    expect(session.initialChapter.remoteIdentity, 'chapter:2');
    expect(session.progress?.characterOffset, 3);
    expect((await session.readContent(session.initialChapter) as NovelChapterContent).text, '已看过的正文。');
    expect(gateway.detailCalls, 1);
    expect(gateway.catalogCalls, 1);
    expect(gateway.contentChapterIds, isEmpty);
  });

  test('prefetches detail, the complete catalog, and the first chapter', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-prefetch-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '预取测试书',
        author: '作者',
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-prefetch',
      ),
    );
    final gateway = _PrefetchGateway();
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    await settings.set(AppSettingKeys.novelPreloadChapterCount, 1);
    addTearDown(settings.close);
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway, settings: settings);

    prefetcher.start(item);
    await prefetcher.waitFor(item.id.value);

    final catalog = await library.listAllCatalog(item.id);
    expect(catalog.map((entry) => entry.remoteIdentity), <String>['chapter:1', 'chapter:2']);
    expect(catalog.map((entry) => entry.contentStatus), everyElement('ready'));
    final hydrated = await library.getLibraryItem(item.id);
    expect(hydrated?.title, '远程详情书名');
    expect(hydrated?.description, '简介');
    expect(hydrated?.sourceUrl, Uri.parse('https://source.example/book-prefetch'));
    expect(hydrated?.wordCount, 123456);
    expect(hydrated?.statusLabel, '连载');
    expect(hydrated?.latestChapterTitle, '第二章');
    expect(hydrated?.latestChapterUrl, Uri.parse('https://source.example/book-prefetch/chapter-2'));
    expect(hydrated?.attributes.single.key, 'heat');
    expect(hydrated?.attributes.single.value, '12.3万');
    expect(catalog.first.chapterUrl, Uri.parse('https://source.example/book-prefetch/chapter:1'));
    expect(await library.openContent(catalog.first.id), isA<NovelChapterContent>());
    expect(gateway.detailCalls, 1);
    expect(gateway.catalogCalls, 1);
    expect(gateway.contentChapterIds, <String>['chapter:1', 'chapter:2']);
  });

  test('manga shares the detail, complete catalog, and first chapter prefetch pipeline', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-manga-prefetch-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '漫画预取',
        author: null,
        kind: ContentKind.manga,
        pluginId: 'org.example.manga',
        pluginVersion: '1.0.0',
        remoteContentId: 'manga-prefetch',
      ),
    );
    final gateway = _MangaPrefetchGateway();
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    await settings.set(AppSettingKeys.novelPreloadChapterCount, 1);
    addTearDown(settings.close);
    final fetchedImages = <Uri>[];
    final firstImageRequested = Completer<void>();
    final releaseFirstImage = Completer<void>();
    final mangaPrewarmer = ContentLibrarySourceMangaPrewarmer(
      library: library,
      gateway: gateway,
      imageFetcher: (uri) async {
        fetchedImages.add(uri);
        if (fetchedImages.length == 1) {
          firstImageRequested.complete();
          await releaseFirstImage.future;
        }
        return Uint8List.fromList(<int>[0xff, 0xd8, 0xff, 0xd9]);
      },
    );
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway, settings: settings, mangaWarm: mangaPrewarmer.warm);

    prefetcher.start(item);
    try {
      await firstImageRequested.future.timeout(const Duration(seconds: 2));
      await prefetcher.prepareForReading(item).timeout(const Duration(seconds: 2));
      final catalog = await library.listAllCatalog(item.id);
      expect(catalog.first.contentStatus, 'ready');
      expect(fetchedImages, hasLength(1));
    } finally {
      releaseFirstImage.complete();
      await prefetcher.waitFor(item.id.value);
    }

    final catalog = await library.listAllCatalog(item.id);
    expect(catalog.map((entry) => entry.remoteIdentity), <String>['manga:1', 'manga:2']);
    expect(catalog.map((entry) => entry.contentStatus), everyElement('ready'));
    for (final entry in catalog) {
      final manifest = await library.openContent(entry.id) as MangaChapterContent;
      final page = manifest.pages.single;
      expect(
        await library.readMangaImage(
          itemId: item.id,
          chapterId: entry.remoteIdentity,
          pageId: page.pageId,
          contentVersion: page.contentVersion,
        ),
        isNotEmpty,
      );
    }
    expect((await library.getLibraryItem(item.id))?.description, '漫画简介');
    expect(gateway.detailCalls, 1);
    expect(gateway.catalogCalls, 1);
    expect(gateway.contentChapterIds, <String>['manga:1', 'manga:2']);
    expect(fetchedImages, hasLength(2));
  });

  test('audio and video stay outside the reader prefetch pipeline', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-media-no-prefetch-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final gateway = _PrefetchGateway();
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);
    for (final kind in <ContentKind>[ContentKind.audio, ContentKind.video]) {
      final item = await library.addLibraryItem(
        BookshelfAddRequest(
          title: kind.code,
          author: null,
          kind: kind,
          pluginId: 'org.example.${kind.code}',
          pluginVersion: '1.0.0',
          remoteContentId: kind.code,
        ),
      );
      prefetcher.start(item);
      await prefetcher.waitFor(item.id.value);
      expect(await library.listAllCatalog(item.id), isEmpty);
    }
    expect(gateway.detailCalls, 0);
    expect(gateway.catalogCalls, 0);
    expect(gateway.contentChapterIds, isEmpty);
  });

  test('deduplicates concurrent prefetch and never exposes a half catalog', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-prefetch-dedupe-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '并发预取测试书',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-deduplicated',
      ),
    );
    final gateway = _GatedPrefetchGateway();
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway, diagnostics: diagnostics.manager);

    prefetcher.start(item);
    prefetcher.start(item);
    await gateway.catalogRequested.future;

    expect(gateway.catalogCalls, 1);
    expect(await library.listAllCatalog(item.id), isEmpty);

    gateway.releaseCatalog();
    await prefetcher.waitFor(item.id.value);

    expect(await library.listAllCatalog(item.id), hasLength(2));
    expect(gateway.catalogCalls, 1);
    final events = diagnostics.sink.events.where((event) => event.eventName.startsWith('reader.prefetch.')).toList(growable: false);
    expect(events.where((event) => event.phase == DiagnosticPhase.start), hasLength(1));
    expect(events.where((event) => event.phase == DiagnosticPhase.terminal), hasLength(1));
    expect(jsonEncode(events.map(const DiagnosticEventCodec().encode).toList()), isNot(contains('并发预取测试书')));
  });

  test('removes a failed task so a later start can retry the same book', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-prefetch-retry-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '失败重试测试书',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-retry',
      ),
    );
    final gateway = _FailOncePrefetchGateway();
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);

    prefetcher.start(item);
    await prefetcher.waitFor(item.id.value);
    await Future<void>.delayed(Duration.zero);

    expect(prefetcher.hasInFlight(item.id.value), isFalse);
    expect(gateway.catalogCalls, 1);

    prefetcher.start(item);
    await prefetcher.waitFor(item.id.value);

    expect(gateway.catalogCalls, 2);
    expect(gateway.contentChapterIds, <String>['chapter:1']);
    expect((await library.listAllCatalog(item.id)).first.contentStatus, 'ready');
  });

  test('prefetches different books concurrently without a global lock', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-prefetch-independent-books-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final first = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '并行测试书一',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-parallel-1',
      ),
    );
    final second = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '并行测试书二',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-parallel-2',
      ),
    );
    final gateway = _PerBookGatedPrefetchGateway();
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);

    prefetcher.start(first);
    prefetcher.start(second);
    await Future.wait<void>(<Future<void>>[
      gateway.waitUntilRequested('book-parallel-1'),
      gateway.waitUntilRequested('book-parallel-2'),
    ]).timeout(const Duration(seconds: 2));

    expect(gateway.catalogIds, <String>['book-parallel-1', 'book-parallel-2']);
    final firstDone = prefetcher.waitFor(first.id.value);
    final secondDone = prefetcher.waitFor(second.id.value);
    gateway.release('book-parallel-1');
    gateway.release('book-parallel-2');
    await Future.wait<void>(<Future<void>>[firstDone, secondDone]);

    expect(await library.listAllCatalog(first.id), hasLength(2));
    expect(await library.listAllCatalog(second.id), hasLength(2));
  });

  test('appends a catalog larger than one metadata write batch', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-prefetch-large-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '大目录测试书',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-large-catalog',
      ),
    );
    final chapters = List<SourceNovelCatalogChapter>.generate(
      166,
      (index) => SourceNovelCatalogChapter(remoteIdentity: 'chapter:$index', title: '第${index + 1}章', index: index),
    );

    final catalogCount = await library.syncNovelCatalog(itemId: item.id, chapters: chapters);

    expect(catalogCount, 166);
    final firstPage = await library.listCatalog(item.id, const CatalogQuery(limit: 200));
    expect(firstPage.items.first.remoteIdentity, 'chapter:0');
    expect(firstPage.items.last.remoteIdentity, 'chapter:165');
  });
}

final class _PrefetchGateway implements SourceContentGateway {
  var detailCalls = 0;
  var catalogCalls = 0;
  final contentChapterIds = <String>[];

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async {
    detailCalls += 1;
    return PluginContentDetail(
      pluginId: pluginId,
      sourceName: '预取数据源',
      summary: PluginContentSummary(
        id: id,
        title: '远程详情书名',
        contentKind: PluginContentKind.novel,
        author: '远程作者',
        url: Uri.parse('https://source.example/book-prefetch'),
        coverUrl: null,
        description: '简介',
        language: 'zh-CN',
        status: PluginContentStatus.ongoing,
        access: PluginAccessKind.free,
        wordCount: 123456,
        chapterCount: 2,
        publishedAt: null,
        updatedAt: null,
        latestChapter: PluginLatestChapter(
          id: 'chapter:2',
          title: '第二章',
          url: Uri.parse('https://source.example/book-prefetch/chapter-2'),
          updatedAt: null,
        ),
        categories: const <String>['玄幻'],
        tags: const <String>[],
        attributes: const <PluginContentAttribute>[PluginContentAttribute(key: 'heat', label: '热度', value: '12.3万')],
      ),
      aliases: const <String>[],
      catalogUrl: Uri.parse('https://source.example/book-prefetch'),
    );
  }

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '预取数据源',
      items: <PluginChapterSummary>[_chapter('chapter:1', '第一章', 0), _chapter('chapter:2', '第二章', 1)],
    );
  }

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    contentChapterIds.add(chapterId);
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '预取数据源',
      contentKind: PluginContentKind.novel,
      chapterId: chapterId,
      title: '第一章',
      updatedAt: null,
      text: '预取正文。',
      pages: const <PluginMangaPage>[],
    );
  }

  @override
  Future<List<PluginSourceDescriptor>> listSources() => throw UnsupportedError('Not used.');

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnsupportedError('Not used.');

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      throw UnsupportedError('Not used.');

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) => throw UnsupportedError('Not used.');
}

final class _MangaPrefetchGateway extends _PrefetchGateway {
  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async {
    detailCalls += 1;
    return PluginContentDetail(
      pluginId: pluginId,
      sourceName: '漫画源',
      aliases: const <String>[],
      catalogUrl: null,
      summary: PluginContentSummary(
        id: id,
        title: '远程漫画',
        contentKind: PluginContentKind.manga,
        author: null,
        url: null,
        coverUrl: null,
        description: '漫画简介',
        language: 'zh-CN',
        status: PluginContentStatus.ongoing,
        access: PluginAccessKind.free,
        wordCount: null,
        chapterCount: 2,
        publishedAt: null,
        updatedAt: null,
        latestChapter: null,
        categories: const <String>[],
        tags: const <String>[],
        attributes: const <PluginContentAttribute>[],
      ),
    );
  }

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '漫画源',
      items: <PluginChapterSummary>[_chapter('manga:1', '第一话', 0), _chapter('manga:2', '第二话', 1)],
    );
  }

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    contentChapterIds.add(chapterId);
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '漫画源',
      contentKind: PluginContentKind.manga,
      chapterId: chapterId,
      title: '第一话',
      updatedAt: DateTime.utc(2026),
      text: null,
      pages: <PluginMangaPage>[
        PluginMangaPage(
          id: 'image-1',
          index: 0,
          url: Uri.parse('https://source.example/manga-1.png'),
          mimeType: 'image/png',
          width: 100,
          height: 200,
          resourcePolicy: PluginMangaPageResourcePolicy.durable,
          expiresAt: null,
        ),
      ],
    );
  }
}

final class _GatedPrefetchGateway extends _PrefetchGateway {
  final catalogRequested = Completer<void>();
  final _catalogRelease = Completer<void>();

  void releaseCatalog() => _catalogRelease.complete();

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    if (!catalogRequested.isCompleted) catalogRequested.complete();
    await _catalogRelease.future;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '预取数据源',
      items: <PluginChapterSummary>[_chapter('chapter:1', '第一章', 0), _chapter('chapter:2', '第二章', 1)],
    );
  }
}

final class _FailOncePrefetchGateway extends _PrefetchGateway {
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    if (catalogCalls == 1) throw StateError('Injected catalog failure.');
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '预取数据源',
      items: <PluginChapterSummary>[_chapter('chapter:1', '第一章', 0), _chapter('chapter:2', '第二章', 1)],
    );
  }
}

final class _PerBookGatedPrefetchGateway extends _PrefetchGateway {
  final Map<String, Completer<void>> _requested = <String, Completer<void>>{};
  final Map<String, Completer<void>> _releases = <String, Completer<void>>{};
  final List<String> catalogIds = <String>[];

  Future<void> waitUntilRequested(String id) => _requested.putIfAbsent(id, Completer<void>.new).future;

  void release(String id) {
    final completer = _releases.putIfAbsent(id, Completer<void>.new);
    if (!completer.isCompleted) completer.complete();
  }

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    catalogIds.add(id);
    final requested = _requested.putIfAbsent(id, Completer<void>.new);
    if (!requested.isCompleted) requested.complete();
    await _releases.putIfAbsent(id, Completer<void>.new).future;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '预取数据源',
      items: <PluginChapterSummary>[_chapter('chapter:1', '第一章', 0), _chapter('chapter:2', '第二章', 1)],
    );
  }
}

PluginChapterSummary _chapter(String id, String title, int order) => PluginChapterSummary(
  id: id,
  title: title,
  order: order,
  url: Uri.parse('https://source.example/book-prefetch/$id'),
  volumeTitle: null,
  wordCount: null,
  updatedAt: null,
  isLocked: false,
  attributes: const <PluginContentAttribute>[],
);
