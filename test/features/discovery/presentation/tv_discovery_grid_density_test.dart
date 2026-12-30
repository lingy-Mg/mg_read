/// TV discovery density, available width and remote row traversal.
/// Uses the full page so header/footer space participates in the checks.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/discovery/presentation/runtime_discovery_page.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_book_cover.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  testWidgets('640x360 remote focus preserves the section heading and leaves space for the focus ring', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 360);
    addTearDown(tester.view.reset);
    String? selected;
    await tester.pumpWidget(_host(scale: 1, onPressed: (content) => selected = content.id));
    await tester.pumpAndSettle();
    Finder action(int index) => find.ancestor(of: _tile(index), matching: find.byType(TvFocusable)).first;
    tester.widget<Focus>(find.descendant(of: action(0), matching: find.byType(Focus)).first).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final frame = tester.getRect(action(1));
    final tile = tester.getRect(_tile(1));
    expect(tester.getTopLeft(find.text('今日更新')).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBottomNavigation)).dy));
    expect(frame.bottom, lessThanOrEqualTo(360));
    expect(tile.left, greaterThan(frame.left));
    expect(tile.bottom, lessThan(frame.bottom));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, 'video-1');
  });
  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  for (final (size, dpr, expectedColumns) in const [
    (Size(960, 540), 1.0, 6),
    (Size(1280, 720), 1.0, 7),
    (Size(1920, 1080), 1.0, 8),
    (Size(1920, 1080), 2.0, 8),
    (Size(2560, 1440), 1.0, 9),
    (Size(3840, 2160), 1.0, 10),
  ]) {
    for (final scale in [1.0, if (size.width <= 1280) 1.6]) {
      testWidgets('TV posters fill $size at DPR $dpr text $scale and navigate by remote', (tester) async {
        tester.view.devicePixelRatio = dpr;
        tester.view.physicalSize = size * dpr;
        addTearDown(tester.view.reset);
        String? selected;
        await tester.pumpWidget(_host(scale: scale, onPressed: (content) => selected = content.id));
        await tester.pumpAndSettle();

        final first = _tile(0);
        final firstRect = tester.getRect(first);
        final covers = find.byType(DiscoveryBookCover);
        final firstRow = covers.evaluate().where((element) => tester.getTopLeft(find.byWidget(element.widget)).dy == firstRect.top);
        final columns = firstRow.length;
        expect(columns, expectedColumns);
        final grid = tester.getRect(find.byKey(const Key('runtime-discovery-cover-grid')));
        expect(grid.left, AppSpacing.widePagePadding);
        expect(grid.right, closeTo(size.width - AppSpacing.widePagePadding, 0.01));
        final poster = tester.getSize(covers.first);
        expect(poster.height / poster.width, closeTo(AppSpacing.discoveryCoverAspectRatio, 0.01));
        expect(poster.width, size.width <= 1280 ? lessThanOrEqualTo(156) : greaterThan(156));
        expect(firstRect.top, greaterThanOrEqualTo(tester.getRect(find.byType(AppBottomNavigation)).bottom));
        expect(firstRect.bottom, lessThan(size.height));
        expect(tester.getTopLeft(_tile(columns)).dy, lessThan(size.height));
        if (size.width == 1280 && scale == 1) {
          await expectLater(find.byType(RuntimeDiscoveryPage), matchesGoldenFile('goldens/tv_discovery_compact_posters.png'));
        }

        final action = find.ancestor(of: first, matching: find.byType(TvFocusable)).first;
        tester.widget<Focus>(find.descendant(of: action, matching: find.byType(Focus)).first).focusNode!.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        expect(selected, 'video-1');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        expect(selected, 'video-${columns + 1}');
        expect(find.ancestor(of: _tile(columns + 1), matching: find.byType(TvFocusable)).first.hitTestable(), findsOneWidget);
        expect(tester.getRect(_tile(columns + 1)).bottom, lessThanOrEqualTo(size.height));
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (orientation, columns, ratio) in const [
    (PluginCoverOrientation.square, 8, 1.0),
    (PluginCoverOrientation.landscape, 4, 9 / 16),
  ]) {
    testWidgets('TV $orientation covers fill the row and keep their shape', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(scale: 1, orientation: orientation, onPressed: (_) {}));
      await tester.pumpAndSettle();
      final covers = find.byType(DiscoveryBookCover);
      final poster = tester.getSize(covers.first);
      expect(poster.height / poster.width, closeTo(ratio, 0.01));
      expect(tester.getTopLeft(covers.at(columns - 1)).dy, tester.getTopLeft(covers.first).dy);
      expect(tester.getTopRight(covers.at(columns - 1)).dx, greaterThan(1920 - 50));
      expect(tester.getTopLeft(covers.at(columns)).dy, greaterThan(tester.getBottomLeft(covers.first).dy));
      expect(tester.takeException(), isNull);
    });
  }

  for (final orientation in PluginCoverOrientation.values) {
    testWidgets('TV $orientation shelf grows on large screens and accepts mouse drags and clicks', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.reset);
      String? selected;
      await tester.pumpWidget(
        _host(
          layout: PluginDiscoveryContentLayout.shelf,
          orientation: orientation,
          scale: 1,
          onPressed: (content) => selected = content.id,
        ),
      );
      await tester.pumpAndSettle();
      final covers = find.byType(DiscoveryBookCover);
      final initial = tester.getSize(covers.first);
      tester.view.physicalSize = const Size(2560, 1440);
      await tester.pumpAndSettle();
      final enlarged = tester.getSize(covers.first);
      expect(enlarged.width, greaterThan(initial.width * 1.3));
      expect(enlarged.aspectRatio, closeTo(initial.aspectRatio, .01));
      final cover = find.ancestor(of: covers.at(3), matching: find.byType(TvFocusable)).first;
      final start = tester.getCenter(cover);
      await tester.drag(cover, const Offset(-230, 0), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getCenter(cover).dx, lessThan(start.dx - 100));
      expect(selected, isNull);
      await tester.tap(cover, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(selected, 'video-3');
    });
  }

  for (final orientation in PluginCoverOrientation.values) {
    testWidgets('TV $orientation keeps the column when holding Down above a gap in the final row', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(scale: 1, orientation: orientation, onPressed: (_) {}));
      await tester.pumpAndSettle();
      final covers = find.byType(DiscoveryBookCover);
      FocusNode poster(int index) {
        final action = find.ancestor(of: covers.at(index), matching: find.byType(TvFocusable)).first;
        return tester.widget<Focus>(find.descendant(of: action, matching: find.byType(Focus)).first).focusNode!;
      }

      final columns = orientation == PluginCoverOrientation.landscape ? 4 : 8;
      final edge = 21 ~/ columns * columns - 1;
      final current = poster(edge);
      current.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(current.hasPrimaryFocus, isTrue);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(current.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(poster(edge - columns).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(current.hasPrimaryFocus, isTrue);
    });
  }

  testWidgets('holding Right at the last poster cannot jump up a row or delay the next Left', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_host(scale: 1, onPressed: (_) {}));
    await tester.pumpAndSettle();
    FocusNode poster(int index) {
      final action = find.ancestor(of: _tile(index), matching: find.byType(TvFocusable)).first;
      return tester.widget<Focus>(find.descendant(of: action, matching: find.byType(Focus)).first).focusNode!;
    }

    // The last row has five posters under two full rows of eight.
    final last = poster(20);
    last.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(last.hasPrimaryFocus, isTrue);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(last.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(poster(19).hasPrimaryFocus, isTrue);
  });

  testWidgets('TV resizing reflows the focused poster and uses the new row length', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    String? selected;
    await tester.pumpWidget(_host(scale: 1, onPressed: (content) => selected = content.id));
    await tester.pumpAndSettle();
    final action = find.ancestor(of: _tile(7), matching: find.byType(TvFocusable)).first;
    tester.widget<Focus>(find.descendant(of: action, matching: find.byType(Focus)).first).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_tile(7)).dy, greaterThan(tester.getBottomLeft(_tile(0)).dy));
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pumpAndSettle();
    expect(tester.getTopRight(_tile(7)).dx, greaterThan(1850));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(selected, 'video-7');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(selected, 'video-15');
  });

  testWidgets('ordinary discovery keeps its four-column layout and maximum page width', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_host(tvMode: false, scale: 1, onPressed: (_) {}));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_tile(3)).dy, tester.getTopLeft(_tile(0)).dy);
    expect(tester.getTopLeft(_tile(4)).dy, greaterThan(tester.getTopLeft(_tile(0)).dy));
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    await tester.pumpAndSettle();
    final grid = tester.getRect(find.byKey(const Key('runtime-discovery-cover-grid')));
    expect(grid.width, closeTo(AppSpacing.contentMaxWidth - 2 * AppSpacing.widePagePadding, 0.01));
    expect(grid.center.dx, closeTo(960, 0.01));
    expect(tester.takeException(), isNull);
  });
}

