/// TV 管理页的视觉和遥控回归：空库、导入、分类、确认式搜索、菜单与短屏滚动。
/// 使用 Runtime 窄端口替身；截图证明 Widget 布局，不代表真机验收。
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/presentation/data_source_management_row.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_status_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

import 'plugin_runtime_status_page_fixture.dart';

const _empty = PluginRuntimeConnection(isHealthy: true, nodeVersion: '26', runtimeVersion: 'test', plugins: []);

void main() {
  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('short TV source menus focus one command per key and restore focus when dismissed', (tester) async {
    const size = Size(600, 326);
    _viewport(tester, size);
    final invoked = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: appTvTheme(AppTheme.dark(), viewport: size),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.9)),
          child: TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
        ),
        home: Scaffold(
          body: Center(
            child: DataSourceManagementRow(
              source: const DataSourceManagementRowData(
                id: 'sample',
                name: '山间云海有声书与文学作品精选 · 长篇连载、短篇故事、广播剧及访谈节目合辑',
                description: '小说、广播剧和访谈节目',
                kindLabel: '听书',
                enabled: true,
                brand: DataSourceBrand.generic,
                isDevelopment: false,
              ),
              isPending: false,
              onPressed: () => invoked.add('detail'),
              onSearch: () => invoked.add('search'),
              onDiscover: () => invoked.add('discover'),
              onOpenSourceUrl: () => invoked.add('open-url'),
              onChanged: (_) => invoked.add('toggle'),
            ),
          ),
        ),
      ),
    );
    final source = _focus(tester, 'data-source-open-sample')..requestFocus();
    await tester.pumpAndSettle();
    await _key(tester, LogicalKeyboardKey.contextMenu);
    for (final command in ['discover', 'search', 'detail', 'open-url', 'toggle']) {
      if (command != 'discover') await _key(tester, LogicalKeyboardKey.arrowDown);
      final key = 'data-source-$command-sample';
      expect(_focus(tester, key).hasPrimaryFocus, isTrue, reason: key);
      expect(find.byKey(Key(key)).hitTestable(), findsOneWidget, reason: key);
    }
    await _key(tester, LogicalKeyboardKey.escape);
    expect(invoked, isEmpty);
    expect(source.hasFocus, isTrue);
    await _key(tester, LogicalKeyboardKey.contextMenu);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.select);
    expect(invoked, ['search']);
    expect(source.hasFocus, isTrue);
  });

  testWidgets('wide TV sources keep their own details and context menus in a multi-column layout', (tester) async {
    _viewport(tester, const Size(1920, 1080));
    final opened = <String>[];
    await tester.pumpWidget(_host(onDetail: opened.add));
    await tester.pumpAndSettle();
    final first = find.byKey(const Key('data-source-open-org.mgread.qidian'));
    final second = find.byKey(const Key('data-source-open-org.mgread.fanqie'));
    expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
    expect(tester.getTopRight(first).dx, lessThan(tester.getTopLeft(second).dx));
    await tester.tap(second, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('data-source-detail-org.mgread.fanqie')), findsOneWidget);
    expect(opened, isEmpty);
    await _key(tester, LogicalKeyboardKey.escape);
    await tester.tap(first, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(opened, ['org.mgread.qidian']);
    await _key(tester, LogicalKeyboardKey.arrowDown);
    expect(_focus(tester, 'data-source-open-org.mgread.qimao').hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV sources keep the touched item and remote menu when the grid stacks in portrait', (tester) async {
    _viewport(tester, const Size(1920, 1080));
    final opened = <String>[];
    await tester.pumpWidget(_host(onDetail: opened.add));
    await tester.pumpAndSettle();
    final second = find.byKey(const Key('data-source-open-org.mgread.fanqie'));
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(opened, ['org.mgread.fanqie']);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    final first = find.byKey(const Key('data-source-open-org.mgread.qidian'));
    final filters = find.byKey(const Key('data-source-filters'));
    expect(tester.getBottomLeft(filters).dy, lessThan(tester.getTopLeft(first).dy));
    expect(tester.getTopLeft(second).dy, greaterThan(tester.getTopLeft(first).dy));
    expect(second.hitTestable(), findsOneWidget);
    expect(_focus(tester, 'data-source-open-org.mgread.fanqie').hasFocus, isTrue);
    await _key(tester, LogicalKeyboardKey.contextMenu);
    expect(find.byKey(const Key('data-source-detail-org.mgread.fanqie')), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(opened, ['org.mgread.fanqie']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty TV library focuses add and hides irrelevant filters', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(_host(connection: _empty));
    await tester.pumpAndSettle();
    expect(_focus(tester, 'data-source-add').hasFocus, isTrue);
    expect(find.byKey(const Key('data-source-filters')), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await _golden(tester, 'tv_data_source_empty_dark');
    await _key(tester, LogicalKeyboardKey.select);
    expect(find.byKey(const Key('data-source-add-online-repository')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV import shows one status and keeps add disabled until completion', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(_host(connection: _empty));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(PluginRuntimeStatusPage)));
    final completer = Completer<List<PluginTransferImportResult>?>();
    final import = container
        .read(pluginRuntimeSourceImportProvider.notifier)
        .importSourceCollection(() => completer.future, initialMessage: '正在读取在线插件仓库');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('正在读取在线插件仓库'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('data-source-import-log')), findsNothing);
    expect(tester.widget<TvFocusable>(find.byKey(const Key('data-source-add'))).onPressed, isNull);
    await _golden(tester, 'tv_data_source_import_dark');
    completer.complete(null);
    await import;
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.widget<TvFocusable>(find.byKey(const Key('data-source-add'))).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV direction keys enter sources and menu returns focus without launching content', (tester) async {
    _viewport(tester);
    String? opened;
    String? detail;
    await tester.pumpWidget(_host(onDiscover: (id) => opened = id, onDetail: (id) => detail = id));
    await tester.pumpAndSettle();
    _focus(tester, 'data-source-filter-all').requestFocus();
    await tester.pumpAndSettle();
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(_focus(tester, 'data-source-open-org.mgread.qidian').hasFocus, isTrue);
    await _golden(tester, 'tv_data_source_list_dark');
    await _key(tester, LogicalKeyboardKey.select);
    expect(detail, 'org.mgread.qidian');
    expect(opened, isNull);
    detail = null;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.text(qidianWebsiteDescription), findsOneWidget);
    _focus(tester, 'data-source-detail-org.mgread.qidian').requestFocus();
    await tester.pumpAndSettle();
    await _key(tester, LogicalKeyboardKey.select);
    expect(detail, 'org.mgread.qidian');
    expect(_focus(tester, 'data-source-open-org.mgread.qidian').hasFocus, isTrue);
    await _key(tester, LogicalKeyboardKey.contextMenu);
    expect(find.text('停用数据源'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(_focus(tester, 'data-source-open-org.mgread.qidian').hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV keyboard and remote find open one source search without modifying a cancelled query', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();
    const search = Key('data-source-search');
    final category = _focus(tester, 'data-source-filter-all');
    category.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await _key(tester, LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.enterText(find.byKey(search), '起点');
    await _key(tester, LogicalKeyboardKey.escape);
    expect(category.hasFocus, isTrue);
    expect(find.text('番茄小说'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.browserSearch);
    expect(find.byKey(search), findsOneWidget);
    await tester.enterText(find.byKey(search), '起点');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byKey(search), findsNothing);
    expect(find.text('番茄小说'), findsNothing);
    expect(find.text('起点中文网'), findsOneWidget);
  });

  testWidgets('TV search applies on confirmation and supports cancel and clearing no matches', (tester) async {
    _viewport(tester);
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv-data-source-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('data-source-search')), '起点');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('番茄小说'), findsNothing);
    expect(find.text('起点中文网'), findsOneWidget);
    expect(_focus(tester, 'tv-data-source-search').hasFocus, isTrue);
    await _key(tester, LogicalKeyboardKey.select);
    await tester.enterText(find.byKey(const Key('data-source-search')), '不存在');
    await _key(tester, LogicalKeyboardKey.escape);
    expect(find.text('起点中文网'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.select);
    await tester.enterText(find.byKey(const Key('data-source-search')), '不存在');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的数据源'), findsOneWidget);
    _focus(tester, 'tv-source-reset').requestFocus();
    await tester.pumpAndSettle();
    await _key(tester, LogicalKeyboardKey.select);
    expect(find.text('番茄小说'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('short TV page scrolls categories and sources using directions (scale $scale)', (tester) async {
      _viewport(tester, const Size(640, 360));
      await tester.pumpWidget(_host(scale: scale));
      await tester.pumpAndSettle();
      _focus(tester, 'data-source-filter-all').requestFocus();
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await _key(tester, LogicalKeyboardKey.arrowDown);
        expect(tester.takeException(), isNull);
      }
      expect(_focus(tester, 'data-source-filter-manga').hasFocus, isTrue);
      await _key(tester, LogicalKeyboardKey.select);
      expect(find.text('没有匹配的数据源'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus(tester, 'tv-source-reset').hasFocus, isTrue);
      await _key(tester, LogicalKeyboardKey.select);
      _focus(tester, 'data-source-filter-all').requestFocus();
      await tester.pumpAndSettle();
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus(tester, 'data-source-open-org.mgread.qidian').hasFocus, isTrue);
      for (var i = 0; i < 5; i++) {
        await _key(tester, LogicalKeyboardKey.arrowDown);
        expect(tester.takeException(), isNull);
      }
      expect(_focus(tester, 'data-source-open-org.mgread.17k').hasFocus, isTrue);
      expect(find.byKey(const Key('data-source-open-org.mgread.17k')).hitTestable(), findsOneWidget);
      expect(find.byKey(const Key('data-source-add')).hitTestable(), findsOneWidget);
      if (scale == 1) await _golden(tester, 'tv_data_source_short');
    });
  }
}

Widget _host({
  PluginRuntimeConnection connection = dataSourceManagementFixture,
  double scale = 1,
  ValueChanged<String>? onDiscover,
  ValueChanged<String>? onDetail,
}) => ProviderScope(
  overrides: [
    pluginRuntimeConnectionProvider.overrideWith((ref) async => connection),
    pluginRuntimeGatewayProvider.overrideWithValue(_Gateway()),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: appTvTheme(AppTheme.dark()),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
    ),
    home: PluginRuntimeStatusPage(
      onBackRequested: () {},
      onDestinationRequested: (_) {},
      onDiscoverSource: onDiscover ?? (_) {},
      onSearchSource: (_) {},
      onSourcePressed: onDetail ?? (_) {},
    ),
  ),
);

void _viewport(WidgetTester tester, [Size size = const Size(1280, 720)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

FocusNode _focus(WidgetTester tester, String key) =>
    tester.widget<Focus>(find.descendant(of: find.byKey(Key(key)), matching: find.byType(Focus)).first).focusNode!;

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

Future<void> _golden(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
}

class _Gateway implements PluginRuntimeGateway {
  @override
  Stream<RuntimeInitializationProgress> get initialization => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
