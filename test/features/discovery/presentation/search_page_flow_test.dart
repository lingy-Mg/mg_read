import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/application/batch_search.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/features/discovery/application/discovery_source_selection_store.dart';
import 'package:mg_read/features/discovery/application/search_history_store.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/search_page.dart';
import 'package:mg_read/features/discovery/presentation/widgets/search_page_sections.dart';
import 'package:mg_read/features/discovery/application/search_page_state.dart';
import 'package:mg_read/features/discovery/application/search_page_controller.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';

import '../../../app/mg_read_app_test_support.dart';

void main() {
  testWidgets('TV keyboard submit leaves focus on search action through async results', (tester) async {
    final gate = Completer<PluginSearchResult>();
    final gateway = _SearchGateway(searchCompletion: gate);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const [])),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (_, child) => TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
          home: const SearchPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('source-search-query')), '影视');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    final submit = tester.widget<TvFocusable>(find.byKey(const Key('source-search-submit'))).focusNode!;
    expect(submit.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final afterMove = FocusManager.instance.primaryFocus;
    gate.complete(_searchResult('source.test'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-back')), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(afterMove));
  });

  testWidgets('TV search prefers video once and respects subsequent manual source selection', (tester) async {
    final gateway = _SearchGateway(
      sources: [
        _source('novel', '小说来源'),
        PluginSourceDescriptor(id: 'video', displayName: '影视来源', contentKinds: const [PluginContentKind.video]),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const [])),
        ],
        child: MaterialApp(theme: AppTheme.dark(), home: const SearchPage(preferVideoSources: true)),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(SearchPage)));
    expect(container.read(searchPageControllerProvider).selectedSourceId, 'video');
    await container.read(searchPageControllerProvider.notifier).selectSource('novel');
    await tester.pumpAndSettle();
    expect(container.read(searchPageControllerProvider).selectedSourceId, 'novel');
  });

  testWidgets('streaming results keep visible order until completion', (tester) async {
    AggregatedSearchItem item(String id, int score) {
      final hit = SourceSearchHit(source: _source('test', '测试'), content: _content(id), sourceIndex: 0, sourceRank: 0);
      return AggregatedSearchItem(key: id, primary: hit, variants: [hit], score: score);
    }

    final first = item('first', 1);
    final later = item('later', 100);
    Future<void> show(List<AggregatedSearchItem> items, SearchPageStatus status) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: SingleChildScrollView(
                child: SearchResultsSection(
                  result: AggregatedSearchResult(query: 'test', items: items, sourceStates: const []),
                  status: status,
                  query: 'test',
                  error: null,
                  sortOrder: SearchResultSortOrder.relevance,
                  onSortOrderChanged: (_) {},
                  onContentPressed: (_) {},
                  onRetry: () {},
                  onLoadMore: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await show([first], SearchPageStatus.loaded);
    final row = find.byKey(const ValueKey('first'));
    final rowTop = tester.getTopLeft(row);
    await show([first], SearchPageStatus.searching);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(row), rowTop);
    await show([later, first], SearchPageStatus.searching);
    expect(tester.getTopLeft(find.byKey(const ValueKey('first'))).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('later'))).dy));
    await show([later, first], SearchPageStatus.loaded);
    expect(tester.getTopLeft(find.byKey(const ValueKey('later'))).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('first'))).dy));
  });

  testWidgets('failed sources share one retry and do not suggest changing the search term', (tester) async {
    final result = AggregatedSearchResult(
      query: '春山',
      items: const [],
      sourceStates: [BatchSearchSourceState.pending(_source('failed', '失败来源')).copyWith(status: BatchSearchSourceStatus.failure)],
    );
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SearchResultsSection(
            result: result,
            status: SearchPageStatus.failure,
            query: result.query,
            error: null,
            sortOrder: SearchResultSortOrder.relevance,
            onSortOrderChanged: (_) {},
            onContentPressed: (_) {},
            onRetry: () => retries++,
            onLoadMore: () {},
          ),
        ),
      ),
    );
    expect(find.text('没有搜索结果'), findsNothing);
    expect(find.text('1 个来源搜索失败'), findsOneWidget);
    await tester.tap(find.text('重试失败来源'));
    expect(retries, 1);
  });

  testWidgets('wraps the source progress line at compact width with enlarged text', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(260, 600));
    final result = AggregatedSearchResult(
      query: '长搜索词',
      items: const <AggregatedSearchItem>[],
      sourceStates: List<BatchSearchSourceState>.generate(
        999,
        (index) => BatchSearchSourceState(
          source: _source('source.$index', '一个很长的数据源名称 $index'),
          status: BatchSearchSourceStatus.success,
          hits: const <SourceSearchHit>[],
          nextCursor: null,
          totalCount: 0,
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        builder: (BuildContext context, Widget? child) {
          final MediaQueryData mediaQuery = MediaQuery.of(context);
          return MediaQuery(
            data: mediaQuery.copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.compact),
            child: SearchResultsSection(
              result: result,
              status: SearchPageStatus.loaded,
              query: result.query,
              error: null,
              sortOrder: SearchResultSortOrder.relevance,
              onSortOrderChanged: (_) {},
              onContentPressed: (_) {},
              onRetry: () {},
              onLoadMore: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('0 条结果'), findsOneWidget);
    expect(find.text('来源 999/999'), findsOneWidget);
  });

  testWidgets('large type keeps the long sort option and failed-source retry reachable', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 540));
    var retries = 0;
    var selected = SearchResultSortOrder.pluginReturnOrder;
    final source = _source('source.test', '测试来源');
    final hit = SourceSearchHit(source: source, content: _content('book'), sourceIndex: 0, sourceRank: 0);
    final result = AggregatedSearchResult(
      query: '搜索',
      items: [
        AggregatedSearchItem(key: 'book', primary: hit, variants: [hit], score: 1),
      ],
      sourceStates: [
        BatchSearchSourceState.pending(source).copyWith(status: BatchSearchSourceStatus.success, hits: [hit]),
        BatchSearchSourceState.pending(_source('failed', '失败来源')).copyWith(status: BatchSearchSourceStatus.failure),
        BatchSearchSourceState.pending(_source('busy', '搜索中来源')),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8), disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.comfortable),
              child: SearchResultsSection(
                result: result,
                status: SearchPageStatus.searching,
                query: result.query,
                error: null,
                sortOrder: selected,
                onSortOrderChanged: (order) => selected = order,
                onContentPressed: (_) {},
                onRetry: () => retries++,
                onLoadMore: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('搜索中'), findsOneWidget);
    final sort = find.byKey(const Key('search-result-sort'));
    expect(tester.getSize(sort).height, greaterThanOrEqualTo(48));
    await tester.tap(sort);
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新时间'));
    await tester.pumpAndSettle();
    expect(selected, SearchResultSortOrder.updatedAt);
    await tester.tap(sort);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('更新时间'), findsNothing);
    final retry = find.text('重试失败来源');
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not search until the user selects a history keyword', (tester) async {
    final gateway = _SearchGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(gateway.queries, isEmpty);
    expect(find.text('输入关键词开始搜索'), findsNothing);
    expect(find.text('真实搜索结果'), findsNothing);
    expect(find.text('热门搜索'), findsOneWidget);
    final historyScroll = tester.widget<SingleChildScrollView>(find.byKey(const Key('search-history-scroll')));
    expect(historyScroll.scrollDirection, Axis.horizontal);
    expect(find.descendant(of: find.byType(SearchSuggestionSections), matching: find.byType(Scrollbar)), findsNothing);

    await tester.tap(find.text('诡秘之主').first);
    await tester.pumpAndSettle();

    expect(gateway.queries, <String>['诡秘之主']);
    expect(find.text('真实搜索结果'), findsWidgets);
    expect(find.text('热门搜索'), findsNothing);
    expect(find.byKey(const Key('search-history-scroll')), findsNothing);
    expect(find.text('1 条结果'), findsOneWidget);
    expect(find.text('相关性'), findsOneWidget);
    expect(find.byKey(const Key('search-result-sort')), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-history-scroll')), findsOneWidget);
    expect(find.text('热门搜索'), findsOneWidget);
    expect(gateway.queries, ['诡秘之主']);
  });

  testWidgets('Discovery searches all sources and category search can expand to all without losing the category', (tester) async {
    final gateway = _SearchGateway(sources: [_source('first', '来源一'), _source('second', '来源二')]);
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final app = testMgReadApp(settings, sourceGateway: gateway) as ProviderScope;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...app.overrides,
          discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore()..selectedSourceId = 'second'),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore([])),
        ],
        child: app.child,
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await tap('app-nav-discover');
    expect(find.text('来源二'), findsOneWidget);
    await tap('discovery-search-action');
    expect(find.text('全部数据源'), findsOneWidget);
    expect(gateway.suggestionSources, unorderedEquals(['first', 'second']));
    await tester.enterText(find.byKey(const Key('source-search-query')), '山海');
    await tap('source-search-submit');
    expect(gateway.pluginIds, unorderedEquals(['first', 'second']));
    await tap('search-back');

    gateway.suggestionSources.clear();
    await tester.tap(find.text('分类入口'));
    await tester.pumpAndSettle();
    expect(find.text('分类内容'), findsOneWidget);
    await tap('discovery-search-action');
    expect(find.text('来源二'), findsOneWidget);
    expect(gateway.suggestionSources, ['second']);
    gateway.pluginIds.clear();
    await tester.tap(find.text('山海'));
    await tester.pumpAndSettle();
    expect(gateway.pluginIds, ['second']);
    await tap('search-source-selector');
    await tap('discovery-source-picker-all');
    expect(gateway.pluginIds.skip(1), unorderedEquals(['first', 'second']));
    expect(gateway.suggestionSources.skip(1), unorderedEquals(['first', 'second']));
    expect(gateway.queries.toSet(), {'山海'});
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('分类内容'), findsOneWidget);
    await tap('runtime-discovery-back');
    expect(find.text('来源二'), findsOneWidget);
    expect(find.text('分类入口'), findsOneWidget);
  });

  testWidgets('keeps the discovery source when opening search', (tester) async {
    final gateway = _SearchGateway(
      sources: <PluginSourceDescriptor>[_source('source.first', '第一个数据源'), _source('source.second', '第二个数据源')],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SearchPage(initialSourceId: 'source.second'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(gateway.pluginIds, isEmpty);
    expect(find.text('第二个数据源'), findsOneWidget);
    expect(gateway.suggestionSources, ['source.second']);
    expect(find.text('热门搜索'), findsOneWidget);

    await tester.tap(find.text('诡秘之主').first);
    await tester.pumpAndSettle();

    expect(gateway.pluginIds, <String>['source.second']);
    expect(find.text('来源默认'), findsOneWidget);
  });

  testWidgets('catalog change replaces a removed selected source immediately', (tester) async {
    final gateway = _SearchGateway(
      sources: <PluginSourceDescriptor>[_source('source.first', '第一个数据源'), _source('source.second', '第二个数据源')],
    );
    late ProviderContainer container;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container = ProviderContainer(
          overrides: [
            sourceContentGatewayProvider.overrideWithValue(gateway),
            searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>[])),
          ],
        ),
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SearchPage(initialSourceId: 'source.first'),
        ),
      ),
    );
    addTearDown(container.dispose);
    await tester.pumpAndSettle();
    expect(find.text('第一个数据源'), findsOneWidget);

    gateway.sources.removeWhere((source) => source.id == 'source.first');
    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: const <String>{'source.first'});
    await tester.pumpAndSettle();

    expect(find.text('第一个数据源'), findsNothing);
    expect(find.text('第二个数据源'), findsOneWidget);
  });

  testWidgets('hides hot search when the source provides no suggestions', (tester) async {
    final gateway = _SearchGateway(hotSearches: const <PluginSearchSuggestion>[]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('历史'), findsOneWidget);
    expect(find.text('热门搜索'), findsNothing);
    expect(find.byKey(const Key('search-hot-refresh')), findsNothing);
  });

  testWidgets('clears the previous hot search when the next source does not implement it', (tester) async {
    final gateway = _SearchGateway(
      sources: <PluginSourceDescriptor>[_source('source.first', '第一个数据源'), _source('source.second', '第二个数据源')],
      suggestionFailurePluginIds: const <String>{'source.second'},
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>[])),
          discoverySourceSelectionStoreProvider.overrideWithValue(_MemoryDiscoverySourceSelectionStore()),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('热门搜索'), findsOneWidget);

    await tester.tap(find.byKey(const Key('search-source-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('discovery-source-picker-source.second')));
    await tester.pumpAndSettle();

    expect(find.text('第二个数据源'), findsOneWidget);
    expect(find.text('热门搜索'), findsNothing);
  });

  testWidgets('uses the same-source same-title shelf state in list and detail', (tester) async {
    final gateway = _SearchGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
          bookshelfMembershipLoaderProvider.overrideWithValue(
            _MemoryMembershipLoader(const <BookshelfMembershipEntry>[
              BookshelfMembershipEntry(itemId: 'book-1', pluginId: 'source.test', title: '真实搜索结果'),
            ]),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('诡秘之主').first);
    await tester.pumpAndSettle();
    expect(find.text('已在书架'), findsNothing);

    await tester.tap(find.text('真实搜索结果').first);
    await tester.pumpAndSettle();
    expect(find.text('已在书架 · 移出'), findsOneWidget);
  });

  testWidgets('shows Material search progress until results arrive', (tester) async {
    final completion = Completer<PluginSearchResult>();
    final gateway = _SearchGateway(searchCompletion: completion);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('诡秘之主').first);
    await tester.pump();

    expect(find.byKey(const Key('source-search-field-progress')), findsOneWidget);
    expect(find.byKey(const Key('source-search-progress')), findsOneWidget);
    expect(find.text('正在搜索“诡秘之主”'), findsOneWidget);

    completion.complete(_searchResult('source.test'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('source-search-progress')), findsNothing);
    expect(find.text('真实搜索结果'), findsWidgets);
  });

  testWidgets('cancels an all-source search from the search action', (tester) async {
    await tester.binding.setSurfaceSize(const Size(384, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final completion = Completer<PluginSearchResult>();
    final gateway = _SearchGateway(
      sources: <PluginSourceDescriptor>[_source('source.first', '第一个数据源'), _source('source.second', '第二个数据源')],
      searchCompletion: completion,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('诡秘之主').first);
    await tester.pump();
    final cancellation = gateway.cancellations.last;
    expect(find.text('取消搜索'), findsOneWidget);
    final field = find.byKey(const Key('source-search-query'));
    expect(tester.widget<TextField>(field).controller!.text, '诡秘之主');
    expect(tester.getSize(find.byKey(const Key('source-search-field-progress'))).width, lessThan(60));
    expect(tester.getRect(find.byKey(const Key('source-search-submit'))).right, lessThanOrEqualTo(384));

    await tester.tap(find.byKey(const Key('source-search-submit')));
    await tester.pump();

    expect(cancellation.isCancelled, isTrue);
    expect(find.byKey(const Key('source-search-progress')), findsNothing);
    expect(find.byKey(const Key('search-cancelled')), findsOneWidget);
    completion.complete(_searchResult('source.first'));
  });

  testWidgets('cancels a selected-source search from the search action', (tester) async {
    final completion = Completer<PluginSearchResult>();
    final gateway = _SearchGateway(
      sources: <PluginSourceDescriptor>[_source('source.first', '第一个数据源'), _source('source.second', '第二个数据源')],
      searchCompletion: completion,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const SearchPage(initialSourceId: 'source.second'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('诡秘之主').first);
    await tester.pump();
    final cancellation = gateway.cancellations.last;
    expect(gateway.pluginIds, <String>['source.second']);

    await tester.tap(find.byKey(const Key('source-search-submit')));
    await tester.pump();

    expect(cancellation.isCancelled, isTrue);
    expect(find.text('取消搜索'), findsNothing);
    expect(find.descendant(of: find.byKey(const Key('source-search-submit')), matching: find.text('搜索')), findsOneWidget);
    completion.complete(_searchResult('source.second'));
  });

  testWidgets('leaving search cancels the active source request', (tester) async {
    final completion = Completer<PluginSearchResult>();
    final gateway = _SearchGateway(searchCompletion: completion);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('诡秘之主').first);
    await tester.pump();
    final cancellation = gateway.cancellations.last;

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(cancellation.isCancelled, isTrue);
    completion.complete(_searchResult('source.test'));
  });

  testWidgets('uses the reader callback and selected source from search detail', (tester) async {
    final gateway = _SearchGateway();
    final saver = _RecordingBookshelfSaver();
    PluginContentDetail? requestedDetail;
    PluginChaptersResult? requestedCatalog;
    PluginChapterSummary? requestedChapter;
    final resumeRequests = <bool>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sourceContentGatewayProvider.overrideWithValue(gateway),
          searchHistoryStoreProvider.overrideWithValue(_MemorySearchHistoryStore(const <String>['诡秘之主'])),
          discoveryBookshelfSaverProvider.overrideWithValue(saver),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: SearchPage(
            onTextChapterRequested:
                ({
                  required source,
                  required resume,
                  required detail,
                  required firstCatalogPage,
                  required chapter,
                  required entryCoverBytes,
                }) async {
                  expect(source.id, 'source.test');
                  expect(source.pluginVersion, '1.2.3');
                  resumeRequests.add(resume);
                  requestedDetail = detail;
                  requestedCatalog = firstCatalogPage;
                  requestedChapter = chapter;
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('诡秘之主').first);
    await tester.pumpAndSettle();

    await tester.tap(find.text('真实搜索结果').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('source-detail-add-shelf')));
    await tester.pumpAndSettle();
    expect(saver.source?.id, 'source.test');
    expect(saver.source?.pluginVersion, '1.2.3');
    expect(saver.detail?.summary.id, 'real-result');
    // 让入架提示消失，短视口底部的目录项才能接收点击。
    await tester.pump(tester.widget<SnackBar>(find.byType(SnackBar)).duration);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('source-detail-start-reading')));
    await tester.pumpAndSettle();
    expect(requestedDetail?.summary.id, 'real-result');
    expect(requestedCatalog?.items.single.id, 'chapter-1');
    expect(requestedChapter?.id, 'chapter-1');
    expect(find.byKey(const Key('source-chapter-content-sheet')), findsNothing);
    expect(resumeRequests, [true]);

    final firstChapter = find.byKey(const Key('source-chapter-chapter-1'));
    await tester.ensureVisible(firstChapter);
    await tester.pumpAndSettle();
    await tester.tap(firstChapter);
    await tester.pumpAndSettle();
    expect(resumeRequests, [true, false]);
  });
}