Finder _tile(int index) => find.byKey(ValueKey('runtime-discovery-cover-video-$index'));

Widget _host({
  bool tvMode = true,
  PluginDiscoveryContentLayout layout = PluginDiscoveryContentLayout.coverGrid,
  PluginCoverOrientation orientation = PluginCoverOrientation.portrait,
  required double scale,
  required ValueChanged<PluginContentSummary> onPressed,
}) => ProviderScope(
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: tvMode ? appTvTheme(AppTheme.dark()) : AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: TvModeScope(
        enabled: tvMode,
        onChanged: (_) {},
        child: TvRemoteShortcuts(child: child!),
      ),
    ),
    home: RuntimeDiscoveryPage(
      result: PluginDiscoveryDocumentResult(
        pluginId: 'video',
        sourceName: '影视测试源',
        document: PluginDiscoveryDocument(
          components: [
            PluginDiscoverySectionComponent(
              id: 'today',
              title: '今日更新',
              subtitle: '近期更新的影片',
              children: [
                PluginDiscoveryContentCollectionComponent(
                  id: 'posters',
                  layout: layout,
                  items: List.generate(
                    21,
                    (index) => PluginDiscoveryContentItem(
                      content: PluginContentSummary(
                        id: 'video-$index',
                        title: '影片 ${index + 1}',
                        contentKind: PluginContentKind.video,
                        coverOrientation: orientation,
                        author: null,
                        url: null,
                        coverUrl: null,
                        description: null,
                        language: null,
                        status: PluginContentStatus.ongoing,
                        access: PluginAccessKind.unknown,
                        wordCount: null,
                        chapterCount: null,
                        publishedAt: null,
                        updatedAt: null,
                        latestChapter: null,
                        categories: const [],
                        tags: const [],
                        attributes: const [],
                      ),
                      rank: null,
                      metric: null,
                      recommendation: null,
                    ),
                  ),
                  continuation: null,
                ),
              ],
            ),
          ],
        ),
      ),
      onDestinationRequested: (_) {},
      onSearchRequested: () {},
      onSourcePressed: () {},
      onTabSelected: (_) {},
      onCategorySelected: (_) {},
      onContentPressed: onPressed,
      onRefreshRequested: () {},
      onLoadMore: (_) {},
      canNavigateBack: false,
      onBackRequested: () {},
      loadingCollectionId: null,
    ),
  ),
);
