/// 应用级数据源小说阅读组合回归测试。
///
/// 职责：
/// - 验证生产 bootstrap 注入的保存与阅读适配器共享同一预取任务。
/// - 验证发现阅读和书架阅读共用正文、进度、书签与全局小说设置。
/// - 从多级分类搜索并阅读未入架小说，验证共用偏好及返回时逐层恢复。
/// - 只替换 typed Source gateway，不启动真实 Runtime、窗口或平台设备。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/app/app_content_library_source_prefetcher_coordinator.dart';
import 'package:mg_read/app/app_settings_lifecycle.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/app/bootstrap.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/features/library/application/library_book_remover.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/presentation/reader_entry_transition.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

import '../core/settings/settings_testkit.dart';
import 'mg_read_app_test_support.dart';

void main() {
  testWidgets('search opens an unshelved novel with shared preferences and adding it keeps the reader open', (tester) async {
    late Directory root;
    late ContentLibrary library;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('mg-read-menu-shelf-');
      library = await ContentLibrary.open(dataRoot: root);
    });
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
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    addTearDown(settings.close);
    await settings.initialize();
    await settings.set(AppSettingKeys.readerPreferences, {'fontSize': 26, 'theme': 'night'});
    await settings.flush();

    final gateway = _GatedSourceContentGateway()
      ..releaseCatalog()
      ..releaseContent();
    final launcher = DeferredLibraryReaderLauncher(
      () async => library,
      gateway,
      AppContentLibrarySourcePrefetcherCoordinator(diagnostics),
      settings,
    );
    final app = testMgReadApp(settings, sourceGateway: gateway) as ProviderScope;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...app.overrides,
          libraryReaderLauncherProvider.overrideWithValue(launcher),
          discoveryBookshelfSaverProvider.overrideWithValue(ContentLibraryDiscoveryBookshelfSaver(library)),
        ],
        child: app.child,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('app-nav-discover')));
    await tester.pumpAndSettle();
    for (final title in ['书库', '排行榜']) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('discovery-search-action')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('source-search-query')), '共享预取');
    await tester.tap(find.byKey(const Key('source-search-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_detail.summary.title).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('source-detail-start-reading')));

    // File and database completions run outside the widget test clock.
    Future<void> pumpUntil(Finder target) async {
      for (var i = 0; i < 200 && target.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      }
      expect(target, findsOneWidget);
      await tester.pumpAndSettle();
    }

    await pumpUntil(find.byType(ReaderEntryTransition));

    final request = tester.widget<ReaderEntryTransition>(find.byType(ReaderEntryTransition)).request as NovelReaderLaunchRequest;
    final preferences = await request.stateStore.loadPreferences();
    expect(preferences?.fontSize, 26);
    expect(preferences?.theme.name, 'night');
    await tester.tapAt(tester.getCenter(find.byType(TextReaderView)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-toolbar-night-theme')));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.readerPreferences)['theme'], 'day');
    expect(settings.get(AppSettingKeys.readerPreferences)['fontSize'], 26);
    await tester.runAsync(() async => expect((await library.listLibrary(const LibraryQuery())).items, isEmpty));
    await tester.tap(find.text('加入书架'));
    await pumpUntil(find.text('已加入书架'));
    expect(tester.widget<ReaderEntryTransition>(find.byType(ReaderEntryTransition)).request, same(request));
    await tester.runAsync(() async => expect((await library.listLibrary(const LibraryQuery())).items.single.id.value, request.bookId));
    expect(gateway.contentCalls, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source-detail-start-reading')), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-detail-back')));
    await tester.pumpAndSettle();
    expect(find.text(_detail.summary.title), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('source-search-query')), matching: find.text('共享预取')), findsOneWidget);
    final back = find.byKey(const Key('search-back'));
    final queuedBack = tester.widget<AppSecondaryPageIconButton>(back).onPressed;
    await tester.tap(back);
    queuedBack();
    await tester.pumpAndSettle();
    expect(find.text('本周榜单'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('排行榜'), findsOneWidget);
    await tester.tap(find.byKey(const Key('runtime-discovery-back')));
    await tester.pumpAndSettle();
    expect(find.text('书库'), findsOneWidget);
  });

  test('a long discovery session resumes without re-downloading when added, removed and added again', () async {
    final gateway = _GatedSourceContentGateway()..releaseContent();
    final (library, container) = await _composition(gateway);
    final launcher = container.read(libraryReaderLauncherProvider);
    final saver = container.read(discoveryBookshelfSaverProvider);
    final catalog = PluginChaptersResult(
      pluginId: _source.id,
      sourceName: _source.displayName,
      items: List.generate(
        205,
        (i) => PluginChapterSummary(
          id: 'c$i',
          title: '第${i + 1}章',
          order: i,
          url: null,
          volumeTitle: null,
          wordCount: 4,
          updatedAt: null,
          isLocked: false,
          attributes: const [],
        ),
      ),
    );
    Future<NovelReaderLaunchRequest> open({String? chapterId}) async {
      return await (launcher as SourceReaderLauncher).launchSource(
            book: sourceBookRequest(_source, _detail),
            catalog: catalog,
            entry: SourceReaderEntry(
              chapterId: chapterId,
              coverBytes: const [1, 2, 3],
              onAddToBookshelf: (_) => saver.save(source: _source, detail: _detail, catalog: catalog),
            ),
          )
          as NovelReaderLaunchRequest;
    }

    final first = await open();
    final id = first.bookId;
    expect(first.entryCoverBytes, [1, 2, 3]);
    expect(first.seed!.initialChapter.id, 'c0');
    final data = first.dataSource;
    final page1 = await data.loadChapterCatalog(id);
    final page2 = await data.loadChapterCatalog(id, cursor: page1.nextCursor);
    final page3 = await data.loadChapterCatalog(id, cursor: page2.nextCursor);
    expect([page1.items.length, page2.items.length, page3.items.length], [100, 100, 5]);
    for (var index = 1; index < 205; index++) {
      final chapter = await data.loadChapterContent(id, 'c$index');
      expect(chapter.chapterId, 'c$index');
    }
    const progress = ReaderProgress(
      chapterId: 'c204',
      chapterIndex: 204,
      paragraphId: 'c204:paragraph:0',
      characterOffset: 2,
      chapterFraction: .5,
      bookFraction: .998,
    );
    await first.stateStore.saveProgress(id, progress);
    await first.stateStore.addBookmark(
      ReaderBookmark(
        id: 'saved',
        bookId: id,
        chapterId: 'c150',
        paragraphId: 'c150:paragraph:0',
        characterOffset: 1,
        chapterTitle: '第151章',
        excerpt: '正文',
        createdAt: DateTime.utc(2026),
      ),
    );
    expect((await library.listLibrary(const LibraryQuery())).items, isEmpty);
    final resumed = await open();
    expect(resumed.bookId, id);
    expect(resumed.seed!.initialChapter.id, 'c204');
    expect(await resumed.stateStore.loadProgress(id), progress);
    final selected = await open(chapterId: 'c0');
    expect(selected.seed!.initialChapter.id, 'c0');
    expect((await selected.stateStore.loadProgress(id))!.chapterIndex, 0);
    expect((await library.loadProgress(LibraryItemId(id)) as LibraryReadingProgress).chapterId, 'c204');
    await resumed.extensions.onAddToBookshelf!(id);
    expect((await library.listLibrary(const LibraryQuery())).items.single.id.value, id);
    final shelf = await launcher.launch(id) as NovelReaderLaunchRequest;
    expect(shelf.extensions.onAddToBookshelf, isNull);
    expect((await open()).extensions.onAddToBookshelf, isNull);
    expect(await shelf.stateStore.loadProgress(id), progress);
    expect((await shelf.stateStore.loadBookmarks(id)).single.chapterId, 'c150');
    final states = await shelf.extensions.chapterStateCapability!.loadChapterStates(id, [for (final chapter in catalog.items) chapter.id]);
    expect(states, hasLength(205));
    expect(states.values.every((state) => state.hasBeenRead && state.availability == ReaderChapterAvailability.downloaded), isTrue);
    expect((await shelf.dataSource.loadChapterContent(id, 'c3')).paragraphs.single.text, '测试正文');
    await container.read(libraryBookRemoverProvider)!.removeBook(id);
    expect(
      container
          .read(bookshelfMembershipProvider)
          .contains(pluginId: _source.id, title: _detail.summary.title, remoteContentId: _detail.summary.id),
      isFalse,
    );
    final removed = await open();
    expect(removed.bookId, id);
    await removed.extensions.onAddToBookshelf!(id);
    expect((await library.listLibrary(const LibraryQuery())).items.single.id.value, id);
    expect(gateway.catalogCalls, 0);
    expect(gateway.contentCalls, 205);
  });

  test('save reuses the loaded catalog and immediate reader launch joins the first-content task', () async {
    final gateway = _GatedSourceContentGateway();
    final (library, container) = await _composition(gateway);
    final saver = container.read(discoveryBookshelfSaverProvider);
    await saver.save(source: _source, detail: _detail, catalog: _catalog);
    await gateway.contentRequested.future;
    final item = (await library.listLibrary(const LibraryQuery())).items.single;

    final launch = container.read(libraryReaderLauncherProvider).launch(item.id.value);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final catalogCallsWhileFirstRequestWasBlocked = gateway.catalogCalls;

    gateway.releaseContent();
    final request = await launch;
    await Future<void>.delayed(Duration.zero);

    expect(request, isA<NovelReaderLaunchRequest>());
    expect(catalogCallsWhileFirstRequestWasBlocked, 0);
    expect(gateway.catalogCalls, 0);
    expect(gateway.contentCalls, 1);
  });
}

