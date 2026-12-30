import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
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
    expect(find.text('继续观看'), findsNothing);
    expect(find.text('暂停下载'), findsNothing);
    expect(find.byTooltip('BT 网络设置'), findsNothing);

    await _tap(tester, '取消下载');
    expect(find.text('暂无下载的视频'), findsOneWidget);
    expect(cache.entryOf(key), isNull);
  });

  testWidgets('queued and active BT downloads are playable by identity before the offline file is published', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final support = (await tester.runAsync(() => Directory.systemTemp.createTemp('mgread-bt-download-ui-')))!;
    final cache = SourceVideoCache(supportDirectory: () async => support, parallelDownloads: 1);
    addTearDown(() async {
      cache.dispose();
      await support.delete(recursive: true);
    });
    await tester.runAsync(() => cache.ready);
    final session = (await tester.runAsync(() async => _TransferSession()))!;
    final active = (pluginId: torrentVideoDownloadSource, contentId: session.id, groupId: 'files', episodeId: '5');
    final queued = (pluginId: torrentVideoDownloadSource, contentId: session.id, groupId: 'files', episodeId: '9');
    await tester.runAsync(() async {
      await cache.enqueueTorrent(session, session.files.first, '视频 5');
      await session.started.future.timeout(const Duration(seconds: 5));
      await cache.enqueueTorrent(session, session.files.last, '视频 9');
    });
    final played = <SourceVideoCacheKey>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sourceVideoCacheProvider.overrideWithValue(cache)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: SourceVideoDownloadsPage(
            onPlay: (_, entry) async {
              played.add(entry.key);
            },
            onPlayTorrent: (_, _, _) async {},
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(cache.entryOf(active)?.status, SourceVideoCacheStatus.downloading);
    expect(cache.entryOf(queued)?.status, SourceVideoCacheStatus.queued);
    expect(find.textContaining('25% · 1.0 KB / 4.0 KB'), findsOneWidget);
    expect(find.textContaining('↓ 2.0 KB/s   ↑ 1.0 KB/s   3 个节点'), findsOneWidget);
    expect(find.byTooltip('已上传 4.0 KB'), findsOneWidget);
    expect(find.text('等待下载'), findsOneWidget);
    expect(find.text('离线播放'), findsNothing);
    expect(find.text('取消下载'), findsNothing);
    await tester.tap(find.descendant(of: find.byKey(ValueKey(queued)), matching: find.byTooltip('更多操作')));
    await tester.pumpAndSettle();
    expect(find.text('取消下载'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(cache.entryOf(queued), isNotNull);
    expect(find.text('暂停下载'), findsNWidgets(2));
    expect(find.byTooltip('BT 网络设置'), findsOneWidget);
    expect(find.byTooltip('磁力链接与 BT 种子'), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final key in [queued, active]) {
      final button = find.descendant(of: find.byKey(ValueKey(key)), matching: find.text('继续观看'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(played, [queued, active]);
    Future<void> changeQueued({required bool pause}) async {
      final action = find.descendant(of: find.byKey(ValueKey(queued)), matching: find.text(pause ? '暂停下载' : '继续下载'));
      await tester.ensureVisible(action);
      await tester.runAsync(() async {
        final done = Completer<void>();
        void changed() {
          if (cache.entryOf(queued)?.paused == pause && !done.isCompleted) done.complete();
        }

        cache.addListener(changed);
        try {
          await tester.tap(action);
          await done.future.timeout(const Duration(seconds: 5));
        } finally {
          cache.removeListener(changed);
        }
      });
      await tester.pumpAndSettle();
    }

    await changeQueued(pause: true);
    expect(find.textContaining('已暂停'), findsOneWidget);
    expect(find.text('继续观看'), findsNWidgets(2));
    expect(find.text('继续下载'), findsOneWidget);
    await changeQueued(pause: false);
    expect(find.text('等待下载'), findsOneWidget);
    expect(find.text('继续下载'), findsNothing);
    await tester.runAsync(() async {
      await cache.remove(queued);
      await cache.remove(active);
    });
    await tester.pumpAndSettle();
    expect(find.text('暂无下载的视频'), findsOneWidget);
  });

  testWidgets('an interrupted BT task exposes retry and removal without offering an incomplete offline video', (tester) async {
    final support = (await tester.runAsync(() => Directory.systemTemp.createTemp('mgread-bt-retry-ui-')))!;
    final cache = SourceVideoCache(supportDirectory: () async => support);
    addTearDown(() async {
      cache.dispose();
      await support.delete(recursive: true);
    });
    await tester.runAsync(
      () => cache.downloadFile(
        key: (pluginId: torrentVideoDownloadSource, contentId: 'bt-test', groupId: 'files', episodeId: '3'),
        title: '测试缓存',
        episodeTitle: 'episode3.mkv',
        transfer: (_, _, _) async => throw const SourceVideoCacheException('磁盘空间不足。'),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sourceVideoCacheProvider.overrideWithValue(cache)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: SourceVideoDownloadsPage(onPlay: (_, _) async {}),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('磁盘空间不足。'), findsOneWidget);
    expect(find.text('重试下载'), findsOneWidget);
    expect(find.text('继续观看'), findsOneWidget);
    expect(find.text('离线播放'), findsNothing);
    expect(find.text('暂停下载'), findsNothing);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    expect(find.text('移除任务'), findsOneWidget);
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

class _TransferSession extends Fake implements TorrentVideoSession {
  @override
  Future<void> get stopped => Future<void>.value();

  final started = Completer<void>();
  @override
  final String id = 'bt-${'a' * 64}';
  @override
  String get title => '测试视频';
  @override
  bool get publicTrackers => false;
  @override
  final files = const [TorrentVideoFile(index: 5, path: '5.mp4', size: 4096), TorrentVideoFile(index: 9, path: '9.mp4', size: 4096)];
  @override
  final stats = ValueNotifier(const TorrentVideoStats(bytesPerSecond: 2048, peers: 3, uploadedBytes: 4096, uploadBytesPerSecond: 1024));

  @override
  Future<Uint8List> restartMetadata() async => Uint8List.fromList([1]);

  @override
  Future<void> withDownload(Future<void> Function(TorrentFileSaver save) run) => run((_, _, progress, cancellation, _) async {
    progress(1024);
    if (!started.isCompleted) started.complete();
    await cancellation;
    throw const TorrentVideoException('已取消。');
  });
}