final class _MemorySearchHistoryStore implements SearchHistoryStore {
  _MemorySearchHistoryStore(Iterable<String> initial) : _history = List<String>.of(initial);

  final List<String> _history;

  @override
  Future<List<String>> load() async => List<String>.of(_history);

  @override
  Future<void> save(List<String> history) async {
    _history
      ..clear()
      ..addAll(history);
  }
}

final class _MemoryDiscoverySourceSelectionStore implements DiscoverySourceSelectionStore {
  String? selectedSourceId;
  final Set<String> pinnedSourceIds = <String>{};

  @override
  Future<String?> load() async => selectedSourceId;

  @override
  Future<List<String>> loadPinned() async => pinnedSourceIds.toList(growable: false);

  @override
  Future<void> save(String sourceId) async => selectedSourceId = sourceId;

  @override
  Future<void> setPinned(String sourceId, {required bool pinned}) async {
    if (pinned) {
      pinnedSourceIds.add(sourceId);
    } else {
      pinnedSourceIds.remove(sourceId);
    }
  }
}

final class _RecordingBookshelfSaver implements DiscoveryBookshelfSaver {
  PluginSourceDescriptor? source;
  PluginContentDetail? detail;

  @override
  Future<void> save({
    required PluginSourceDescriptor source,
    PluginContentSummary? content,
    PluginContentDetail? detail,
    PluginChaptersResult? catalog,
  }) async {
    this.source = source;
    this.detail = detail;
  }
}

