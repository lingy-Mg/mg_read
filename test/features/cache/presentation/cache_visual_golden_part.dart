/// 使用正式布局，只有缓存数据和连接由测试替身提供。
part of 'cache_management_page_test.dart';

Widget _cachePreview({
  bool dark = false,
  bool tv = false,
  double scale = 1,
  _CoverCacheGateway? covers,
  _MangaImageCacheGateway? manga,
  _DatabaseCacheGateway? database,
  bool populated = false,
}) => ProviderScope(
  overrides: [
    coverCacheGatewayProvider.overrideWithValue(covers ?? _CoverCacheGateway()),
    mangaImageCacheGatewayProvider.overrideWithValue(manga ?? _MangaImageCacheGateway()),
    databaseCacheGatewayProvider.overrideWithValue(database ?? _DatabaseCacheGateway()),
    pluginCacheGatewayProvider.overrideWithValue(const _PluginCacheGateway()),
    pluginRuntimeConnectionProvider.overrideWith(
      (ref) async => PluginRuntimeConnection(
        isHealthy: true,
        nodeVersion: 'test',
        runtimeVersion: 'test',
        plugins: [
          if (populated)
            const PluginRuntimePlugin(
              activeVersion: '1',
              contentKinds: ['novel'],
              displayName: '测试书源',
              enabled: true,
              id: 'org.mgread.fixture',
              name: 'fixture',
              pendingVersion: null,
              status: 'active',
            ),
        ],
      ),
    ),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: dark ? AppTheme.dark() : AppTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: TvModeScope(
        enabled: tv,
        onChanged: (_) {},
        child: TvRemoteShortcuts(child: child!),
      ),
    ),
    home: CacheManagementPage(onBackRequested: () {}, onDestinationRequested: (_) {}, onVideoDownloadsRequested: populated ? () {} : null),
  ),
);

void _registerCacheVisualGoldens() {
  for (final dark in [false, true]) {
    testWidgets('production cache top and image sections ${dark ? 'dark' : 'light'}', (tester) async {
      await loadVisualEvidenceFonts();
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_cachePreview(dark: dark));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
      expect(tester.takeException(), isNull);
      final variant = dark ? 'dark' : 'light';
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/cache_management_${variant}_top.png'));
      await tester.tap(find.byKey(const Key('manga-image-cache-details')));
      await tester.pumpAndSettle();
      expect(find.text('漫画甲'), findsOneWidget);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/cache_management_${variant}_images.png'));
    });
  }

  for (final narrow in [false, true]) {
    testWidgets('file selection and size review on a small phone narrow=$narrow', (tester) async {
      await loadVisualEvidenceFonts();
      tester.view.physicalSize = narrow ? const Size(320, 640) : const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_cachePreview(populated: true, scale: narrow ? 1.6 : 1, dark: narrow));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (!narrow) {
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/cache_management_phone.png'));
      }
      await tester.tap(find.byKey(const Key('cache-choose')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('cache-choose-confirm')).hitTestable(), findsOneWidget);
      if (!narrow) {
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/cache_management_selection.png'));
      }
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cache-choose-confirm')), findsNothing);
    });
  }
}
