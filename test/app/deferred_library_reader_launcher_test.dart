import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_content_library_source_prefetcher_coordinator.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';

import '../core/settings/settings_testkit.dart';

void main() {
  test('deferred launcher keeps novel and manga sessions typed and supplies the manga cover', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(<int>[9, 8, 7]);
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final root = await Directory.systemTemp.createTemp('mg-read-launcher-');
    final library = await ContentLibrary.open(dataRoot: root);
    final diagnostics = DiagnosticsManager(
      sink: const NoopDiagnosticEventSink(),
      registry: AppDiagnosticEvents.registry,
      source: DiagnosticSource.app,
    );
    addTearDown(() async {
      await diagnostics.close();
      await library.close();
      await root.delete(recursive: true);
    });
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
    final gateway = _Gateway(Uri.parse('http://${server.address.address}:${server.port}/first.png'));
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
}

final class _Gateway implements SourceContentGateway {
  const _Gateway(this.imageUri);

  final Uri imageUri;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: 'fixture',
    items: <PluginChapterSummary>[
      PluginChapterSummary(
        id: 'chapter-1',
        title: '第一章',
        order: 0,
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
