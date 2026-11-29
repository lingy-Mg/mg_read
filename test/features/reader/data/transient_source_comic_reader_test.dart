import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/cache/data/content_library_manga_image_cache_gateway.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/data/content_library_source_comic_reader.dart';
import 'package:mg_read/features/reader/data/transient_source_comic_reader.dart';
import 'package:mg_read/features/reader/presentation/reader_entry_transition.dart';

void main() {
  test('loads one manifest for every image in a discovery manga chapter', () async {
    final gateway = _Gateway(pageCount: 3);
    final fetched = <Uri>[];
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: gateway,
      fetcher: (Uri uri) async {
        fetched.add(uri);
        return Uint8List.fromList(<int>[1, 2, 3]);
      },
    );

    final book = await reader.loadBookInfo('manga-1');
    expect(book.title, '示例漫画');
    expect(book.sourceName, '示例漫画源');
    expect(book.sourceUrl, Uri.parse('https://example.com/manga-1'));
    final first = await reader.loadChapterCatalog('manga-1', pageSize: 1);
    expect(first.items.single.id, 'chapter-1');
    expect(first.items.single.title, '第一章');
    expect(first.items.single.index, 0);
    expect(first.nextCursor, 'transient:1');
    expect((await reader.loadChapterCatalog('manga-1', cursor: first.nextCursor)).items.single.id, 'chapter-2');

    final content = await reader.loadChapterContent('manga-1', 'chapter-1');
    expect(
      content.images.first,
      const ComicImageInfo(id: 'image-1', index: 0, width: 100, height: 200, contentType: 'image/png', contentVersion: '1'),
    );
    expect(content.images, hasLength(3));
    expect(
      await Future.wait<Uint8List>([for (final image in content.images) reader.loadImageBytes('manga-1', 'chapter-1', image.id)]),
      everyElement(<int>[1, 2, 3]),
    );
    expect(gateway.contentCalls, 1);
    expect(fetched, <Uri>[
      Uri.parse('https://example.com/chapter-1/image-1.png?generation=1'),
      Uri.parse('https://example.com/chapter-1/image-2.png?generation=1'),
      Uri.parse('https://example.com/chapter-1/image-3.png?generation=1'),
    ]);
  });

  test('single-flights concurrent loads of the same chapter manifest', () async {
    final release = Completer<void>();
    final gateway = _Gateway(contentRelease: release);
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: gateway,
      fetcher: (_) async => Uint8List(1),
    );

    final first = reader.loadChapterContent('manga-1', 'chapter-1');
    final second = reader.loadChapterContent('manga-1', 'chapter-1');
    await gateway.contentStarted.future.timeout(const Duration(seconds: 5));
    expect(gateway.contentCalls, 1);
    release.complete();

    final contents = await Future.wait<ComicChapterContent>(<Future<ComicChapterContent>>[first, second]);
    expect(identical(contents.first, contents.last), isTrue);
    expect(gateway.contentCalls, 1);
  });

  testWidgets('preview keeps preloading after spaced page turns start loading the next chapter', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 450)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    final currentLastPage = Completer<void>();
    final nextChapterStarted = Completer<void>();
    final nextChapterManifest = Completer<void>();
    final fetchedNextPages = <String>{};
    final pixels = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');
    final gateway = _Gateway(
      pageCount: 8,
      imageHeight: 100,
      beforeContent: (chapterId) async {
        if (chapterId != 'chapter-2') return;
        nextChapterStarted.complete();
        await nextChapterManifest.future;
      },
    );
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: gateway,
      fetcher: (uri) async {
        if (uri.path == '/chapter-1/image-8.png') await currentLastPage.future;
        if (uri.pathSegments.first == 'chapter-2') fetchedNextPages.add(uri.pathSegments.last);
        return pixels;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderEntryTransition(
          request: ComicReaderLaunchRequest(
            bookId: _summary.id,
            dataSource: reader,
            stateStore: TransientComicReaderStateStore(),
            controller: controller,
            chapterPreloadCount: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final firstPage = find.byKey(const ValueKey('comic-reader-image-chapter-1-image-1'));
    final firstImage = tester.widget<Image>(firstPage);
    final firstContext = tester.element(firstPage);
    await tester.runAsync(() => precacheImage(firstImage.image, firstContext).timeout(const Duration(seconds: 4)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reader-entry-back')), findsNothing);

    final surface = tester.getRect(find.byKey(const Key('comic-reader-content-surface')));
    final turn = Offset(surface.center.dx, surface.bottom - 24);
    Future<void> turnPage() async {
      await tester.tapAt(turn);
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (var page = 2; page <= 8; page++) {
      await turnPage();
      expect(controller.snapshot.progress?.imageId, 'image-$page');
    }
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    expect(nextChapterStarted.isCompleted, isTrue, reason: 'distance left ${position.extentAfter} of ${position.viewportDimension}');
    expect(controller.snapshot.chapter?.id, 'chapter-1');
    currentLastPage.complete();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('comic-reader-image-chapter-1-image-8')), findsOneWidget);
    expect(fetchedNextPages, isEmpty);

    nextChapterManifest.complete();
    await tester.pumpAndSettle();
    expect(fetchedNextPages, hasLength(8), reason: 'the next chapter is preloaded while the reader still shows the current chapter');

    await turnPage();
    expect(controller.snapshot.chapter?.id, 'chapter-2');
    expect(controller.snapshot.progress?.imageId, 'image-1');
  });

  test('preview images survive reopening, are reported in cache management, and can be reused from the shelf', () async {
    final root = await Directory.systemTemp.createTemp('preview-comic-cache-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final gateway = _Gateway();
    var downloads = 0;
    TransientSourceComicReaderDataSource openPreview() => TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: gateway,
      loadLibrary: () async => library,
      fetcher: (_) async {
        downloads++;
        return Uint8List.fromList(downloads == 1 ? [1, 2, 3] : [4, 5, 6]);
      },
    );

    final first = openPreview();
    expect(await first.loadImageBytes('manga-1', 'chapter-1', 'image-1'), [1, 2, 3]);
    expect(await first.isImagePersistentlyCached('manga-1', 'chapter-1', 'image-1'), isTrue);
    await first.dispose();
    expect((await library.listLibrary(LibraryQuery())).items, isEmpty);

    final management = ContentLibraryMangaImageCacheGateway(() async => library);
    expect((await management.loadUsage()).entries.single.title, '未入架的漫画');
    final reopened = openPreview();
    addTearDown(reopened.dispose);
    expect(await reopened.loadImageBytes('manga-1', 'chapter-1', 'image-1'), [1, 2, 3]);
    expect(downloads, 1);
    expect(await reopened.reloadImageBytes('manga-1', 'chapter-1', 'image-1'), [4, 5, 6]);
    expect(downloads, 2);

    final item = await library.addLibraryItem(
      BookshelfAddRequest(
        kind: ContentKind.manga,
        title: _summary.title,
        author: _summary.author,
        pluginId: _detail.pluginId,
        pluginVersion: '1.0.0',
        remoteContentId: _summary.id,
      ),
    );
    await library.syncMangaCatalog(
      itemId: item.id,
      chapters: [const MangaChapterDescriptor(remoteIdentity: 'chapter-1', title: '第一章', index: 0, pages: [])],
    );
    final shelf = ContentLibraryComicReaderDataSource(
      library: library,
      item: item,
      gateway: gateway,
      fetcher: (_) async => throw StateError('shelf did not use the cached preview'),
    );
    addTearDown(shelf.dispose);
    expect(await shelf.loadImageBytes(item.id.value, 'chapter-1', 'image-1'), [4, 5, 6]);
    final usage = await management.loadUsage();
    expect(usage.entries.single.title, _summary.title);
    expect(usage.totalBytes, 3);

    final refreshed = await reopened.reloadChapterContent('manga-1', 'chapter-1');
    expect(refreshed.images.single.id, 'image-1');
    expect(await reopened.isImagePersistentlyCached('manga-1', 'chapter-1', 'image-1'), isFalse);
    expect(await reopened.loadImageBytes('manga-1', 'chapter-1', 'image-1'), [4, 5, 6]);
    expect(downloads, 3);
    expect(await management.clear(), 3);
    expect(await reopened.isImagePersistentlyCached('manga-1', 'chapter-1', 'image-1'), isFalse);
  });

  test('preview orders non-contiguous source pages before handing them to the reader', () async {
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: _Gateway(pageIndexes: [30, 10, 20]),
    );
    addTearDown(reader.dispose);
    final content = await reader.loadChapterContent('manga-1', 'chapter-1');
    expect(content.images.map((image) => (image.id, image.index)), [('image-2', 0), ('image-3', 1), ('image-1', 2)]);
  });

  test('expired resource tokens trigger only one fresh manifest attempt', () async {
    final gateway = _Gateway();
    var fetches = 0;
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: gateway,
      fetcher: (uri) async {
        fetches++;
        throw ComicImageHttpStatusException(HttpStatus.gone, uri);
      },
    );
    await reader.loadChapterContent('manga-1', 'chapter-1');
    await expectLater(reader.loadImageBytes('manga-1', 'chapter-1', 'image-1'), throwsA(isA<ReaderFailure>()));
    expect(gateway.contentCalls, 2);
    expect(fetches, 2);
  });

  test('refreshes and retries only once after an explicit authorization failure', () async {
    final gateway = _Gateway(varyUrlByCall: true);
    final fetched = <Uri>[];
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: gateway,
      fetcher: (uri) async {
        fetched.add(uri);
        throw ComicImageHttpStatusException(403, uri);
      },
    );
    await reader.loadChapterContent('manga-1', 'chapter-1');

    await expectLater(
      reader.loadImageBytes('manga-1', 'chapter-1', 'image-1'),
      throwsA(isA<ReaderFailure>().having((failure) => failure.code, 'code', 'source_comic_image_load_failed')),
    );

    expect(gateway.contentCalls, 2);
    expect(fetched.map((uri) => uri.queryParameters['generation']), <String?>['1', '2']);
  });

  test('keeps progress in the route-lifetime state store', () async {
    final store = TransientComicReaderStateStore();
    const progress = ComicReaderProgress(chapterId: 'chapter-2', imageId: 'image-1', imageFraction: .4, chapterIndex: 1, bookFraction: .8);
    await store.saveProgress('manga-1', progress);
    expect(await store.loadProgress('manga-1'), progress);
    expect(await store.loadBookmarks('manga-1'), isEmpty);
  });

  test('keeps only three recently used preview manifests', () async {
    final gateway = _Gateway();
    final reader = TransientSourceComicReaderDataSource(detail: _detail, catalog: _catalogWithChapters(4), gateway: gateway);

    for (final chapterId in <String>['chapter-1', 'chapter-2', 'chapter-3']) {
      await reader.loadChapterContent('manga-1', chapterId);
    }
    await reader.loadChapterContent('manga-1', 'chapter-1');
    await reader.loadChapterContent('manga-1', 'chapter-4');
    await reader.loadChapterContent('manga-1', 'chapter-2');

    expect(gateway.contentCalls, 5, reason: 'touching chapter-1 makes chapter-2 the least recently used manifest');
  });

  test('reports a safe image location when a preview image request fails', () async {
    final reader = TransientSourceComicReaderDataSource(
      detail: _detail,
      catalog: _catalog,
      gateway: _Gateway(),
      fetcher: (_) => throw StateError('https://private.example/signed-image'),
    );
    await reader.loadChapterContent('manga-1', 'chapter-1');

    await expectLater(
      reader.loadImageBytes('manga-1', 'chapter-1', 'image-1'),
      throwsA(
        isA<ReaderFailure>()
            .having((failure) => failure.code, 'code', 'source_comic_image_load_failed')
            .having((failure) => failure.location, 'location', '下载漫画图片')
            .having((failure) => failure.message, 'message', '漫画图片暂时无法加载，请检查网络后重试。'),
      ),
    );
  });
}