Future<(ContentLibrary, ProviderContainer)> _composition(_GatedSourceContentGateway gateway) async {
  final root = await Directory.systemTemp.createTemp('mg-read-app-prefetch-composition-');
  final library = await ContentLibrary.open(dataRoot: root);
  final diagnostics = DiagnosticsManager(
    sink: const NoopDiagnosticEventSink(),
    registry: AppDiagnosticEvents.registry,
    source: DiagnosticSource.app,
  );
  final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
  late ProviderScope scope;

  await bootstrapMgReadApp(
    settingsManager: settings,
    diagnosticsManager: diagnostics,
    diagnosticsServiceFactory: null,
    contentLibrary: library,
    contentLibraryFactory: null,
    appPersistenceFactory: null,
    appRunner: (app) => scope = app as ProviderScope,
    child: const SizedBox.shrink(),
  );

  final host = scope.child as AppSettingsLifecycleHost;
  final container = ProviderContainer(overrides: [...scope.overrides, sourceContentGatewayProvider.overrideWithValue(gateway)]);
  addTearDown(() async {
    container.dispose();
    await host.manager.close();
    await host.closeContentLibrary?.call();
    host.disposeDiagnosticsBoundary?.call();
    host.disposeFatalErrorReporter?.call();
    await host.diagnostics?.close();
    if (await root.exists()) await root.delete(recursive: true);
  });

  return (library, container);
}

