import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/presentation/source_video_downloads_page.dart';
import 'package:mg_read/shared/presentation/widgets/app_cover_image.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

void main() {
  testWidgets('queues the selected episode and cancels it from the download list', (tester) async {
    final support = (await tester.runAsync(() => Directory.systemTemp.createTemp('mgread-video-download-ui-')))!;
    final cache = SourceVideoCache(supportDirectory: () async => support);
    addTearDown(() async {
      cache.dispose();
      await support.delete(recursive: true);
    });
    await tester.runAsync(() => cache.ready);

    const key = (pluginId: 'video-test', contentId: 'series', groupId: 'season', episodeId: 'episode-1');
    final resolution = Completer<VideoEpisode>();
    var resolutionRequests = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sourceVideoCacheProvider.overrideWithValue(cache)],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSourceVideoDownloadActions(
                  context,
                  cache: cache,
                  key: key,
                  title: '测试剧集',
                  episodeTitle: '第 1 集',
                  resolve: () {
                    resolutionRequests++;
                    return resolution.future;
                  },
                ),
                child: const Text('打开下载菜单'),
              ),
            ),
          ),
        ),
      ),
    );

    await _tap(tester, '打开下载菜单');
    await _tap(tester, '下载此集');
    expect(resolutionRequests, 1);
    expect(cache.entryOf(key)?.status, SourceVideoCacheStatus.downloading);

    await _tap(tester, '打开下载菜单');
    expect(find.textContaining('下载中'), findsOneWidget);
    await _tap(tester, '下载列表');
    expect(find.text('测试剧集'), findsOneWidget);
    expect(find.text('第 1 集'), findsOneWidget);

    await _tap(tester, '取消下载');
    expect(find.text('暂无下载的视频'), findsOneWidget);
    expect(cache.entryOf(key), isNull);
  });

  testWidgets('plays a completed episode and confirms deletion from its menu', (tester) async {
    const key = (pluginId: 'source', contentId: 'series', groupId: 'season', episodeId: '02');
    const title = '测试剧集';
    final cache = (await tester.runAsync(() async {
      final support = await Directory.systemTemp.createTemp('mgread-video-download-card-');
      final cache = SourceVideoCache(supportDirectory: () async => support);
      addTearDown(() async {
        cache.dispose();
        await support.delete(recursive: true);
      });
      final name = sha256.convert(utf8.encode(jsonEncode([key.pluginId, key.contentId, key.groupId, key.episodeId])));
      final folder = await Directory('${support.path}/video-downloads/$name').create(recursive: true);
      await File('${folder.path}/video.mp4').writeAsBytes([1, 2, 3]);
      await File('${folder.path}/entry.json').writeAsString(
        jsonEncode({
          'version': 1,
          'pluginId': key.pluginId,
          'contentId': key.contentId,
          'groupId': key.groupId,
          'episodeId': key.episodeId,
          'title': title,
          'episodeTitle': '播放$title 第02集',
          'updatedAt': '2026-11-22T05:00:00Z',
          'bytes': 3,
          'media': 'video.mp4',
          'mime': 'video/mp4',
        }),
      );
      await cache.ready;
      return cache;
    }))!;
    SourceVideoCacheKey? played;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sourceVideoCacheProvider.overrideWithValue(cache)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: SourceVideoDownloadsPage(
            onPlay: (_, entry) async {
              played = entry.key;
            },
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('第02集'), findsOneWidget);
    expect(find.text('1 集已下载'), findsOneWidget);
    expect(find.byType(AppCoverImage), findsOneWidget);
    expect(find.text('删除缓存'), findsNothing);
    await _tap(tester, '离线播放');
    expect(played, key);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await _tap(tester, '删除缓存');
    expect(find.text('删除此集缓存？'), findsOneWidget);
    await _tap(tester, '取消');
    expect(cache.entries.single.key, key);

    await tester.runAsync(() => tester.tap(find.byTooltip('更多操作')));
    await tester.pumpAndSettle();
    await _tap(tester, '删除缓存');
    await tester.runAsync(() async {
      final removed = Completer<void>();
      void onCacheChanged() {
        if (cache.entries.isEmpty && !removed.isCompleted) removed.complete();
      }

      cache.addListener(onCacheChanged);
      try {
        await tester.tap(find.text('删除'));
        await removed.future.timeout(const Duration(seconds: 5));
      } finally {
        cache.removeListener(onCacheChanged);
      }
    });
    await tester.pumpAndSettle();
    expect(cache.entries, isEmpty);
    expect(find.text('暂无下载的视频'), findsOneWidget);
  });
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.runAsync(() => tester.tap(find.text(label)));
  await tester.pumpAndSettle();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}