final class _Gateway implements SourceContentGateway {
  _Gateway({
    this.pageCount = 1,
    this.imageHeight = 200,
    this.pageIndexes,
    this.varyUrlByCall = true,
    this.contentRelease,
    this.beforeContent,
  });

  final int pageCount;
  final int imageHeight;
  final List<int>? pageIndexes;
  final bool varyUrlByCall;
  final Completer<void>? contentRelease;
  final Future<void> Function(String chapterId)? beforeContent;
  final Completer<void> contentStarted = Completer<void>();
  int contentCalls = 0;

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    contentCalls += 1;
    if (!contentStarted.isCompleted) contentStarted.complete();
    await contentRelease?.future;
    await beforeContent?.call(chapterId);
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例漫画源',
      contentKind: PluginContentKind.manga,
      chapterId: chapterId,
      title: chapterId == 'chapter-1' ? '第一章' : '第二章',
      updatedAt: null,
      text: null,
      pages: <PluginMangaPage>[
        for (var index = 0; index < (pageIndexes?.length ?? pageCount); index++)
          PluginMangaPage(
            id: 'image-${index + 1}',
            index: pageIndexes?[index] ?? index,
            url: Uri.parse('https://example.com/$chapterId/image-${index + 1}.png${varyUrlByCall ? '?generation=$contentCalls' : ''}'),
            mimeType: 'image/png',
            width: 100,
            height: imageHeight,
            resourcePolicy: PluginMangaPageResourcePolicy.sessionOnly,
            expiresAt: null,
          ),
      ],
    );
  }

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) => throw UnimplementedError();
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) => throw UnimplementedError();
  @override
  Future<List<PluginSourceDescriptor>> listSources() => throw UnimplementedError();
  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();
  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();
  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) => throw UnimplementedError();
}

