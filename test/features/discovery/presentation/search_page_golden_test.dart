import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/application/search_history_store.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/search_page.dart';
import 'package:mg_read/shared/presentation/widgets/app_secondary_page_chrome.dart';

void main() {
  setUpAll(() async {
    final FontLoader miSans = FontLoader('packages/novel_reader_ui/MiSans')
      ..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'));
    final FontLoader materialIcons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait(<Future<void>>[miSans.load(), materialIcons.load()]);
  });

  testWidgets('matches the compact light search reference baseline', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(const _SearchPageGoldenHost());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('search-back')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('search-source-selector')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('source-search-query'))).height, AppSpacing.searchQueryHeight);
    final header = find.byType(AppSecondaryPageTopBar);
    expect(find.descendant(of: header, matching: find.text('搜索')), findsOneWidget);
    expect(tester.getRect(header).top, greaterThanOrEqualTo(24));
    expect(tester.getCenter(find.byKey(const Key('search-source-selector'))).dy, tester.getCenter(header).dy);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/search_page_compact_light.png'));
  });

  testWidgets('uses the shared content width on wide windows', (WidgetTester tester) async {
    await _setViewport(tester, const Size(1600, 900));
    await tester.pumpWidget(const _SearchPageGoldenHost());
    await tester.pumpAndSettle();

    final Rect content = tester.getRect(find.byKey(const Key('search-page-scroll')));
    expect(content.width, AppSpacing.contentMaxWidth);
    expect(content.center.dx, closeTo(800, 0.1));
  });
}

class _SearchPageGoldenHost extends StatelessWidget {
  const _SearchPageGoldenHost();

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      sourceContentGatewayProvider.overrideWithValue(_GoldenSourceGateway()),
      searchHistoryStoreProvider.overrideWithValue(_GoldenSearchHistoryStore()),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      themeMode: ThemeMode.light,
      builder: (BuildContext context, Widget? child) {
        final MediaQueryData mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(padding: const EdgeInsets.only(top: 24), viewPadding: const EdgeInsets.only(top: 24)),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const SearchPage(),
    ),
  );
}

final class _GoldenSearchHistoryStore implements SearchHistoryStore {
  @override
  Future<List<String>> load() async => const <String>['诡秘之主', '大道朝天', '深空彼岸', '宿命之环', '道诡异仙'];

  @override
  Future<void> save(List<String> history) async {}
}

class _GoldenSourceGateway implements SourceContentGateway {
  @override
  Future<List<PluginSourceDescriptor>> listSources() async => [
    PluginSourceDescriptor(id: 'books', displayName: '春山书屋', pluginVersion: '1.0.0', contentKinds: const [PluginContentKind.novel]),
  ];

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      Future<PluginSearchSuggestionsResult>.value(
        PluginSearchSuggestionsResult(
          pluginId: pluginId,
          sourceName: 'Golden 数据源',
          items: const [
            PluginSearchSuggestion(query: '山海之间', metric: '8.3万'),
            PluginSearchSuggestion(query: '旅人与猫', metric: '3.7万'),
            PluginSearchSuggestion(query: '故乡的原风景', metric: '2.1万'),
            PluginSearchSuggestion(query: '深冬', metric: '1.8万'),
          ],
          nextCursor: null,
        ),
      );

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) => throw UnimplementedError();

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) => throw UnimplementedError();

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) => throw UnimplementedError();

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) =>
      throw UnimplementedError();
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}
