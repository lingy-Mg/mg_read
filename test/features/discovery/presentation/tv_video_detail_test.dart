/// TV detail layout and remote action coverage without source/network IO.
library;

import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import '../../../support/tv_media_test_fixture.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

void main() {
  testWidgets('TV lets the remote choose the BT release before playback', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final release = PluginChapterSummary(
      id: 'btih:0123456789abcdef0123456789abcdef01234567',
      title: '1080p · 合集',
      order: 0,
      url: null,
      volumeTitle: '磁力资源',
      wordCount: null,
      updatedAt: null,
      isLocked: false,
      attributes: const [],
    );
    String? selected;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: appTvTheme(AppTheme.dark()),
          builder: (_, child) => TvModeScope(
            enabled: true,
            onChanged: (_) {},
            child: TvRemoteShortcuts(child: child!),
          ),
          home: TvDetailFixtureEntry(
            catalog: PluginChaptersResult(
              pluginId: 'tv-fixture',
              sourceName: '影视测试源',
              items: [release],
              groups: [
                PluginMediaGroup(id: 'mgread.btih.v1', title: '磁力资源', order: 0, episodes: [release]),
              ],
            ),
            onPlay: ({required detail, required firstCatalogPage, required chapter}) async => selected = chapter.id,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(find.text('开始播放'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, release.id);
  });

  for (final wideHero in [false, true]) {
    testWidgets('TV hero (wide=$wideHero) and recommendation keep decoded proportions with an incorrect source hint', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<PluginContentSummary> cover(String id, int w, int h) async {
        final bytes = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
          final picture = recorder.endRecording();
          final image = await picture.toImage(w, h);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          picture.dispose();
          return bytes!.buffer.asUint8List();
        });
        return PluginContentSummary(
          id: id,
          title: id,
          contentKind: PluginContentKind.video,
          coverBytes: bytes!,
          coverOrientation: PluginCoverOrientation.square,
          url: null,
          coverUrl: null,
          description: null,
          author: null,
          language: null,
          status: PluginContentStatus.unknown,
          access: PluginAccessKind.free,
          wordCount: null,
          chapterCount: null,
          publishedAt: null,
          updatedAt: null,
          latestChapter: null,
          categories: const [],
          tags: const [],
          attributes: const [],
        );
      }

      final portrait = await cover('海报', 90, 140);
      final landscape = await cover('横幅', 160, 90);
      final main = wideHero ? landscape : portrait;
      final other = wideHero ? portrait : landscape;
      final detail = PluginContentDetail(pluginId: 'tv-fixture', sourceName: '测试源', summary: main, aliases: const [], catalogUrl: null);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: appTvTheme(AppTheme.dark()),
            builder: (_, child) => TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSourceContentDetailSheet(
                  context,
                  gateway: TvDetailFixtureGateway(),
                  pluginId: detail.pluginId,
                  id: main.id,
                  initialDetail: detail,
                  initialCatalog: tvCatalogFixture,
                  refreshInitialContent: false,
                  relatedContents: [other],
                  onRecommendationRequested: (_) async {},
                ),
                child: const Text('打开详情'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开详情'));
      await tester.pump();
      final hero = find.byKey(const Key('tv-video-detail-summary'));
      final card = find.byKey(ValueKey('tv-detail-recommendation-${other.id}'));
      // ImageDescriptor and the first decoded frame complete on the engine's clock.
      for (var frame = 0; frame < 50; frame++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
        final decoded = tester.widgetList<RawImage>(find.byType(RawImage));
        if (decoded.length == 3 && decoded.every((image) => image.image != null) && !tester.binding.hasScheduledFrame) break;
      }
      double displayedRatio(Finder region) {
        final image = find.descendant(of: region, matching: find.byType(RawImage)).last;
        expect(tester.widget<RawImage>(image).image, isNotNull);
        return tester.getRect(image).size.aspectRatio;
      }

      expect(displayedRatio(hero), closeTo(wideHero ? 160 / 90 : 90 / 140, .01));
      expect(displayedRatio(card), closeTo(wideHero ? 90 / 140 : 160 / 90, .01));
    });
  }

  for (final grouped in [true, false]) {
    testWidgets('expanding a long catalog (grouped=$grouped) focuses the first new episode', (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final group = PluginMediaGroup(
        id: 'long',
        title: '长剧',
        order: 0,
        episodes: [
          for (var i = 0; i < 60; i++)
            PluginChapterSummary(
              id: 'ep-$i',
              title: '第${i + 1}集',
              order: i,
              url: null,
              volumeTitle: null,
              wordCount: null,
              updatedAt: null,
              isLocked: false,
              attributes: const [],
            ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: appTvTheme(AppTheme.dark()),
            builder: (_, child) => TvModeScope(
              enabled: true,
              onChanged: (_) {},
              child: TvRemoteShortcuts(child: child!),
            ),
            home: TvDetailFixtureEntry(
              catalog: PluginChaptersResult(
                pluginId: 'tv-fixture',
                sourceName: '影视测试源',
                items: group.episodes,
                groups: grouped ? [group] : const [],
              ),
              onPlay: ({required detail, required firstCatalogPage, required chapter}) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final moreKey = Key(grouped ? 'source-detail-load-more-group-episodes' : 'source-detail-load-more-chapters');
      final groupId = grouped ? 'long' : 'default';
      for (final id in ['ep-24', 'ep-48']) {
        final more = find.byKey(moreKey);
        await tester.ensureVisible(more);
        await tester.pumpAndSettle();
        Focus.of(tester.element(find.descendant(of: more, matching: find.byType(Text)))).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        final newEpisode = find.byKey(ValueKey('source-detail-episode-$groupId-$id'));
        expect(newEpisode.hitTestable(), findsOneWidget);
        expect(
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>()?.key,
          ValueKey('source-detail-episode-$groupId-$id'),
        );
      }
      expect(find.byKey(moreKey), findsNothing);
    });
  }

  testWidgets('TV favorite removal can be cancelled and confirmed with remote buttons', (tester) async {
    var removed = 0;
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: appTvTheme(AppTheme.dark()),
          builder: (_, child) => TvModeScope(
            enabled: true,
            onChanged: (_) {},
            child: TvRemoteShortcuts(child: child!),
          ),
          home: TvDetailFixtureEntry(
            onPlay: ({required detail, required firstCatalogPage, required chapter}) async {},
            onSave: (_, _) async {},
            onRemove: () async {
              removed++;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('加入收藏'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('移出收藏'), findsOneWidget);
    // Disabled-during-save controls may return focus to the scope. Restore the
    // known action to exercise the confirmation's own directional traversal.
    final label = find.text('移出收藏');
    Focus.of(tester.element(label)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('删除书籍'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(removed, 0);
    Focus.of(tester.element(find.text('移出收藏'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(removed, 1);
    expect(find.text('加入收藏'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  for (final (size, scale) in const [(Size(960, 540), 1.0), (Size(640, 360), 1.0), (Size(640, 360), 1.6)]) {
    testWidgets('TV video detail offers compact viewing actions at $size scale $scale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      String? episode;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: appTvTheme(AppTheme.dark(), viewport: size),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: TvModeScope(
                enabled: true,
                onChanged: (_) {},
                child: TvRemoteShortcuts(child: child!),
              ),
            ),
            home: TvDetailFixtureEntry(
              onPlay: ({required detail, required firstCatalogPage, required chapter}) async => episode = chapter.id,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tv-video-detail-summary')), findsOneWidget);
      if (scale == 1) {
        final last = find.byKey(const ValueKey('source-detail-episode-a-a-11'));
        expect(tester.getRect(last).bottom, lessThanOrEqualTo(size.height));
      }
      expect(find.text('字数'), findsNothing);
      expect(find.textContaining('作者未知'), findsNothing);
      expect(find.text('加入收藏'), findsOneWidget);
      expect(find.byKey(const Key('source-detail-start-reading')).hitTestable(), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>()?.key,
        const Key('source-detail-start-reading'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(episode, 'a-0');
      if (size.width == 960) {
        await expectLater(find.byKey(const Key('source-content-detail-sheet')), matchesGoldenFile('goldens/tv_video_detail.png'));
      }
      // Move across the hero actions, then down through the group tabs to an episode.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        final focused = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>();
        if (focused?.key.toString().contains('source-detail-episode-') == true) break;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      // The grid adapts to width and text scale. Select the actual focused episode.
      final focused = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>();
      expect(focused?.key.toString(), contains('source-detail-episode-'));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(episode, startsWith('a-'));
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tv-video-detail-summary')), findsNothing);
    });
  }
}
