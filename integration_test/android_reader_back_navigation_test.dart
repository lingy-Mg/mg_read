/// Android reader round trips with the production router, persistence and UI.
/// Only the source catalog, book content and local image endpoint are fixtures.
/// Build with an isolated MGREAD_APPLICATION_ID_SUFFIX and verify the APK before drive.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/app/bootstrap.dart';
import 'package:mg_read/app/mg_read_app.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/local_import/application/local_import_controller.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/presentation/reader_entry_transition.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android discovery and search retain every parent after reading novels and comics', (tester) async {
    expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), anyOf('readerbackqa', 'integrationqa'));
    final steps = <String>[];
    final frames = <String, String>{};
    binding.reportData = {'steps': steps, 'frames': frames};
    final capture = GlobalKey();
    void record(String step) {
      steps.add(step);
      debugPrint('READER_QA $step');
    }

    Future<void> screenshot(String name) async {
      final boundary = capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        frames[name] = base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      } finally {
        image.dispose();
      }
    }

    final png = await _pageImage();
    final images = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    images.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(png);
      await request.response.close();
    });
    addTearDown(() => images.close(force: true));
    final gateway = _Books(images.port);
    late ProviderScope scope;
    await bootstrapMgReadApp(
      // Always start with a cold, app-private library, including on reruns.
      dataRootResolver: () => Directory.systemTemp.createTemp('reader-back-'),
      televisionDetector: () async => false,
      appRunner: (widget) => scope = widget as ProviderScope,
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: capture,
        child: ProviderScope(overrides: [...scope.overrides, sourceContentGatewayProvider.overrideWithValue(gateway)], child: scope.child),
      ),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
    final container = ProviderScope.containerOf(tester.element(find.byType(MgReadApp)));
    final settings = container.read(appSettingsProvider);
    await settings.set(AppSettingKeys.tvMode, false);
    await settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, false);
    await settings.set(AppSettingKeys.readerPreferences, {'fontSize': 26, 'theme': 'night'});
    await settings.set(AppSettingKeys.comicReaderPreferences, {'contentWidthFraction': .65, 'brightness': .75});
    await settings.flush();
    final library = await container.read(localContentLibraryProvider)();
    Finder key(String name) => find.byKey(ValueKey(name));
    bool visible(Finder f) => f.evaluate().isNotEmpty;
    Future<void> waitFor(String step, bool Function() ready) async {
      final clock = Stopwatch()..start();
      while (!ready()) {
        if (clock.elapsed > const Duration(seconds: 15)) {
          await screenshot('failure');
          fail(
            'Timeout: $step. Last step: ${steps.lastOrNull}. Visible: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).take(18).toList()}',
          );
        }
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    Future<void> settle() async {
      await tester.pumpAndSettle(const Duration(milliseconds: 80), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 15));
      expect(tester.takeException(), isNull);
    }

    Future<void> tap(Finder f) async {
      await waitFor('tap $f', () => visible(f.hitTestable()));
      await tester.tap(f.hitTestable().first);
      await settle();
    }

    Future<void> back() async {
      await binding.handlePopRoute();
      await settle();
    }

    double offset(Finder item) => Scrollable.of(tester.element(item)).position.pixels;

    Future<double> reveal(Finder item) async {
      await Scrollable.ensureVisible(tester.element(item), alignment: .5);
      await settle();
      expect(offset(item), greaterThan(0));
      return offset(item);
    }

    Future<void> layer(int depth) async {
      final marker = depth == 3 ? key('runtime-discovery-item-novel') : find.text(_labels[depth]);
      await waitFor('discovery $depth', () => visible(marker));
      await settle();
      final state = container.read(discoveryPageControllerProvider);
      expect(state.navigationDepth, depth);
      expect(state.target, depth == 0 ? null : '$depth');
      expect(visible(marker), isTrue);
      expect(visible(key('source-detail-start-reading')), isFalse);
      expect(visible(key('source-search-query')), isFalse);
      record('category $depth');
    }

    await settle();
    await tap(key('app-nav-discover'));
    await layer(0);
    final seenIds = <String>{};
    for (final search in [false, true]) {
      for (final comic in [false, true]) {
        final kind = comic ? 'manga' : 'novel';
        final run = '${search ? "search" : "discover"}-$kind';
        record('start $run');
        final category = find.text(_labels[2]);
        late double categoryOffset;
        for (var depth = 0; depth < 3; depth++) {
          if (depth == 2) {
            categoryOffset = await reveal(category);
            if (!comic && !search) {
              await tester.tap(category);
              await waitFor('pending category', () => gateway.loadingCategory);
              await tester.pump(const Duration(milliseconds: 400));
              await binding.handlePopRoute();
              gateway.categoryReady.complete();
              await settle();
              await layer(2);
              expect(offset(category), closeTo(categoryOffset, .5));
              record('late category did not replace its scrolled parent');
            }
          }
          await tap(find.text(_labels[depth]));
          await layer(depth + 1);
        }
        final entry = key('runtime-discovery-item-$kind');
        final origin = tester.getTopLeft(entry);
        final id = search ? 'search-$kind' : kind;
        final title = _title(id);
        final query = comic ? '漫画' : '小说';
        late double resultOffset;
        if (search) {
          await tap(key('discovery-search-action'));
          await tester.enterText(key('source-search-query'), query);
          await tap(key('source-search-submit'));
          await waitFor('result $title', () => visible(find.text(title)));
          await settle();
          resultOffset = await reveal(find.text(title));
          await tap(find.text(title));
        } else {
          await tap(entry);
        }
        final start = key('source-detail-start-reading');
        await waitFor('detail $title', () => visible(start.hitTestable()));
        expect(find.text(title), findsWidgets);
        if (!search) {
          final pending = gateway.waitForContent[id] = Completer<void>();
          await tester.tap(start);
          await waitFor('loading $id', () => gateway.loadingBook == id && visible(key('reader-entry-back')));
          await tester.pump(const Duration(milliseconds: 400));
          await binding.handlePopRoute();
          await waitFor('cancel $id', () => visible(start.hitTestable()));
          pending.complete();
          await tester.pump(const Duration(milliseconds: 550));
          await settle();
          expect(find.byType(ReaderEntryTransition), findsNothing);
          expect(find.text(title), findsWidgets);
          expect(start, findsOneWidget);
          record('$run back while loading stayed on detail after delayed content');
        }
        await tap(start);
        final surface = key(comic ? 'comic-reader-content-surface' : 'reader-content-surface');
        await waitFor(
          'first content $run',
          () =>
              visible(surface) &&
              !visible(key('reader-entry-back')) &&
              (comic
                  ? find
                        .descendant(of: find.byType(ComicReaderView), matching: find.byType(RawImage))
                        .evaluate()
                        .any((element) => (element.widget as RawImage).image != null)
                  : visible(find.textContaining('山间小路', findRichText: true))),
        );
        await settle();
        final request = tester.widget<ReaderEntryTransition>(find.byType(ReaderEntryTransition)).request;
        expect(seenIds.add(request.bookId), isTrue);
        if (comic) {
          final prefs = await (request as ComicReaderLaunchRequest).stateStore.loadPreferences();
          expect(prefs?.contentWidthFraction, .65);
          expect(prefs?.brightness, .75);
        } else {
          final prefs = await (request as NovelReaderLaunchRequest).stateStore.loadPreferences();
          expect(prefs?.fontSize, 26);
          expect(prefs?.theme.name, 'night');
        }
        expect((await library.loadShelfProjection()).any((book) => book.itemId.value == request.bookId), isFalse);
        record('$run content visible, shared preferences, off shelf');
        await screenshot(run);
        await tap(surface);
        final toolbarBack = key(comic ? 'comic-reader-back-action' : 'reader-back-action');
        await tap(key(comic ? 'comic-reader-settings' : 'reader-toolbar-settings'));
        await waitFor('open settings', () => visible(find.byType(BottomSheet)));
        await settle();
        if (comic) {
          await tap(key('comic-settings-turns'));
          await back();
          expect(key('comic-settings-turns'), findsOneWidget);
        }
        await back();
        expect(visible(find.byType(BottomSheet)), isFalse);
        expect(visible(surface), isTrue);
        expect(visible(toolbarBack), isTrue);
        record('$run settings back to reader');
        if (search) {
          await tap(toolbarBack);
        } else {
          await back();
        }
        await waitFor('exit $run', () => visible(start.hitTestable()) && !visible(find.byType(ReaderEntryTransition)));
        await tester.pump(const Duration(milliseconds: 450));
        await settle();
        expect(find.text(title), findsWidgets);
        expect(start, findsOneWidget);
        expect((await library.loadShelfProjection()).any((book) => book.itemId.value == request.bookId), isFalse);
        record('$run returned to original detail');
        await screenshot('$run-detail');
        if (search) {
          await back();
          final result = find.text(title);
          expect(result, findsOneWidget);
          expect(offset(result), closeTo(resultOffset, .5));
          await screenshot('$run-results');
          Scrollable.of(tester.element(result)).position.jumpTo(0);
          await settle();
          expect(find.descendant(of: key('source-search-query'), matching: find.text(query)), findsOneWidget);
          record('$run retained query and result at $resultOffset');
          await tap(key('search-back'));
        } else {
          await tap(key('source-detail-back'));
        }
        await layer(3);
        expect(tester.getTopLeft(entry), origin);
        await back();
        await layer(2);
        expect(offset(category), closeTo(categoryOffset, .5));
        record('$run retained parent scroll at $categoryOffset');
        // On mobile the category header scrolls with the list. Leave the
        // restored offset untouched and back out with the platform action.
        await back();
        await layer(1);
        if (search) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle();
        } else {
          await tap(key('runtime-discovery-back'));
        }
        await layer(0);
        record('passed $run');
      }
    }
    expect(seenIds, hasLength(4));
  });
}

