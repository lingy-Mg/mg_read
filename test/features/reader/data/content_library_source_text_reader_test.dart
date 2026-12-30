import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/core/persistence/persistence.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/application/content_library_source_prefetcher.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/features/reader/application/reader_launch_failure.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/data/content_library_source_text_reader.dart';
import 'package:mg_read/features/reader/data/content_library_text_reader_state_store.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  test('adding a discovery book during a page turn keeps the in-flight body and its original chapter', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-in-flight-promotion-');
    final library = await ContentLibrary.open(dataRoot: root);
    final gateway = _BlockedSecondChapter();
    addTearDown(() async {
      gateway.release();
      await library.close();
      await root.delete(recursive: true);
    });
    BookshelfAddRequest book(String version) => BookshelfAddRequest(
      title: '入架时翻页',
      author: null,
      kind: ContentKind.novel,
      pluginId: 'org.example.source',
      pluginVersion: version,
      remoteContentId: 'turn',
    );
    final item = await library.ensureReadingItem(book('1'));
    final request = await ContentLibrarySourceTextReader(library, gateway).launch(item.id.value);
    final next = request.dataSource.loadChapterContent(request.bookId, 'chapter-2');
    await gateway.started.future.timeout(const Duration(seconds: 3));
    expect((await library.addLibraryItem(book('2'))).id.value, request.bookId);
    gateway.release();
    expect((await next).paragraphs.single.text, '第二章正文');
    await (() async {
      while ((await library.listAllCatalog(item.id)).last.contentStatus != 'ready') {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    })().timeout(const Duration(seconds: 5));
    expect(gateway.requestedContentChapterIds, ['chapter-1', 'chapter-2']);
  });

  test('a scheduled chapter failure retains the original source context outside the user-facing message', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-novel-failure-');
    final library = await ContentLibrary.open(dataRoot: root);
    final priority = ValueNotifier<ReaderChapterPriority?>(ReaderChapterPriority.foreground);
    addTearDown(() async {
      priority.dispose();
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await _addNovelItem(library, 'book-1');
    final request = await ContentLibrarySourceTextReader(library, _BodyFailureGateway()).launch(item.id.value);
    final data = request.dataSource as ScheduledTextReaderDataSource;
    await expectLater(
      data.loadScheduledChapter(request.bookId, 'chapter-2', priority),
      throwsA(
        isA<ReaderFailure>()
            .having((failure) => failure.code, 'code', 'source_text_content_load_failed')
            .having((failure) => failure.location, 'location', '请求小说章节正文')
            .having((failure) => failure.message, 'message', '小说正文暂时无法加载，请检查数据源或网络后重试。')
            .having((failure) => failure.cause.toString(), 'original cause', contains('https://private.example/signed-url'))
            .having(
              (failure) => failure.cause.toString(),
              'source context',
              contains('source=org.example.source; book=book-1; chapter=chapter-2'),
            ),
      ),
    );
  });

  test('removing a book while reading prevents a late body from populating its retained catalog', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-stale-chapter-');
    final library = await ContentLibrary.open(dataRoot: root);
    final gateway = _BlockedSecondChapter();
    addTearDown(() async {
      gateway.release();
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await _addNovelItem(library, 'removed');
    final request = await ContentLibrarySourceTextReader(library, gateway).launch(item.id.value);
    final reading = request.dataSource.loadChapterContent(item.id.value, 'chapter-2');
    await gateway.started.future.timeout(const Duration(seconds: 3));
    final entry = (await library.listAllCatalog(item.id)).last;
    await library.removeLibraryItem(item.id, LibraryRemovalPolicy.removeFromShelfKeepContent);
    gateway.release();
    await expectLater(reading, throwsA(isA<PluginRuntimeException>().having((error) => error.code, 'code', 'cancelled')));
    expect(await library.openContent(entry.id), isNull);
  });

  test('shelf warm, one-worker cache and page turn share one body and one write, promoting the queued request', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-three-consumers-');
    final library = await ContentLibrary.open(dataRoot: root);
    final container = ProviderContainer();
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    final gateway = _BlockedSecondChapter();
    addTearDown(() async {
      gateway.release();
      container.dispose();
      await settings.close();
      await library.close();
      await root.delete(recursive: true);
    });
    await settings.initialize();
    await settings.set(AppSettingKeys.novelPreloadChapterCount, 1);
    final item = await _addNovelItem(library, 'shared');
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway, settings: settings);
    prefetcher.start(item);
    final pending = await gateway.started.future.timeout(const Duration(seconds: 3));
    expect(pending.priority, PluginInvocationPriority.prefetch);
    final oldVersion = (await library.listAllCatalog(item.id)).last.contentVersion;
    final tasks = container.read(chapterCacheTaskControllerProvider.notifier);
    final request = await ContentLibrarySourceTextReader(library, gateway, prefetcher, settings, tasks).launch(item.id.value);
    await request.extensions.chapterCacheCapability!.startCaching(
      item.id.value,
      const ReaderChapterCacheRequest(chapterCount: 2, concurrency: 1, delay: Duration.zero),
    );
    await gateway.download.future.timeout(const Duration(seconds: 3));
    final reading = request.dataSource.loadChapterContent(item.id.value, 'chapter-2');
    await gateway.foreground.future.timeout(const Duration(seconds: 3));
    expect(pending.priority, PluginInvocationPriority.foreground);
    tasks.cancelAndDismiss();
    expect(pending.isCancelled, isFalse);
    gateway.release();
    expect((await reading).paragraphs.single.text, '第二章正文');
    await prefetcher.waitFor(item.id.value);
    expect(gateway.requestedContentChapterIds, ['chapter-1', 'chapter-2']);
    final second = (await library.listAllCatalog(item.id)).last;
    expect(second.contentVersion, oldVersion + 1);
    expect(second.contentStatus, 'ready');
    expect(container.read(chapterCacheTaskControllerProvider), isNull);
  });

  for (final refresh in [false, true]) {
    test(
      'a ${refresh ? "forced refresh" : "dismissed download"} aborts stale work and late completion cannot replace new content',
      () async {
        final root = await Directory.systemTemp.createTemp('mg-read-cache-stop-');
        final library = await ContentLibrary.open(dataRoot: root);
        final container = ProviderContainer();
        final gateway = _BlockedSecondChapter();
        addTearDown(() async {
          gateway.release();
          container.dispose();
          await library.close();
          await root.delete(recursive: true);
        });
        final item = await _addNovelItem(library, 'cancelled');
        final tasks = container.read(chapterCacheTaskControllerProvider.notifier);
        final request = await ContentLibrarySourceTextReader(library, gateway, null, null, tasks).launch(item.id.value);
        await request.extensions.chapterCacheCapability!.startCaching(
          item.id.value,
          const ReaderChapterCacheRequest(chapterCount: 2, concurrency: 1, delay: Duration.zero),
        );
        final cancelled = await gateway.started.future.timeout(const Duration(seconds: 3));
        expect(cancelled.priority, PluginInvocationPriority.download);
        if (!refresh) tasks.cancelAndDismiss();
        final reading = refresh
            ? request.extensions.chapterRefreshCapability!.refreshChapter(item.id.value, 'chapter-2')
            : request.dataSource.loadChapterContent(item.id.value, 'chapter-2');
        expect((await reading.timeout(const Duration(seconds: 3))).paragraphs.single.text, '新正文');
        expect(cancelled.isCancelled, isTrue);
        gateway.release();
        await gateway.late.future;
        await (() async {
          while ((await library.listAllCatalog(item.id)).last.contentStatus != 'ready') {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        })().timeout(const Duration(seconds: 3));
        final session = (await library.openNovelReaderSession(item.id))!;
        final second = (await session.itemAtIndex(1))!;
        expect((await session.readContent(second) as NovelChapterContent).text, '新正文');
        expect(gateway.requestedContentChapterIds, ['chapter-1', 'chapter-2', 'chapter-2']);
      },
    );
  }

  test('shelf chapter retries transient failure and releases failed shared loads for manual retry', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-chapter-retry-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await _addNovelItem(library, 'retry-book');
    await library.syncNovelCatalog(
      itemId: item.id,
      chapters: const <SourceNovelCatalogChapter>[
        SourceNovelCatalogChapter(remoteIdentity: 'chapter-1', title: '第一章', index: 0),
        SourceNovelCatalogChapter(remoteIdentity: 'chapter-2', title: '第二章', index: 1),
      ],
    );
    final session = (await library.openNovelReaderSession(item.id))!;
    await session.cacheChapter(entry: session.initialChapter, text: '当前正文');
    final gateway = _RetryContentGateway();
    final request = await ContentLibrarySourceTextReader(library, gateway).launch(item.id.value);
    await expectLater(request.dataSource.loadChapterContent(item.id.value, 'chapter-2'), throwsA(isA<TimeoutException>()));
    expect(gateway.attempts, 3);
    gateway.failuresRemaining = 1;
    final results = await Future.wait([
      request.dataSource.loadChapterContent(item.id.value, 'chapter-2'),
      request.dataSource.loadChapterContent(item.id.value, 'chapter-2'),
    ]);
    expect(results.every((chapter) => chapter.chapterId == 'chapter-2'), isTrue);
    expect(gateway.attempts, 5, reason: 'manual retry starts fresh and concurrent consumers share its retry budget');
  });

  test('discovery and shelf novels share preferences but keep independent durable progress', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-trial-settings-');
    final library = await ContentLibrary.open(dataRoot: root);
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    addTearDown(() async {
      await settings.close();
      await library.close();
      await root.delete(recursive: true);
    });
    await settings.initialize();
    final item = await _addNovelItem(library, 'on-shelf');
    final shelf = ContentLibraryTextReaderStateStore(library, itemId: item.id, settings: settings);
    final gateway = _FakeGateway();
    final unshelved = await library.ensureReadingItem(
      const BookshelfAddRequest(
        title: '未入架',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'unshelved',
      ),
    );
    final catalog = await gateway.getChapters(pluginId: 'org.example.source', id: 'unshelved');
    await library.syncNovelCatalog(itemId: unshelved.id, chapters: sourceNovelCatalog(catalog.items));
    final reader = ContentLibrarySourceTextReader(library, gateway, null, settings);
    final request = await reader.launch(unshelved.id.value, entry: const SourceReaderEntry(chapterId: 'chapter-2'));
    expect((await request.stateStore.loadProgress(request.bookId))?.chapterId, 'chapter-2');
    expect(await request.stateStore.loadPreferences(), isNull);
    const saved = TextReaderPreferences(fontSize: 25, navigationMode: ReaderNavigationMode.verticalScroll);
    await shelf.savePreferences(saved);
    expect(await request.stateStore.loadPreferences(), saved);

    final updated = saved.copyWith(fontSize: 21);
    await request.stateStore.savePreferences(updated);
    await request.stateStore.saveProgress(request.bookId, const ReaderProgress(chapterId: 'chapter-1', paragraphId: 'p1'));
    expect(await shelf.loadPreferences(), updated);
    final reopened = await reader.launch(unshelved.id.value);
    expect(await reopened.stateStore.loadPreferences(), updated);
    expect(await reopened.stateStore.loadProgress(reopened.bookId), const ReaderProgress(chapterId: 'chapter-1', paragraphId: 'p1'));
    expect(await shelf.loadProgress(item.id.value), isNull);
    expect((await library.listLibrary(const LibraryQuery())).items.single.id.value, item.id.value);
  });

  test('shares and round-trips global reader preferences across book stores', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-settings-');
    final registry = RecordDocumentRegistry(<RecordDocumentCodec>[
      ...contentLibraryRecordDocumentCodecs,
      ...settingsRecordDocumentCodecs(AppSettingKeys.registry, scopeKind: 'app'),
    ]);
    AppPersistence? persistence = await AppPersistence.open(dataRoot: root, registry: registry);
    ContentLibrary? library = ContentLibrary.fromPersistence(persistence);
    AppSettingsManager? settings = AppSettingsManager(
      store: PersistentSettingsStore(
        records: persistence.metadataRecords,
        scope: const ScopeKey(kind: 'app', id: 'primary'),
        registry: AppSettingKeys.registry,
      ),
      registry: AppSettingKeys.registry,
    );
    addTearDown(() async {
      await settings?.close();
      await library?.close();
      await persistence?.close();
      await root.delete(recursive: true);
    });
    await settings.initialize();
    final first = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '第一本',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'fixture',
        pluginVersion: '1.0.0',
        remoteContentId: 'reader-settings-1',
      ),
    );
    final expected = const TextReaderPreferences(
      theme: ReaderThemePreset.deepNight,
      lastNonNightTheme: ReaderThemePreset.eyeCare,
      lastNightTheme: ReaderThemePreset.deepNight,
      background: ReaderBackgroundPreset.softPaper,
      font: ReaderFontPreset.serif,
      customFontId: 'font-1',
      fontSize: 32,
      fontWeight: 600,
      letterSpacing: .8,
      lineHeight: 2.1,
      paragraphSpacing: 22,
      firstLineIndent: 2,
      horizontalPadding: 40,
      topPadding: 64,
      bottomPadding: 64,
      brightness: .5,
      navigationMode: ReaderNavigationMode.verticalScroll,
      singleHandMode: true,
      keepScreenOn: false,
      pageAnimation: ReaderPageAnimation.cover,
      immersiveMode: true,
      showBookComments: false,
      showChapterComments: false,
      showParagraphComments: false,
    );
    await ContentLibraryTextReaderStateStore(library, itemId: first.id, settings: settings).savePreferences(expected);
    await settings.flush();
    await settings.close();
    settings = null;
    await library.close();
    library = null;
    await persistence.close();
    persistence = null;

    persistence = await AppPersistence.open(dataRoot: root, registry: registry);
    library = ContentLibrary.fromPersistence(persistence);
    settings = AppSettingsManager(
      store: PersistentSettingsStore(
        records: persistence.metadataRecords,
        scope: const ScopeKey(kind: 'app', id: 'primary'),
        registry: AppSettingKeys.registry,
      ),
      registry: AppSettingKeys.registry,
    );
    await settings.initialize();
    final second = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '第二本',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'fixture',
        pluginVersion: '1.0.0',
        remoteContentId: 'reader-settings-2',
      ),
    );
    final restored = await ContentLibraryTextReaderStateStore(library, itemId: second.id, settings: settings).loadPreferences();
    expect(restored, expected);
  });

  test('opens a persisted shelf source and restores durable reading progress', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final saver = ContentLibraryDiscoveryBookshelfSaver(library);
    await saver.save(
      source: PluginSourceDescriptor(
        id: 'org.example.source',
        displayName: '示例数据源',
        pluginVersion: '1.0.0',
        contentKinds: const <PluginContentKind>[PluginContentKind.novel],
      ),
      content: PluginContentSummary(
        id: 'book-1',
        title: '测试书',
        contentKind: PluginContentKind.novel,
        author: '测试作者',
        url: Uri.parse('https://source.example/books/book-1'),
        coverUrl: null,
        description: '测试简介',
        language: null,
        status: PluginContentStatus.ongoing,
        access: PluginAccessKind.unknown,
        wordCount: 123456,
        chapterCount: 2,
        publishedAt: null,
        updatedAt: null,
        latestChapter: PluginLatestChapter(
          id: 'chapter-2',
          title: '第二章',
          url: Uri.parse('https://source.example/books/book-1/chapter-2'),
          updatedAt: null,
        ),
        categories: const <String>['玄幻'],
        tags: const <String>[],
        attributes: const <PluginContentAttribute>[],
      ),
    );
    final item = (await library.listLibrary(const LibraryQuery())).items.single;
    final gateway = _FakeGateway();
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    await settings.set(AppSettingKeys.novelPreloadChapterCount, 3);
    addTearDown(settings.close);
    final reader = ContentLibrarySourceTextReader(library, gateway, null, settings);

    final firstRequest = await reader.launch(item.id.value);
    expect(firstRequest.bookId, item.id.value);
    expect(firstRequest.chapterPreloadCount, 3);
    expect(gateway.requestedCatalogCount, 1);
    expect(gateway.requestedDetailCount, 0);
    expect(firstRequest.extensions.chapterStateCapability, isNotNull);
    final chapterStates = await firstRequest.extensions.chapterStateCapability!.loadChapterStates(item.id.value, const <String>[
      'chapter-2',
      'missing',
      'chapter-1',
    ]);
    expect(chapterStates.keys, containsAll(<String>['chapter-1', 'chapter-2']));
    expect(chapterStates['chapter-1']?.availability, ReaderChapterAvailability.downloading);
    expect(chapterStates['chapter-2']?.availability, ReaderChapterAvailability.notDownloaded);
    final bookInfo = await firstRequest.dataSource.loadBookInfo(item.id.value);
    expect(bookInfo.description, '测试简介');
    expect(bookInfo.sourceName, '示例数据源');
    expect(bookInfo.sourceUrl, Uri.parse('https://source.example/books/book-1'));
    expect(bookInfo.wordCount, 123456);
    expect(bookInfo.chapterCount, 2);
    expect(bookInfo.statusLabel, '连载');
    expect(bookInfo.latestChapterTitle, '第二章');
    expect(bookInfo.latestChapterUrl, Uri.parse('https://source.example/books/book-1/chapter-2'));
    expect(await library.listAllCatalog(item.id), hasLength(2));
    expect((await firstRequest.dataSource.loadChapterContent(item.id.value, 'chapter-1')).paragraphs.single.text, '第一段。');
    expect(
      (await firstRequest.dataSource.loadChapterContent(item.id.value, 'chapter-1')).chapterUrl,
      'https://source.example/books/book-1/chapter-1',
    );
    expect(gateway.requestedContentChapterIds, <String>['chapter-1']);
    // Seeded content is readable before its background write commits.
    await (() async {
      while ((await library.listAllCatalog(item.id)).first.contentStatus != 'ready') {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    })().timeout(const Duration(seconds: 5));
    expect((await library.listAllCatalog(item.id)).first.contentStatus, 'ready');
    final persistedStates = await firstRequest.extensions.chapterStateCapability!.loadChapterStates(item.id.value, const <String>[
      'chapter-1',
    ]);
    expect(persistedStates['chapter-1']?.availability, ReaderChapterAvailability.downloaded);
    final warmCatalogCount = gateway.requestedCatalogCount;
    final warmDetailCount = gateway.requestedDetailCount;
    final warm = await reader.warmLocal(item.id.value);
    expect(warm, isNotNull);
    expect(warm!.preparationKind, ReaderLaunchPreparationKind.memory);
    expect(gateway.requestedCatalogCount, warmCatalogCount);
    expect(gateway.requestedDetailCount, warmDetailCount);
    final hydrated = await library.getLibraryItem(item.id);
    expect(hydrated?.revision, item.revision, reason: 'catalog and body writes do not revise item metadata');
    expect(await firstRequest.stateStore.loadProgress(item.id.value), isNull);
    await firstRequest.stateStore.saveProgress(
      item.id.value,
      const ReaderProgress(
        chapterId: 'chapter-2',
        paragraphId: 'chapter-2:paragraph:0',
        characterOffset: 12,
        chapterIndex: 1,
        chapterFraction: 0.4,
        bookFraction: 0.7,
      ),
    );
    final secondRequest = await reader.launch(item.id.value);
    final restored = await secondRequest.stateStore.loadProgress(item.id.value);
    expect(restored?.chapterId, 'chapter-2');
    expect(restored?.paragraphId, 'chapter-2:paragraph:0');
    expect(restored?.bookFraction, 0.7);
    expect((await secondRequest.dataSource.loadChapterContent(item.id.value, 'chapter-1')).paragraphs.single.text, '第一段。');
    expect(gateway.requestedCatalogCount, 1);
    // Local launch uses the fixed session upper bound and shelf metadata;
    // optional remote detail is not fetched again.
    expect(gateway.requestedDetailCount, 0);
    expect(gateway.requestedContentChapterIds, <String>['chapter-1', 'chapter-2']);
  });

  test('global cache capability persists the selected chapter range', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-cache-');
    final library = await ContentLibrary.open(dataRoot: root);
    final container = ProviderContainer();
    addTearDown(() async {
      container.dispose();
      await library.close();
      await root.delete(recursive: true);
    });
    final saver = ContentLibraryDiscoveryBookshelfSaver(library);
    await saver.save(
      source: PluginSourceDescriptor(
        id: 'org.example.source',
        displayName: '示例数据源',
        pluginVersion: '1.0.0',
        contentKinds: const <PluginContentKind>[PluginContentKind.novel],
      ),
      content: PluginContentSummary(
        id: 'book-cache',
        title: '章节缓存测试书',
        contentKind: PluginContentKind.novel,
        author: null,
        url: Uri.parse('https://source.example/books/book-cache'),
        coverUrl: null,
        description: null,
        language: null,
        status: PluginContentStatus.ongoing,
        access: PluginAccessKind.unknown,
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
    final item = (await library.listLibrary(const LibraryQuery())).items.single;
    final gateway = _FakeGateway();
    final tasks = container.read(chapterCacheTaskControllerProvider.notifier);
    final request = await ContentLibrarySourceTextReader(library, gateway, null, null, tasks).launch(item.id.value);
    final capability = request.extensions.chapterCacheCapability;

    expect(capability, isNotNull);
    await capability!.startCaching(item.id.value, const ReaderChapterCacheRequest(chapterCount: 2, concurrency: 1, delay: Duration.zero));
    for (var attempt = 0; attempt < 100; attempt += 1) {
      if (container.read(chapterCacheTaskControllerProvider)?.status == ChapterCacheTaskStatus.completed) break;
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }

    final task = container.read(chapterCacheTaskControllerProvider);
    expect(task?.status, ChapterCacheTaskStatus.completed);
    expect(task?.cached, 2);
    expect(task?.failed, 0);
    expect(gateway.requestedContentChapterIds, <String>['chapter-1', 'chapter-2']);
    expect((await library.listAllCatalog(item.id)).map((entry) => entry.contentStatus), everyElement('ready'));
  });

  test('reports the source stage and safe code when catalog loading fails', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '测试书',
        author: '测试作者',
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-1',
      ),
    );

    await expectLater(
      ContentLibrarySourceTextReader(library, _CatalogFailureGateway()).launch(item.id.value),
      throwsA(
        isA<ReaderLaunchFailure>()
            .having((failure) => failure.reason, 'reason', ReaderLaunchFailureReason.sourceCatalog)
            .having((failure) => failure.diagnosticCode, 'diagnosticCode', 'reader_launch_source_catalog_timeout'),
      ),
    );
  });

  test('keeps source chapter IDs that contain a colon readable', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '复合章节 ID',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-colon-id',
      ),
    );
    final reader = ContentLibrarySourceTextReader(library, _ColonChapterGateway());

    final request = await reader.launch(item.id.value);
    final content = await request.dataSource.loadChapterContent(item.id.value, 'chapter:1');

    expect(content.paragraphs.single.text, '带冒号 ID 的首章。');
    expect((await library.listAllCatalog(item.id)).first.remoteIdentity, 'chapter:1');
  });

  test('waits for the shared prefetch instead of requesting the catalog twice', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-prefetch-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '共享预取',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-shared-prefetch',
      ),
    );
    final gateway = _GatedCatalogGateway();
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);
    final reader = ContentLibrarySourceTextReader(library, gateway, prefetcher);

    prefetcher.start(item);
    await gateway.catalogRequested.future;
    final launch = reader.launch(item.id.value);
    await Future<void>.delayed(Duration.zero);

    expect(gateway.requestedCatalogCount, 1);
    expect(await library.listAllCatalog(item.id), isEmpty);

    gateway.releaseCatalog();
    final request = await launch;

    expect(request.bookId, item.id.value);
    expect(gateway.requestedCatalogCount, 1);
    expect(gateway.requestedContentChapterIds, <String>['chapter-1']);
    expect(await library.listAllCatalog(item.id), hasLength(2));
  });

  test('starts reading after catalog and body persistence without waiting for detail', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-prefetch-detail-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '详情延迟不阻塞阅读',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-delayed-detail',
      ),
    );
    final gateway = _GatedDetailGateway();
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);
    final reader = ContentLibrarySourceTextReader(library, gateway, prefetcher);

    prefetcher.start(item);
    await gateway.detailRequested.future;

    final request = await reader.launch(item.id.value).timeout(const Duration(seconds: 1));

    expect(request.bookId, item.id.value);
    expect(await library.listAllCatalog(item.id), hasLength(2));
    expect(gateway.requestedContentChapterIds, <String>['chapter-1']);
    gateway.releaseDetail();
    await prefetcher.waitFor(item.id.value);
  });

  test('retries once in the reader after a background catalog failure', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-retry-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '失败重试',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-prefetch-retry',
      ),
    );
    final gateway = _FailOnceCatalogGateway();
    final prefetcher = ContentLibrarySourcePrefetcher(library, gateway);
    final reader = ContentLibrarySourceTextReader(library, gateway, prefetcher);

    prefetcher.start(item);
    await prefetcher.waitFor(item.id.value);
    final request = await reader.launch(item.id.value);

    expect(request.bookId, item.id.value);
    expect(gateway.requestedCatalogCount, 2);
    expect(await library.listAllCatalog(item.id), hasLength(2));
  });

  test('appends unseen chapters when remote detail reports more chapters', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-repair-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await library.addLibraryItem(
      const BookshelfAddRequest(
        title: '半目录修复',
        author: null,
        kind: ContentKind.novel,
        pluginId: 'org.example.source',
        pluginVersion: '1.0.0',
        remoteContentId: 'book-partial-repair',
      ),
    );
    await library.syncNovelCatalog(
      itemId: item.id,
      chapters: const <SourceNovelCatalogChapter>[SourceNovelCatalogChapter(remoteIdentity: 'chapter-1', title: '第一章', index: 0)],
    );
    final gateway = _FakeGateway();

    final request = await ContentLibrarySourceTextReader(library, gateway).launch(item.id.value);

    expect(request.bookId, item.id.value);
    // Local launch does not extend a partial catalog by fetching detail or
    // a complete remote catalog.
    expect(gateway.requestedCatalogCount, 0);
    expect(await library.listAllCatalog(item.id), hasLength(1));
  });

  test('forced refresh bypasses caches and keeps the old body after a network failure', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-refresh-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await _addNovelItem(library, 'refresh-book');
    await library.syncNovelCatalog(
      itemId: item.id,
      chapters: const <SourceNovelCatalogChapter>[SourceNovelCatalogChapter(remoteIdentity: 'chapter-1', title: '第一章', index: 0)],
    );
    var session = (await library.openNovelReaderSession(item.id))!;
    await session.cacheChapter(entry: session.initialChapter, text: '旧正文');

    final gateway = _MutableContentGateway('新正文');
    final request = await ContentLibrarySourceTextReader(library, gateway).launch(item.id.value);
    final refresh = request.extensions.chapterRefreshCapability!;
    final refreshed = await refresh.refreshChapter(item.id.value, 'chapter-1');

    expect(refreshed.paragraphs.single.text, '新正文');
    expect(gateway.requestedContentChapterIds, <String>['chapter-1']);
    expect((await request.dataSource.loadChapterContent(item.id.value, 'chapter-1')).paragraphs.single.text, '新正文');
    expect(gateway.requestedContentChapterIds, <String>['chapter-1'], reason: 'the normal read uses refreshed session memory');
    session = (await library.openNovelReaderSession(item.id))!;
    expect((await session.readContent(session.initialChapter) as NovelChapterContent).text, '新正文');

    gateway.failure = StateError('network failed');
    await expectLater(refresh.refreshChapter(item.id.value, 'chapter-1'), throwsStateError);
    session = (await library.openNovelReaderSession(item.id))!;
    expect((await session.readContent(session.initialChapter) as NovelChapterContent).text, '新正文');
  });

  test('catalog commit overlaps the initial remote body request', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-parallel-');
    final library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final item = await _addNovelItem(library, 'parallel-book');
    final gateway = _GatedContentGateway();
    var completed = false;
    final launch = ContentLibrarySourceTextReader(library, gateway).launch(item.id.value).whenComplete(() => completed = true);

    await gateway.contentRequested.future;
    for (var attempt = 0; attempt < 100 && (await library.listAllCatalog(item.id)).isEmpty; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(await library.listAllCatalog(item.id), hasLength(2));
    expect(completed, isFalse);

    gateway.releaseContent();
    expect((await launch).seed?.initialContent.paragraphs.single.text, '并行首章');
  });

  test('live launch returns seeded text without waiting for immutable object persistence', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-nonblocking-write-');
    final contentOpenStarted = Completer<void>();
    final releaseContentOpen = Completer<void>();
    final persistence = await AppPersistence.openForTesting(
      dataRoot: root,
      registry: RecordDocumentRegistry(contentLibraryRecordDocumentCodecs),
      contentOpener: () async {
        contentOpenStarted.complete();
        await releaseContentOpen.future;
        return ContentObjectStore.open(root);
      },
    );
    final library = ContentLibrary.fromPersistence(persistence);
    addTearDown(() async {
      if (!releaseContentOpen.isCompleted) releaseContentOpen.complete();
      await library.close();
      await persistence.close();
      await root.delete(recursive: true);
    });
    await contentOpenStarted.future;
    final item = await _addNovelItem(library, 'nonblocking-write-book');

    final request = await ContentLibrarySourceTextReader(
      library,
      _MutableContentGateway('首帧正文'),
    ).launch(item.id.value).timeout(const Duration(seconds: 1));

    expect(request.seed?.initialContent.paragraphs.single.text, '首帧正文');
    expect(releaseContentOpen.isCompleted, isFalse);
    releaseContentOpen.complete();
  });

  test('object write failure leaves the reader memory body unchanged', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-reader-write-failure-');
    final persistence = await AppPersistence.openForTesting(
      dataRoot: root,
      registry: RecordDocumentRegistry(contentLibraryRecordDocumentCodecs),
      contentOpener: () => Future<ContentObjectStore>.error(StateError('object store unavailable')),
    );
    final library = ContentLibrary.fromPersistence(persistence);
    addTearDown(() async {
      await library.close();
      await persistence.close();
      await root.delete(recursive: true);
    });
    final item = await _addNovelItem(library, 'write-failure-book');
    final gateway = _MutableContentGateway('旧内存正文');
    final request = await ContentLibrarySourceTextReader(library, gateway).launch(item.id.value);
    gateway.body = '不得采用的新正文';

    await expectLater(request.extensions.chapterRefreshCapability!.refreshChapter(item.id.value, 'chapter-1'), throwsStateError);
    expect((await request.dataSource.loadChapterContent(item.id.value, 'chapter-1')).paragraphs.single.text, '旧内存正文');
  });
}

