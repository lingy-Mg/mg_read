import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart' show ComicPageTurnLayout, ComicReaderPreferences, ComicReaderProgress;

import 'package:mg_read/app/app_content_library_source_prefetcher_coordinator.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';

import '../core/settings/settings_testkit.dart';

void main() {
  late Directory root;
  late ContentLibrary library;
  late DiagnosticsManager diagnostics;
  late _Gateway gateway;
  late int imageRequests;

  setUp(() async {
    imageRequests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      imageRequests++;
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(<int>[9, 8, 7]);
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    gateway = _Gateway(Uri.parse('http://${server.address.address}:${server.port}/first.png'));
    root = await Directory.systemTemp.createTemp('mg-read-launcher-');
    library = await ContentLibrary.open(dataRoot: root);
    diagnostics = DiagnosticsManager(
      sink: const NoopDiagnosticEventSink(),
      registry: AppDiagnosticEvents.registry,
      source: DiagnosticSource.app,
    );
    addTearDown(() async {
      await diagnostics.close();
      await library.close();
      await root.delete(recursive: true);
    });
  });

  test('deferred launcher keeps novel and manga sessions typed and supplies the manga cover', () async {
    final novel = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '测试小说',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'fixture',
        pluginVersion: '1',
        remoteContentId: 'novel',
      ),
    );
    final mangaCoverUrl = Uri.parse('https://fixture.example/manga-cover.png');
    final manga = await library.addLibraryItem(
      BookshelfAddRequest(
        title: '测试漫画',
        author: null,
        kind: ContentKind.manga,
        pluginId: 'fixture',
        pluginVersion: '1',
        remoteContentId: 'manga',
        coverUrl: mangaCoverUrl,
      ),
    );
    const mangaCoverBytes = <int>[1, 2, 3, 4];
    await library.saveCover(
      key: CoverKey(pluginId: 'fixture', pluginVersion: '1', remoteContentId: 'manga', coverUrl: mangaCoverUrl),
      bytes: mangaCoverBytes,
      mimeType: 'image/png',
    );
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    await settings.set(AppSettingKeys.novelPreloadChapterCount, 4);
    addTearDown(settings.close);
    final launcher = DeferredLibraryReaderLauncher(
      () async => library,
      gateway,
      AppContentLibrarySourcePrefetcherCoordinator(diagnostics),
      settings,
    );

    final novelRequest = await launcher.launch(novel.id.value);
    final mangaRequest = await launcher.launch(manga.id.value);

    expect(novelRequest, isA<NovelReaderLaunchRequest>());
    expect(mangaRequest, isA<ComicReaderLaunchRequest>());
    expect((novelRequest as NovelReaderLaunchRequest).chapterPreloadCount, 4);
    expect((mangaRequest as ComicReaderLaunchRequest).chapterPreloadCount, 4);
    expect(mangaRequest.entryCoverBytes, mangaCoverBytes);
    expect(await launcher.warmLocal(novel.id.value), isA<NovelReaderLaunchRequest>());
    // Launch prepares the manifest. Only the reading page downloads the image.
    addTearDown((mangaRequest.dataSource as DisposableReaderDataSource).dispose);
    expect(await launcher.warmLocal(manga.id.value), isNull);
    expect(await mangaRequest.dataSource.loadImageBytes(manga.id.value, 'chapter-1', 'image-1'), [9, 8, 7]);
    final warm = await launcher.warmLocal(manga.id.value);
    expect(warm, isA<ComicReaderLaunchRequest>());
    addTearDown(((warm as ComicReaderLaunchRequest).dataSource as DisposableReaderDataSource).dispose);
  });

  test('unshelved comics share reader preferences across sources without changing novel settings', () async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    addTearDown(settings.close);
    await settings.initialize();
    await settings.set(AppSettingKeys.readerPreferences, {'fontSize': 26});
    final launcher = DeferredLibraryReaderLauncher(
      () async => library,
      gateway,
      AppContentLibrarySourcePrefetcherCoordinator(diagnostics),
      settings,
    );

    Future<ComicReaderLaunchRequest> open(String source, {String? chapterId}) async {
      final book = BookshelfAddRequest(
        title: '漫画 $source',
        author: null,
        kind: ContentKind.manga,
        pluginId: source,
        pluginVersion: '1',
        remoteContentId: 'manga',
      );
      final catalog = await gateway.getChapters(pluginId: source, id: book.remoteContentId);
      final entry = SourceReaderEntry(chapterId: chapterId);
      final request = await launcher.launchSource(book: book, catalog: catalog, entry: entry) as ComicReaderLaunchRequest;
      addTearDown(request.disposeDataSource);
      return request;
    }

    await settings.set(AppSettingKeys.comicReaderPreferences, {'contentWidthFraction': .65, 'pageTurnLayout': 'horizontal'});
    final first = await open('source.first');
    const saved = ComicReaderPreferences(contentWidthFraction: .65, pageTurnLayout: ComicPageTurnLayout.horizontal);
    expect(await first.stateStore.loadPreferences(), saved);
    final changed = saved.copyWith(brightness: .75, pageTurnFraction: .8);
    await first.stateStore.savePreferences(changed);

    final second = await open('source.second', chapterId: 'chapter-2');
    expect(second.bookId, isNot(first.bookId));
    expect(await second.stateStore.loadPreferences(), changed);
    await second.stateStore.savePreferences(changed.copyWith(singleHandMode: true));
    expect((await first.stateStore.loadPreferences())?.singleHandMode, isTrue);
    expect(await library.loadShelfProjection(), isEmpty);
    expect(settings.get(AppSettingKeys.readerPreferences), {'fontSize': 26});
  });

  test('a selected discovery comic chapter resumes from its persisted manifest and image after shelf add and restart', () async {
    const book = BookshelfAddRequest(
      title: '发现漫画',
      author: null,
      kind: ContentKind.manga,
      pluginId: 'fixture',
      pluginVersion: '1',
      remoteContentId: 'manga',
    );
    final launcher = DeferredLibraryReaderLauncher(() async => library, gateway, AppContentLibrarySourcePrefetcherCoordinator(diagnostics));
    final catalog = await gateway.getChapters(pluginId: book.pluginId, id: book.remoteContentId);
    final entry = SourceReaderEntry(
      chapterId: 'chapter-2',
      onAddToBookshelf: (bookId) async {
        final saved = await library.addLibraryItem(book);
        expect(saved.id.value, bookId);
      },
    );
    final discovery = await launcher.launchSource(book: book, catalog: catalog, entry: entry) as ComicReaderLaunchRequest;
    addTearDown(discovery.disposeDataSource);
    final id = discovery.bookId;
    expect(discovery.initialChapterIndex, 1);
    expect(await discovery.dataSource.loadImageBytes(id, 'chapter-2', 'image-1'), [9, 8, 7]);
    const progress = ComicReaderProgress(chapterId: 'chapter-2', imageId: 'image-1', imageFraction: .4, chapterIndex: 1, bookFraction: .7);
    await discovery.stateStore.saveProgress(id, progress);
    expect(await library.loadShelfProjection(), isEmpty);
    final before = (await library.openMangaReaderSession(LibraryItemId(id)))!;
    expect(before.item.isOnShelf, isFalse);
    expect(before.initialChapter.remoteIdentity, 'chapter-2');
    expect(before.initialChapter.contentReference, isNotNull);
    expect((await library.inspectMangaImageCache()).items.single.itemId.value, id);
    await discovery.onAddToBookshelf!(id);
    await discovery.disposeDataSource();

    await library.close();
    library = await ContentLibrary.open(dataRoot: root);
    final saved = (await library.loadShelfProjection()).single;
    expect(saved.itemId.value, id);
    expect(saved.chapterPosition, 1);
    final after = (await library.openMangaReaderSession(saved.itemId))!;
    expect(after.catalogCount, 2);
    expect(after.initialChapter.id.value, before.initialChapter.id.value);
    expect(after.initialChapter.contentReference, before.initialChapter.contentReference);
    final shelf = await launcher.launch(saved.itemId.value) as ComicReaderLaunchRequest;
    addTearDown(shelf.disposeDataSource);
    expect(shelf.onAddToBookshelf, isNull);
    expect(shelf.initialChapterIndex, isNull);
    expect(shelf.preparationKind, ReaderLaunchPreparationKind.persistent);
    final resumed = (await shelf.stateStore.loadProgress(id))!;
    expect(resumed.chapterId, progress.chapterId);
    expect(resumed.imageId, progress.imageId);
    expect(resumed.imageFraction, progress.imageFraction);
    expect(await shelf.dataSource.loadImageBytes(id, resumed.chapterId, resumed.imageId), [9, 8, 7]);
    expect(imageRequests, 1);
  });
}