final _detail = PluginContentDetail(
  pluginId: 'org.example.manga',
  sourceName: '示例漫画源',
  summary: _summary,
  aliases: const <String>[],
  catalogUrl: Uri.parse('https://example.com/manga-1'),
);

final _summary = PluginContentSummary(
  id: 'manga-1',
  title: '示例漫画',
  contentKind: PluginContentKind.manga,
  author: '示例作者',
  url: null,
  coverUrl: null,
  description: '示例简介',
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
);

final _catalog = PluginChaptersResult(
  pluginId: 'org.example.manga',
  sourceName: '示例漫画源',
  items: <PluginChapterSummary>[
    PluginChapterSummary(
      id: 'chapter-1',
      title: '第一章',
      order: 0,
      url: null,
      volumeTitle: null,
      wordCount: null,
      updatedAt: null,
      isLocked: false,
      attributes: <PluginContentAttribute>[],
    ),
    PluginChapterSummary(
      id: 'chapter-2',
      title: '第二章',
      order: 1,
      url: null,
      volumeTitle: null,
      wordCount: null,
      updatedAt: null,
      isLocked: false,
      attributes: <PluginContentAttribute>[],
    ),
  ],
);

PluginChaptersResult _catalogWithChapters(int count) => PluginChaptersResult(
  pluginId: 'org.example.manga',
  sourceName: '示例漫画源',
  items: <PluginChapterSummary>[
    for (var index = 0; index < count; index++)
      PluginChapterSummary(
        id: 'chapter-${index + 1}',
        title: '第${index + 1}章',
        order: index,
        url: null,
        volumeTitle: null,
        wordCount: null,
        updatedAt: null,
        isLocked: false,
        attributes: const <PluginContentAttribute>[],
      ),
  ],
);