Future<LibraryItem> _addNovelItem(ContentLibrary library, String remoteId) => library.addLibraryItem(
  BookshelfAddRequest(
    title: remoteId,
    author: null,
    kind: ContentKind.novel,
    pluginId: 'org.example.source',
    pluginVersion: '1.0.0',
    remoteContentId: remoteId,
  ),
);

final class _BodyFailureGateway extends _FakeGateway {
  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) {
    if (chapterId == 'chapter-2') throw StateError('https://private.example/signed-url');
    return super.getContent(pluginId: pluginId, id: id, chapterId: chapterId);
  }
}

final class _RetryContentGateway extends _FakeGateway {
  int attempts = 0;
  int failuresRemaining = 3;

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    attempts++;
    if (failuresRemaining-- > 0) throw TimeoutException('网络波动');
    return super.getContent(pluginId: pluginId, id: id, chapterId: chapterId);
  }
}

final class _CatalogFailureGateway extends _FakeGateway {
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) =>
      Future<PluginChaptersResult>.error(AppError.fromCode(AppErrorCode.timeout));
}

final class _ColonChapterGateway extends _FakeGateway {
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: '示例数据源',
    items: <PluginChapterSummary>[_chapter('chapter:1', '第一章', 0), _chapter('chapter:https://2', '第二章', 1)],
  );

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async =>
      PluginChapterContent(
        pluginId: pluginId,
        sourceName: '示例数据源',
        contentKind: PluginContentKind.novel,
        chapterId: chapterId,
        title: '第一章',
        updatedAt: null,
        text: '带冒号 ID 的首章。',
        pages: const <PluginMangaPage>[],
      );
}