final class _Gateway implements SourceContentGateway {
  const _Gateway(this.imageUri);

  final Uri imageUri;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: 'fixture',
    items: <PluginChapterSummary>[
      for (var index = 0; index < (id == 'manga' ? 2 : 1); index++)
        PluginChapterSummary(
          id: 'chapter-${index + 1}',
          title: index == 0 ? '第一章' : '第二章',
          order: index,
          url: null,
          volumeTitle: null,
          wordCount: 4,
          updatedAt: null,
          isLocked: false,
          attributes: <PluginContentAttribute>[],
        ),
    ],
  );

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async => id == 'manga'
      ? PluginChapterContent(
          pluginId: pluginId,
          sourceName: 'fixture',
          contentKind: PluginContentKind.manga,
          chapterId: chapterId,
          title: '第一话',
          updatedAt: DateTime.utc(2026),
          text: null,
          pages: <PluginMangaPage>[
            PluginMangaPage(
              id: 'image-1',
              index: 0,
              url: imageUri,
              mimeType: 'image/png',
              width: 100,
              height: 200,
              resourcePolicy: PluginMangaPageResourcePolicy.durable,
              expiresAt: null,
            ),
          ],
        )
      : PluginChapterContent(
          pluginId: pluginId,
          sourceName: 'fixture',
          contentKind: PluginContentKind.novel,
          chapterId: chapterId,
          title: '第一章',
          updatedAt: null,
          text: '测试正文',
          pages: const <PluginMangaPage>[],
        );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