final class _MemoryMembershipLoader implements BookshelfMembershipLoader {
  const _MemoryMembershipLoader(this.entries);

  final List<BookshelfMembershipEntry> entries;

  @override
  Future<Iterable<BookshelfMembershipEntry>> load() async => entries;
}

final class _SearchGateway implements SourceContentGateway, CancellableSourceContentGateway {
  _SearchGateway({
    List<PluginSourceDescriptor>? sources,
    List<PluginSearchSuggestion>? hotSearches,
    this.suggestionFailurePluginIds = const <String>{},
    this.searchCompletion,
  }) : sources = sources ?? <PluginSourceDescriptor>[_source('source.test', '测试数据源')],
       hotSearches = hotSearches ?? const <PluginSearchSuggestion>[PluginSearchSuggestion(query: '诡秘之主', metric: '12.3万')];

  final List<PluginSourceDescriptor> sources;
  final List<PluginSearchSuggestion> hotSearches;
  final Set<String> suggestionFailurePluginIds;
  final List<String> queries = <String>[];
  final List<String> pluginIds = <String>[];
  final List<String> suggestionSources = <String>[];
  final Completer<PluginSearchResult>? searchCompletion;
  final List<PluginInvocationCancellation> cancellations = <PluginInvocationCancellation>[];