final class _GatedCatalogGateway extends _FakeGateway {
  final catalogRequested = Completer<void>();
  final _catalogRelease = Completer<void>();

  void releaseCatalog() => _catalogRelease.complete();

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    requestedCatalogCount += 1;
    if (!catalogRequested.isCompleted) catalogRequested.complete();
    await _catalogRelease.future;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '示例数据源',
      items: <PluginChapterSummary>[_chapter('chapter-1', '第一章', 0), _chapter('chapter-2', '第二章', 1)],
    );
  }
}

final class _GatedContentGateway extends _FakeGateway {
  final contentRequested = Completer<void>();
  final _contentRelease = Completer<void>();

  void releaseContent() => _contentRelease.complete();

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    requestedContentChapterIds.add(chapterId);
    if (!contentRequested.isCompleted) contentRequested.complete();
    await _contentRelease.future;
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例数据源',
      contentKind: PluginContentKind.novel,
      chapterId: chapterId,
      title: '第一章',
      updatedAt: null,
      text: '并行首章',
      pages: const <PluginMangaPage>[],
    );
  }
}

final class _MutableContentGateway extends _FakeGateway {
  _MutableContentGateway(this.body);

  String body;
  Object? failure;

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    requestedContentChapterIds.add(chapterId);
    final error = failure;
    if (error != null) throw error;
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例数据源',
      contentKind: PluginContentKind.novel,
      chapterId: chapterId,
      title: '第一章',
      updatedAt: null,
      text: body,
      pages: const <PluginMangaPage>[],
    );
  }
}

