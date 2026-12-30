/// 从真实的本地插件清单及其图标渲染，测试只读文件，不加载插件代码或请求网站。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';
import 'package:mg_read/features/discovery/presentation/discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/source_picker_sheet.dart';

import '../fixtures/source_picker_catalog.dart';

void main() {
  late PickerVisualCatalog catalog;
  setUpAll(() async {
    await loadPickerFonts();
    // 固定一组可在各台机器复现的插件，避免把个人设置和本机目录写入基准。
    catalog = PickerVisualCatalog.fromProjects(const [
      '35ge-info',
      '51ss-novel',
      '66manhua-cc',
      '7shuwu-novel',
      '88xiaoshuo-novel',
      '22mt-novel',
      'baozimh-com',
      'fanqie-novel',
      'shudugu',
      'tingchina-audio',
      'webdav',
      'yinghuadongman',
      'aisishuwu',
      'manhuagui-com',
    ]);
  });

  Future<void> open(WidgetTester tester, {bool dark = false}) =>
      pumpPickerCatalog(tester, catalog: catalog, selectedId: catalog.sources.first.id, pinned: [catalog.sources.first.id], dark: dark);

  testWidgets('matches the compact light source picker visual baseline', (tester) async {
    await open(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_picker_compact_light.png'));
    await tester.tap(find.byTooltip('搜索数据源'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('discovery-source-picker-search')), '小说');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('source-kind-all')), findsNothing);
    expect(find.byKey(const ValueKey('source-kind-favorites')), findsNothing);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_picker_search_light.png'));
  });

  testWidgets('matches the compact dark source picker visual baseline', (tester) async {
    await open(tester, dark: true);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_picker_compact_dark.png'));
    await tester.tap(find.byKey(const Key('discovery-source-picker-more')));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_picker_menu_dark.png'));
  });

  testWidgets('jump to the current plugin and edit favorites from its menu', (tester) async {
    await open(tester, dark: true);
    await tester.drag(find.byKey(const Key('discovery-source-picker-list')), const Offset(0, -400));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_picker_locate_dark.png'));
    await tester.tap(find.byKey(const Key('discovery-source-picker-locate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('discovery-source-picker-actions-${catalog.sources.first.id}')));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_picker_favorite_dark.png'));
  });
}

Future<void> loadPickerFonts() async {
  final miSans = FontLoader('packages/novel_reader_ui/MiSans')
    ..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'));
  final icons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await Future.wait([miSans.load(), icons.load()]);
}

Future<void> pumpPickerCatalog(
  WidgetTester tester, {
  required PickerVisualCatalog catalog,
  required String selectedId,
  required List<String> pinned,
  required bool dark,
  void Function(BuildContext)? openPicker,
  Size size = const Size(768, 1496),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final current = catalog.sources.singleWhere((source) => source.id == selectedId);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bookCoverBytesLoaderAvailableProvider.overrideWithValue(true),
        bookCoverBytesProvider.overrideWith((ref, request) async => catalog.icons[request.pluginId]),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? AppTheme.dark() : AppTheme.light(),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.discoveryPagePadding, 24, AppSpacing.discoveryPagePadding, 0),
              child: DiscoveryTopBar(
                sourceName: current.displayName,
                onToggleTheme: () {},
                onSearchPressed: () {},
                showThemeToggle: false,
                onSourcePressed: () {
                  if (openPicker != null) return openPicker(context);
                  showDiscoverySourcePicker(context, sources: catalog.sources, selectedSourceId: selectedId, pinnedSourceIds: pinned);
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  final context = tester.element(find.byType(DiscoveryTopBar));
  await tester.runAsync(() => Future.wait(catalog.icons.values.map((bytes) => precacheImage(MemoryImage(bytes), context))));
  await tester.tap(find.byKey(const Key('discovery-source-selector')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('discovery-source-picker-panel')), findsOneWidget);
  expect(find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage), findsWidgets);
}