  @override
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request) {
    cancellations.add(cancellation);
    return request();
  }

  @override
  Future<List<PluginSourceDescriptor>> listSources() async => sources;

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) async {
    queries.add(query);
    pluginIds.add(pluginId);
    return searchCompletion?.future ?? _searchResult(pluginId);
  }

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) async {
    suggestionSources.add(pluginId);
    if (suggestionFailurePluginIds.contains(pluginId)) {
      throw UnimplementedError();
    }
    return PluginSearchSuggestionsResult(pluginId: pluginId, sourceName: '测试数据源', items: hotSearches, nextCursor: null);
  }

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) async => PluginDiscoveryDocumentResult(
    pluginId: pluginId,
    sourceName: sources.firstWhere((source) => source.id == pluginId).displayName,
    document: PluginDiscoveryDocument(
      components: [
        if (target == null)
          PluginDiscoveryCategoryCollectionComponent(
            id: 'categories',
            layout: PluginDiscoveryCategoryLayout.chips,
            categories: const [PluginDiscoveryCategory(id: 'group', title: '分类入口', target: 'group', count: null, url: null)],
          )
        else
          const PluginDiscoveryTextComponent(id: 'text', text: '分类内容'),
      ],
    ),
  );

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async =>
      PluginContentDetail(pluginId: pluginId, sourceName: '测试数据源', summary: _content(id), aliases: const <String>[], catalogUrl: null);

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: '测试数据源',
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
        attributes: const <PluginContentAttribute>[],
      ),
    ],
  );

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) =>
      throw UnimplementedError();
}