final class _FailOnceCatalogGateway extends _FakeGateway {
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) {
    requestedCatalogCount += 1;
    if (requestedCatalogCount == 1) {
      return Future<PluginChaptersResult>.error(AppError.fromCode(AppErrorCode.timeout));
    }
    return Future<PluginChaptersResult>.value(
      PluginChaptersResult(
        pluginId: pluginId,
        sourceName: '示例数据源',
        items: <PluginChapterSummary>[_chapter('chapter-1', '第一章', 0), _chapter('chapter-2', '第二章', 1)],
      ),
    );
  }
}

final class _GatedDetailGateway extends _FakeGateway {
  final detailRequested = Completer<void>();
  final _detailRelease = Completer<void>();

  void releaseDetail() => _detailRelease.complete();

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async {
    requestedDetailCount += 1;
    if (!detailRequested.isCompleted) detailRequested.complete();
    await _detailRelease.future;
    return super.getDetail(pluginId: pluginId, id: id);
  }
}

final class _BlockedSecondChapter extends _FakeGateway implements CancellableSourceContentGateway {
  final started = Completer<PluginInvocationCancellation>();
  final download = Completer<void>();
  final foreground = Completer<void>();
  final late = Completer<void>();
  final _release = Completer<void>();

  void release() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request) =>
      runZoned(request, zoneValues: {this: cancellation});

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    if (chapterId != 'chapter-2') return super.getContent(pluginId: pluginId, id: id, chapterId: chapterId);
    requestedContentChapterIds.add(chapterId);
    final first = !started.isCompleted;
    if (first) {
      final scope = Zone.current[this] as PluginInvocationCancellation;
      started.complete(scope);
      final stop = scope.onPromote(() {
        if (scope.priority == PluginInvocationPriority.download) download.complete();
        if (scope.priority == PluginInvocationPriority.foreground) foreground.complete();
      });
      await _release.future; // Deliberately ignore cancellation until the test releases this reply.
      stop();
      late.complete();
    }
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例数据源',
      contentKind: PluginContentKind.novel,
      chapterId: chapterId,
      title: '第二章',
      updatedAt: null,
      text: first ? '第二章正文' : '新正文',
      pages: const [],
    );
  }
}