final PluginSourceDescriptor _source = PluginSourceDescriptor(
  id: 'org.example.shared-prefetch',
  displayName: '共享预取测试源',
  pluginVersion: '1.0.0',
  contentKinds: const <PluginContentKind>[PluginContentKind.novel],
);

final PluginContentDetail _detail = PluginContentDetail(
  pluginId: _source.id,
  sourceName: _source.displayName,
  aliases: const <String>[],
  catalogUrl: null,
  summary: PluginContentSummary(
    id: 'book-shared-prefetch',
    title: '共享预取测试书',
    contentKind: PluginContentKind.novel,
    author: null,
    url: null,
    coverUrl: null,
    description: null,
    language: 'zh-CN',
    status: PluginContentStatus.ongoing,
    access: PluginAccessKind.free,
    wordCount: 4,
    chapterCount: 1,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: const <String>[],
    tags: const <String>[],
    attributes: const <PluginContentAttribute>[],
  ),
);

final PluginChaptersResult _catalog = PluginChaptersResult(
  pluginId: _source.id,
  sourceName: _source.displayName,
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
      attributes: const <PluginContentAttribute>[],
    ),
  ],
);

final class _GatedSourceContentGateway implements SourceContentGateway {
  final Completer<void> catalogRequested = Completer<void>();
  final Completer<void> contentRequested = Completer<void>();
  final Completer<void> _catalogRelease = Completer<void>();
  final Completer<void> _contentRelease = Completer<void>();
  int catalogCalls = 0;
  int contentCalls = 0;

  void releaseCatalog() {
    if (!_catalogRelease.isCompleted) _catalogRelease.complete();
  }

  void releaseContent() {
    if (!_contentRelease.isCompleted) _contentRelease.complete();
  }

  @override
  Future<List<PluginSourceDescriptor>> listSources() async => [_source];

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) async {
    final next = target == null ? '书库' : '排行榜';
    return PluginDiscoveryDocumentResult(
      pluginId: pluginId,
      sourceName: _source.displayName,
      document: PluginDiscoveryDocument(
        components: [
          if (target == '排行榜')
            const PluginDiscoveryTextComponent(id: 'rankings', text: '本周榜单')
          else
            PluginDiscoveryCategoryCollectionComponent(
              id: 'categories',
              layout: PluginDiscoveryCategoryLayout.list,
              categories: [PluginDiscoveryCategory(id: next, title: next, target: next, count: null, url: null)],
            ),
        ],
      ),
    );
  }

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) async =>
      PluginSearchSuggestionsResult(pluginId: pluginId, sourceName: _source.displayName, items: const [], nextCursor: null);

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) async =>
      PluginSearchResult(pluginId: pluginId, sourceName: _source.displayName, items: [_detail.summary], nextCursor: null, totalCount: 1);

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async => _detail;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    if (!catalogRequested.isCompleted) catalogRequested.complete();
    await _catalogRelease.future;
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: _source.displayName,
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
  }

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    contentCalls += 1;
    if (!contentRequested.isCompleted) contentRequested.complete();
    await _contentRelease.future;
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: _source.displayName,
      contentKind: PluginContentKind.novel,
      chapterId: chapterId,
      title: '第一章',
      updatedAt: null,
      text: '测试正文',
      pages: const <PluginMangaPage>[],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