PluginSearchResult _searchResult(String pluginId) => PluginSearchResult(
  pluginId: pluginId,
  sourceName: '测试数据源',
  items: <PluginContentSummary>[
    PluginContentSummary(
      id: 'real-result',
      title: '真实搜索结果',
      contentKind: PluginContentKind.novel,
      author: null,
      url: null,
      coverUrl: null,
      description: null,
      language: null,
      status: PluginContentStatus.unknown,
      access: PluginAccessKind.unknown,
      wordCount: null,
      chapterCount: null,
      publishedAt: null,
      updatedAt: null,
      latestChapter: null,
      categories: const <String>[],
      tags: const <String>[],
      attributes: const <PluginContentAttribute>[],
    ),
  ],
  nextCursor: null,
  totalCount: 1,
);

PluginContentSummary _content(String id) => PluginContentSummary(
  id: id,
  title: '真实搜索结果',
  contentKind: PluginContentKind.novel,
  author: null,
  url: null,
  coverUrl: null,
  description: null,
  language: null,
  status: PluginContentStatus.unknown,
  access: PluginAccessKind.unknown,
  wordCount: null,
  chapterCount: 1,
  publishedAt: null,
  updatedAt: null,
  latestChapter: null,
  categories: const <String>[],
  tags: const <String>[],
  attributes: const <PluginContentAttribute>[],
);

PluginSourceDescriptor _source(String id, String displayName) => PluginSourceDescriptor(
  id: id,
  displayName: displayName,
  pluginVersion: '1.2.3',
  contentKinds: const <PluginContentKind>[PluginContentKind.novel],
);
