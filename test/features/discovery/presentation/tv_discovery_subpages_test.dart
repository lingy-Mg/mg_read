/// TV 搜索到详情、来源版本与长简介的遥控回归；固定本地网关，不访问网络或正式数据。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/discovery/application/batch_search.dart';
import 'package:mg_read/features/discovery/application/discovery_page_state.dart';
import 'package:mg_read/features/discovery/application/search_history_store.dart';
import 'package:mg_read/features/discovery/application/search_page_state.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/search_page.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_variant_picker.dart';
import 'package:mg_read/features/discovery/presentation/source_picker_sheet.dart';
import 'package:mg_read/features/discovery/presentation/tv_discovery_sources_page.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_book_cover.dart';
import 'package:mg_read/features/discovery/presentation/widgets/search_page_sections.dart';
import 'package:mg_read/features/discovery/presentation/widgets/tv_discovery_workspace.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import '../../../support/tv_media_test_fixture.dart';

void main() {
  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  for (final size in [const Size(1280, 720), const Size(640, 360)]) {
    testWidgets('TV search opens detail and restores its result focus at $size', (tester) async {
      // Keep layout constraints and the view used by MediaQuery in sync.
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      addTearDown(tester.view.reset);
      final history = _History();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sourceContentGatewayProvider.overrideWithValue(_Gateway()), searchHistoryStoreProvider.overrideWithValue(history)],
          child: _app(
            SearchPage(onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) async {}),
            viewport: size,
            scale: size.width == 640 ? 1.6 : 1,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _activate(tester, find.byKey(const ValueKey('tv-search-history-电影')));
      expect(history.values.first, '电影');
      expect(find.byKey(const Key('source-search-results')), findsOneWidget);
      if (size.width == 1280) await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_search_results_dark.png'));
      final card = find.byKey(const ValueKey('search-result-show-0'));
      await tester.ensureVisible(card);
      await _focus(tester, card);
      final focus = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tv-detail-catalog-scroll')), findsOneWidget);
      if (size.width == 1280) await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/tv_content_detail_dark.png'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(card.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('narrow TV source header keeps both actions reachable with large text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final actions = <String>[];
    await tester.pumpWidget(
      _app(
        TvDiscoverySourcesPage(
          state: DiscoveryPageState.noSources(),
          onSelected: (_) {},
          onDestinationRequested: (_) {},
          onRefresh: () {},
          onManage: () => actions.add('manage'),
          onSearch: () => actions.add('search'),
        ),
        scale: 1.6,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('discovery-search-action')), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(actions, ['manage', 'search']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV picker keeps focus on rotation and scrolls sources independently by touch in a narrow window', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 540);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const Scaffold()));
    final result = showDiscoverySourcePicker(
      tester.element(find.byType(Scaffold)),
      sources: [
        for (var i = 0; i < 10; i++) PluginSourceDescriptor(id: 's$i', displayName: '来源$i', contentKinds: const [PluginContentKind.audio]),
      ],
      selectedSourceId: 's0',
    );
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('discovery-source-picker-s0'));
    await _focus(tester, first);
    final focus = FocusManager.instance.primaryFocus;
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(focus));
    final filter = find.byKey(const Key('discovery-source-picker-search-toggle'));
    final filterRect = tester.getRect(filter);
    final list = find.byKey(const Key('tv-source-picker-scroll'));
    expect(tester.getRect(list).top, greaterThan(filterRect.bottom));
    expect(find.byKey(const ValueKey('discovery-source-picker-pin-s0')).hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('discovery-source-picker-actions-s0')).hitTestable(), findsOneWidget);
    final third = find.byKey(const ValueKey('discovery-source-picker-s2'));
    final before = tester.getTopLeft(third);
    await tester.drag(list, const Offset(0, -140));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(third).dy, lessThan(before.dy));
    expect(tester.getRect(filter), filterRect);
    expect(third.hitTestable(), findsOneWidget);
    await tester.tap(third, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(await result, isA<DiscoverySourceSelected>().having((s) => s.sourceId, 'source', 's2'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV search key returns to the query without clearing or submitting it', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sourceContentGatewayProvider.overrideWithValue(_Gateway()), searchHistoryStoreProvider.overrideWithValue(_History())],
        child: _app(const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('source-search-query'));
    final editor = find.descendant(of: field, matching: find.byType(EditableText));
    await tester.enterText(field, '未提交');
    await _focus(tester, find.byKey(const Key('source-search-submit')));
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.browserSearch);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    expect(tester.widget<EditableText>(editor).controller.text, '未提交');
    expect(find.byKey(const Key('source-search-results')), findsNothing);
  });

  testWidgets('wide TV search preserves both poster and album shapes and opens the clicked result', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    final hits = [
      SourceSearchHit(source: _source, content: _content(0), sourceIndex: 0, sourceRank: 0),
      SourceSearchHit(
        source: _source,
        content: _content(1, kind: PluginContentKind.audio),
        sourceIndex: 0,
        sourceRank: 1,
      ),
    ];
    final result = AggregatedSearchResult(
      query: '故事',
      items: [
        for (final hit in hits) AggregatedSearchItem(key: hit.content.id, primary: hit, variants: [hit], score: 1),
      ],
      sourceStates: [
        BatchSearchSourceState(source: _source, status: BatchSearchSourceStatus.success, hits: hits, nextCursor: null, totalCount: 2),
      ],
    );
    String? opened;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: TvDiscoveryWorkspace(
            sidebar: const SizedBox.shrink(),
            child: SearchResultsSection(
              result: result,
              status: SearchPageStatus.loaded,
              query: result.query,
              error: null,
              sortOrder: SearchResultSortOrder.relevance,
              onSortOrderChanged: (_) {},
              onContentPressed: (item) => opened = item.primary.content.id,
              onRetry: () {},
              onLoadMore: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder card(int index) => find.byKey(ValueKey('search-result-show-$index'));
    Size cover(int index) => tester.getSize(find.descendant(of: card(index), matching: find.byType(DiscoveryBookCover)));
    expect(cover(0).height / cover(0).width, closeTo(AppSpacing.discoveryCoverAspectRatio, .01));
    expect(cover(1).aspectRatio, closeTo(1, .01));
    await tester.tap(card(1), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(opened, hits[1].content.id);
  });

  testWidgets('TV result sort, partial retry and paging use their existing callbacks', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var retries = 0;
    var pages = 0;
    SearchResultSortOrder? sorted;
    final hit = SourceSearchHit(source: _source, content: _content(0), sourceIndex: 0, sourceRank: 0);
    final result = AggregatedSearchResult(
      query: '电影',
      items: [
        AggregatedSearchItem(key: 'show', primary: hit, variants: [hit], score: 1),
      ],
      sourceStates: [
        BatchSearchSourceState(source: _source, status: BatchSearchSourceStatus.success, hits: [hit], nextCursor: 'next', totalCount: 10),
        BatchSearchSourceState(
          source: _otherSource,
          status: BatchSearchSourceStatus.failure,
          hits: const [],
          nextCursor: null,
          totalCount: null,
        ),
      ],
    );
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: SearchResultsSection(
              result: result,
              status: SearchPageStatus.loaded,
              query: '电影',
              error: null,
              sortOrder: SearchResultSortOrder.relevance,
              onSortOrderChanged: (value) => sorted = value,
              onContentPressed: (_) {},
              onRetry: () => retries++,
              onLoadMore: () => pages++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _activate(tester, find.byKey(const Key('search-result-sort')));
    await _activate(tester, find.widgetWithText(TvFocusable, '文字排序'));
    expect(sorted, SearchResultSortOrder.title);
    await _activate(tester, find.byKey(const Key('tv-search-retry')));
    expect(retries, 1);
    final more = find.byKey(const Key('search-load-more'));
    await tester.ensureVisible(more);
    await _activate(tester, more);
    expect(pages, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV full description scrolls to the end and closes back to its launcher', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: TvFocusable(
              autofocus: true,
              onPressed: () =>
                  showTvDiscoveryText(context, title: '完整简介', text: List.generate(40, (i) => '第 $i 段完整介绍，保留所有来源文字。').join('\n')),
              child: const Text('展开简介'),
            ),
          ),
        ),
        scale: 1.6,
      ),
    );
    await tester.pumpAndSettle();
    final before = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('关闭').hitTestable(), findsOneWidget);
    final scroll = tester.widget<SingleChildScrollView>(find.byKey(const Key('tv-discovery-reading-scroll'))).controller!;
    final close = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    expect(scroll.offset, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    expect(scroll.offset, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    expect(scroll.offset, scroll.position.maxScrollExtent);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    expect(scroll.offset, 0);
    expect(FocusManager.instance.primaryFocus, same(close));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(scroll.offset, scroll.position.maxScrollExtent);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(TvDiscoveryDialog), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(before));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV variant picker cancels current source and switches an alternative only on OK', (tester) async {
    SourceSearchHit? selected;
    final variants = [
      for (final source in [_source, _otherSource]) SourceSearchHit(source: source, content: _content(0), sourceIndex: 0, sourceRank: 0),
    ];
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: TvFocusable(
              autofocus: true,
              onPressed: () => showSourceContentVariantPicker(
                context,
                variants: variants,
                selectedPluginId: _source.id,
                selectedContentId: 'show-0',
                onSelected: (value) async => selected = value,
              ),
              child: const Text('切换来源'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected?.pluginId, _otherSource.id);
  });

  testWidgets('TV audio detail uses the wide screen and keeps long episode names readable', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1752, 1068);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final detail = PluginContentDetail(
      pluginId: _source.id,
      sourceName: '声音剧场',
      summary: _content(0, kind: PluginContentKind.audio, title: '民间故事与城市传说｜深夜广播故事精选'),
      aliases: const [],
      catalogUrl: Uri.https('example.com', '/album'),
    );
    const stories = ['雨夜的末班车', '山路', '一封没有寄出的信', '车站的钟声'];
    final episodes = [
      for (var i = 1; i <= 32; i++)
        PluginChapterSummary(
          id: 'track-$i',
          title: '${i.toString().padLeft(3, '0')} 夜间故事｜${stories[i % stories.length]}（专辑《城市的另一面》）',
          order: i,
          url: null,
          volumeTitle: null,
          wordCount: null,
          updatedAt: null,
          isLocked: false,
          attributes: const [],
        ),
    ];
    PluginChapterSummary? opened;
    await tester.pumpWidget(ProviderScope(child: _app(const Scaffold())));
    await tester.pumpAndSettle();
    showSourceContentDetailSheet(
      tester.element(find.byType(Scaffold)),
      gateway: _Gateway(),
      pluginId: detail.pluginId,
      id: detail.summary.id,
      initialDetail: detail,
      initialCatalog: PluginChaptersResult(
        pluginId: detail.pluginId,
        sourceName: detail.sourceName,
        items: episodes,
        groups: [PluginMediaGroup(id: 'album', title: '节目', order: 0, episodes: episodes)],
      ),
      refreshInitialContent: false,
      relatedContents: [for (var i = 1; i < 6; i++) _content(i, kind: PluginContentKind.audio)],
      onRecommendationRequested: (_) async {},
      onAddToShelf: (_, _) async {},
      onAudioChapterRequested: ({required detail, required firstCatalogPage, required chapter, required pluginVersion}) async =>
          opened = chapter,
    );
    await tester.pumpAndSettle();
    final summary = find.byKey(const Key('tv-video-detail-summary'));
    final catalog = find.byKey(const Key('tv-detail-catalog-scroll'));
    expect(tester.getRect(summary).left, lessThan(80));
    expect(tester.view.physicalSize.width - tester.getRect(catalog).right, lessThan(80));
    final cover = tester.getSize(find.descendant(of: summary, matching: find.byType(DiscoveryBookCover)));
    expect(cover.width, greaterThan(200));
    expect(cover.aspectRatio, closeTo(1, .01));
    final episode = find.text(episodes[1].title);
    expect(tester.renderObject<RenderParagraph>(episode).didExceedMaxLines, isFalse);
    final play = find.byKey(const Key('source-detail-start-reading'));
    expect(play.hitTestable(), findsOneWidget);
    final focus = FocusManager.instance.primaryFocus;

    for (final size in [const Size(1280, 720), const Size(390, 844), const Size(640, 360), const Size(1920, 1080)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(ProviderScope(child: _app(const Scaffold(), scale: size.width == 640 ? 1.6 : 1)));
      await tester.pumpAndSettle();
      expect(play.hitTestable(), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(focus));
      if (size.width == 390) {
        expect(tester.getRect(catalog).top, greaterThan(tester.getRect(summary).bottom));
        expect(episode.hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    }

    await _activate(tester, find.byKey(const Key('source-detail-load-more-group-episodes')));
    expect(find.text(episodes[24].title).hitTestable(), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opened, same(episodes[24]));
    expect(tester.takeException(), isNull);
  });

  for (final (size, kind, scale) in const [
    (Size(640, 360), PluginContentKind.novel, 1.0),
    (Size(840, 390), PluginContentKind.manga, 1.0),
    (Size(640, 360), PluginContentKind.audio, 1.6),
    (Size(1024, 768), PluginContentKind.audio, 1.0),
    (Size(1280, 720), PluginContentKind.novel, 1.0),
  ]) {
    testWidgets('TV detail recommendations keep cover, title and remote focus inside the catalog at $size ($kind)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      String? opened;
      final detail = PluginContentDetail(
        pluginId: _source.id,
        sourceName: _source.displayName,
        summary: _content(0, kind: kind),
        aliases: const [],
        catalogUrl: null,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: _app(const Scaffold(), viewport: size, scale: scale),
        ),
      );
      await tester.pumpAndSettle();
      showSourceContentDetailSheet(
        tester.element(find.byType(Scaffold)),
        gateway: _Gateway(),
        pluginId: detail.pluginId,
        id: detail.summary.id,
        initialDetail: detail,
        initialCatalog: PluginChaptersResult(pluginId: _source.id, sourceName: _source.displayName, items: [tvCatalogFixture.items.first]),
        refreshInitialContent: false,
        relatedContents: [for (var i = 1; i <= 5; i++) _content(i, kind: kind, title: '第 $i 本 · 漫长的旅途与夏日回声')],
        onRecommendationRequested: (item) async => opened = item.id,
      );
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('tv-detail-recommendation-show-1'));
      final second = find.byKey(const ValueKey('tv-detail-recommendation-show-2'));
      await tester.ensureVisible(first);
      await _focus(tester, first);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byKey(const Key('tv-detail-catalog-scroll')));
      final card = tester.getRect(second);
      final cover = tester.getSize(find.descendant(of: second, matching: find.byType(DiscoveryBookCover)));
      expect(card.top, closeTo(tester.getTopLeft(first).dy, 1));
      expect(card.top, greaterThanOrEqualTo(pane.top - 1));
      expect(card.bottom, lessThanOrEqualTo(pane.bottom + 1));
      expect(cover.height, lessThanOrEqualTo(pane.height * .5 + 1));
      expect(cover.height / cover.width, closeTo(kind == PluginContentKind.audio ? 1 : AppSpacing.discoveryCoverAspectRatio, .01));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(opened, 'show-2');
      expect(tester.takeException(), isNull);
    });
  }

  for (final kind in [PluginContentKind.novel, PluginContentKind.manga, PluginContentKind.audio, PluginContentKind.video]) {
    testWidgets('TV $kind detail keeps its reader callback and catalog', (tester) async {
      String? opened;
      final detail = PluginContentDetail(
        pluginId: _source.id,
        sourceName: _source.displayName,
        summary: _content(0, kind: kind),
        aliases: const [],
        catalogUrl: null,
      );
      await tester.pumpWidget(
        ProviderScope(
          child: _app(
            Builder(
              builder: (context) => Scaffold(
                body: TvFocusable(
                  autofocus: true,
                  onPressed: () => showSourceContentDetailSheet(
                    context,
                    gateway: _Gateway(),
                    pluginId: _source.id,
                    id: detail.summary.id,
                    initialDetail: detail,
                    initialCatalog: tvCatalogFixture,
                    refreshInitialContent: false,
                    onShelfAction: kind == PluginContentKind.video ? (_) async {} : null,
                    onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) async => opened = chapter.id,
                    onTextChapterRequested:
                        ({
                          required source,
                          required resume,
                          required detail,
                          required firstCatalogPage,
                          required chapter,
                          required entryCoverBytes,
                        }) async => opened = chapter.id,
                    onComicChapterRequested:
                        ({
                          required source,
                          required resume,
                          required detail,
                          required firstCatalogPage,
                          required chapter,
                          required entryCoverBytes,
                        }) async => opened = chapter.id,
                    onAudioChapterRequested:
                        ({required detail, required firstCatalogPage, required chapter, required pluginVersion}) async =>
                            opened = chapter.id,
                  ),
                  child: const Text('详情'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(opened, 'a-0');
      expect(find.byKey(const Key('tv-detail-catalog-scroll')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Widget _app(Widget home, {double scale = 1, Size? viewport}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: appTvTheme(AppTheme.dark(), viewport: viewport),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: TvModeScope(
      enabled: true,
      onChanged: (_) {},
      child: TvRemoteShortcuts(child: child!),
    ),
  ),
  home: home,
);

Future<void> _focus(WidgetTester tester, Finder finder) async {
  Focus.of(tester.element(find.descendant(of: finder, matching: find.byType(Text)).first)).requestFocus();
  await tester.pumpAndSettle();
}

Future<void> _activate(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await _focus(tester, finder);
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await tester.pumpAndSettle();
}

final _source = PluginSourceDescriptor(id: 'tv-fixture', displayName: '影视测试源', contentKinds: const [PluginContentKind.video]);
final _otherSource = PluginSourceDescriptor(id: 'other', displayName: '另一来源', contentKinds: const [PluginContentKind.video]);
PluginContentSummary _content(int index, {PluginContentKind kind = PluginContentKind.video, String? title}) => PluginContentSummary(
  id: 'show-$index',
  title: title ?? ['山海之间', '穿越星河', '漫长的旅途', '城市里的故事', '夏日回声', '远方的灯火'][index],
  coverOrientation: kind == PluginContentKind.audio ? PluginCoverOrientation.square : PluginCoverOrientation.portrait,
  contentKind: kind,
  author: null,
  url: null,
  coverUrl: null,
  description: '一段关于探索、相遇与归途的故事。使用遥控器选择线路和选集，也可以展开完整简介。',
  language: 'zh-CN',
  status: PluginContentStatus.ongoing,
  access: PluginAccessKind.free,
  wordCount: null,
  chapterCount: 24,
  publishedAt: null,
  updatedAt: null,
  latestChapter: null,
  categories: const ['剧情', '2026'],
  tags: const [],
  attributes: const [],
);

class _Gateway extends TvDetailFixtureGateway {
  @override
  Future<List<PluginSourceDescriptor>> listSources() async => [_source];
  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) async =>
      PluginSearchSuggestionsResult(pluginId: pluginId, sourceName: _source.displayName, items: const [], nextCursor: null);
  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) async =>
      PluginSearchResult(
        pluginId: pluginId,
        sourceName: _source.displayName,
        items: List.generate(6, _content),
        nextCursor: null,
        totalCount: 6,
      );
  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async => PluginContentDetail(
    pluginId: pluginId,
    sourceName: _source.displayName,
    summary: _content(int.parse(id.split('-').last)),
    aliases: const [],
    catalogUrl: null,
  );
}

class _History implements SearchHistoryStore {
  List<String> values = ['电影', '纪录片'];
  @override
  Future<List<String>> load() async => values;
  @override
  Future<void> save(List<String> history) async {
    values = history;
  }
}