final class _FakeGateway implements SourceContentGateway {
  var requestedCatalogCount = 0;
  final requestedContentChapterIds = <String>[];
  var requestedDetailCount = 0;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    requestedCatalogCount += 1;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '示例数据源',
      items: <PluginChapterSummary>[
        _chapter('chapter-1', '第一章', 0, wordCount: 1234, url: 'https://source.example/books/book-1/chapter-1'),
        _chapter('chapter-2', '第二章', 1, url: 'https://source.example/books/book-1/chapter-2'),
      ],
    );
  }

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    requestedContentChapterIds.add(chapterId);
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例数据源',
      contentKind: PluginContentKind.novel,
      chapterId: chapterId,
      title: null,
      updatedAt: null,
      text: '第一段。',
      pages: const <PluginMangaPage>[],
    );
  }

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async {
    requestedDetailCount += 1;
    return PluginContentDetail(
      pluginId: pluginId,
      sourceName: '示例数据源',
      summary: PluginContentSummary(
        id: id,
        title: '测试书',
        contentKind: PluginContentKind.novel,
        author: '测试作者',
        url: Uri.parse('https://source.example/books/book-1'),
        coverUrl: Uri.parse('https://cdn.example.com/book.jpg'),
        description: '测试简介',
        language: 'zh-CN',
        status: PluginContentStatus.ongoing,
        access: PluginAccessKind.free,
        wordCount: 123456,
        chapterCount: 2,
        publishedAt: null,
        updatedAt: null,
        latestChapter: PluginLatestChapter(
          id: 'chapter-2',
          title: '第二章',
          url: Uri.parse('https://source.example/books/book-1/chapter-2'),
          updatedAt: null,
        ),
        categories: const <String>['玄幻'],
        tags: const <String>[],
        attributes: const <PluginContentAttribute>[],
      ),
      aliases: const <String>[],
      catalogUrl: null,
    );
  }

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) => throw UnsupportedError('Not used by reader launch.');

  @override
  Future<List<PluginSourceDescriptor>> listSources() => throw UnsupportedError('Not used by reader launch.');

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnsupportedError('Not used by reader launch.');

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      throw UnsupportedError('Not used by reader launch.');
}

PluginChapterSummary _chapter(String id, String title, int order, {int? wordCount, String? url}) => PluginChapterSummary(
  id: id,
  title: title,
  order: order,
  url: url == null ? null : Uri.parse(url),
  volumeTitle: null,
  wordCount: wordCount,
  updatedAt: null,
  isLocked: false,
  attributes: const <PluginContentAttribute>[],
);