const _labels = ['书库', '排行榜', '本周精选'];
final _source = PluginSourceDescriptor(
  id: 'org.example.reader-back',
  displayName: '回退测试书库',
  pluginVersion: '1.0.0',
  contentKinds: const [PluginContentKind.novel, PluginContentKind.manga],
);
bool _comic(String id) => id.endsWith('manga');
String _title(String id) =>
    id.startsWith('row-') ? '书目 ${id.substring(4)}' : '${id.startsWith("search") ? "远山" : "星河"}${_comic(id) ? "漫画" : "小说"}';
PluginContentSummary _summary(String id) => PluginContentSummary(
  id: id,
  title: _title(id),
  contentKind: _comic(id) ? PluginContentKind.manga : PluginContentKind.novel,
  author: null,
  url: null,
  coverUrl: null,
  description: null,
  language: 'zh-CN',
  status: PluginContentStatus.ongoing,
  access: PluginAccessKind.free,
  wordCount: null,
  chapterCount: 1,
  publishedAt: null,
  updatedAt: null,
  latestChapter: null,
  categories: const [],
  tags: const [],
  attributes: const [],
);

final class _Books implements SourceContentGateway {
  _Books(this.port);
  final int port;
  final categoryReady = Completer<void>();
  bool loadingCategory = false;
  String? loadingBook;
  final waitForContent = <String, Completer<void>>{};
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
    final depth = int.parse(target ?? '0');
    if (depth == 3) {
      loadingCategory = true;
      await categoryReady.future;
    }
    return PluginDiscoveryDocumentResult(
      pluginId: pluginId,
      sourceName: _source.displayName,
      document: PluginDiscoveryDocument(
        components: [
          if (depth < 3)
            PluginDiscoveryCategoryCollectionComponent(
              id: 'pages',
              layout: PluginDiscoveryCategoryLayout.list,
              categories: [
                if (depth == 2)
                  for (var i = 0; i < 24; i++) PluginDiscoveryCategory(id: 'row-$i', title: '分类 $i', target: '3', count: null, url: null),
                PluginDiscoveryCategory(id: '$depth', title: _labels[depth], target: '${depth + 1}', count: null, url: null),
              ],
            )
          else
            PluginDiscoveryContentCollectionComponent(
              id: 'books',
              layout: PluginDiscoveryContentLayout.list,
              items: [
                for (final id in ['novel', 'manga'])
                  PluginDiscoveryContentItem(content: _summary(id), rank: null, metric: null, recommendation: null),
              ],
              continuation: null,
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
      PluginSearchResult(
        pluginId: pluginId,
        sourceName: _source.displayName,
        items: [for (var i = 0; i < 7; i++) _summary('row-$i'), _summary(query == '漫画' ? 'search-manga' : 'search-novel')],
        nextCursor: null,
        totalCount: 8,
      );
  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async =>
      PluginContentDetail(pluginId: pluginId, sourceName: _source.displayName, aliases: const [], catalogUrl: null, summary: _summary(id));
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: _source.displayName,
    items: [
      PluginChapterSummary(
        id: 'chapter-1',
        title: '第一章',
        order: 0,
        url: null,
        volumeTitle: null,
        wordCount: null,
        updatedAt: null,
        isLocked: false,
        attributes: const [],
      ),
    ],
  );
  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    loadingBook = id;
    await waitForContent[id]?.future;
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: _source.displayName,
      contentKind: _summary(id).contentKind,
      chapterId: chapterId,
      title: '第一章',
      updatedAt: null,
      text: _comic(id) ? null : '山间小路绕过石桥，穿过一片松林。\n清晨，远处的山峰渐渐亮了起来。',
      pages: [
        if (_comic(id))
          PluginMangaPage(
            id: 'image-1',
            index: 0,
            url: Uri.parse('http://127.0.0.1:$port/$id.png'),
            mimeType: 'image/png',
            width: 400,
            height: 760,
            resourcePolicy: PluginMangaPageResourcePolicy.durable,
            expiresAt: null,
          ),
      ],
    );
  }
}

Future<List<int>> _pageImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xff20344a), BlendMode.src);
  final paint = Paint();
  for (var i = 0; i < 2; i++) {
    canvas.drawRect(Rect.fromLTWH(12, 12, 376, 364), paint..color = i == 0 ? const Color(0xff87c2db) : const Color(0xffffc586));
    canvas.drawCircle(Offset(284, 104 + i * 47), 48, paint..color = const Color(0xffffefca));
    canvas.drawPath(
      Path()
        ..moveTo(12, 314)
        ..lineTo(139, 160)
        ..lineTo(320, 339)
        ..lineTo(388, 253)
        ..lineTo(388, 376)
        ..lineTo(12, 376)
        ..close(),
      paint..color = const Color(0xff395e68),
    );
    canvas.translate(0, 372);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(400, 760);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}
