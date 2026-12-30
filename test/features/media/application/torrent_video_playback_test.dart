/// Exercises the real player controls against a test backend and persisted
/// positions against a temporary app database. No public swarm is contacted.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/media/application/source_video_cache.dart';
import 'package:mg_read/features/media/application/source_video_player_launcher.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import '../../../support/tv_media_test_fixture.dart';

void main() {
  testWidgets('BT speed follows the worker through preparation, playback and release', (tester) async {
    final session = _DownloadSession();
    final source = TorrentVideoDataSource(session);
    Future<void> show(bool preparing) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TorrentNetworkStats(source: source, preparing: preparing),
        ),
      ),
    );
    await show(true);
    expect(find.textContaining('下载'), findsNothing);
    await source.loadEpisode(session.id, groupId: 'files', episodeId: '2');
    await tester.pump();
    expect(find.textContaining('等待节点'), findsOneWidget);
    session.stats.value = const TorrentVideoStats(knownPeers: 0, connectedSeeds: 0);
    await tester.pump();
    expect(find.textContaining('正在寻找节点'), findsOneWidget);
    session.stats.value = const TorrentVideoStats(knownPeers: 12, connectedSeeds: 0);
    await tester.pump();
    expect(find.textContaining('正在连接节点'), findsOneWidget);
    session.stats.value = const TorrentVideoStats(bytesPerSecond: 1536, peers: 3, knownPeers: 12, connectedSeeds: 1);
    await tester.pump();
    expect(find.textContaining('下载 1.5 KB/s · 等待首片完成'), findsOneWidget);
    expect(find.textContaining('已连接 3/12 · 做种 1'), findsOneWidget);
    session.stats.value = const TorrentVideoStats(firstPieceReady: true, peers: 3, requestingPeers: 2, bufferedBytes: 4194304);
    await tester.pump();
    expect(find.textContaining('首片已就绪'), findsOneWidget);
    await show(false);
    expect(find.textContaining('连续预取 4.0 MB · 请求节点 2'), findsOneWidget);
    expect(session.opened, [2]);
    await source.dispose();
    await tester.pump();
    expect(find.textContaining('下载'), findsNothing);
    session.stats.dispose();
  });

  group('full BT download', () {
    late Directory root;
    late SourceVideoCache cache;
    late _DownloadSession session;
    late TorrentVideoDataSource source;
    Future<VideoEpisode> select(TorrentVideoDataSource data) => data.loadEpisode(session.id, groupId: 'files', episodeId: '2');

    setUp(() async {
      root = await Directory.systemTemp.createTemp('mg-bt-download-');
      cache = SourceVideoCache(supportDirectory: () async => root);
      session = _DownloadSession();
      source = TorrentVideoDataSource(session, cache: cache, autoDownload: true);
    });
    tearDown(() async {
      await source.dispose();
      cache.dispose();
      await root.delete(recursive: true);
    });

    test('only selected files are enqueued, duplicates share work and finished files survive restart', () async {
      await source.load(session.id);
      await select(TorrentVideoDataSource(session, cache: cache));
      expect(cache.entries, isEmpty);
      expect((await select(source)).uri, startsWith('http://127.0.0.1'));
      await session.started.future;
      await select(source);
      final key = cache.entries.single.key;
      expect(key.episodeId, '2');
      expect(await cache.findPlaybackUri(key), isNull);
      expect(session.saving, [2]);
      session.release.complete();
      await Future.wait(session.jobs);
      expect(cache.entries.single.status, SourceVideoCacheStatus.completed);
      expect(cache.entries.single.receivedBytes, 2000);
      final reopened = SourceVideoCache(supportDirectory: () async => root);
      addTearDown(reopened.dispose);
      session.opened.clear();
      final episode = await select(TorrentVideoDataSource(session, cache: reopened));
      expect(session.opened, isEmpty);
      final saved = File.fromUri(Uri.parse(episode.uri!));
      expect(await saved.readAsBytes(), List.filled(2000, 42));
      await reopened.withExportFile(key, (file, name, mime) async {
        expect(name, endsWith('film.mp4'));
        expect(mime, 'video/mp4');
      });
      await reopened.remove(key);
      expect(await saved.exists(), isFalse);
    });

    test('opening a fully restored job waits for local publication without starting a new stream', () async {
      session.reportProgress = false;
      await cacheTorrentVideo(cache, session, session.files.last);
      await session.started.future;
      final key = cache.entries.single.key;
      final opening = cache.watchTorrent(key, (_, _) async => fail('No network stream should be started'));
      session.release.complete();
      expect(await opening, isFalse);
      expect(cache.entryOf(key)?.status, SourceVideoCacheStatus.completed);
      expect((await cache.findPlaybackUri(key))?.scheme, 'file');
      await Future.wait(session.jobs);
    });

    test('switching to a restored download borrows its worker through completion and then prefers the file', () async {
      await cacheTorrentVideo(cache, session, session.files.last);
      await session.started.future;
      cache.dispose();
      await Future.wait(session.jobs);
      final restored = _DownloadSession();
      cache = SourceVideoCache(supportDirectory: () async => root, createTorrent: (_) => restored);
      await cache.ready;
      await restored.started.future;
      final original = _DownloadSession();
      source = TorrentVideoDataSource(original, cache: cache);
      Future<VideoEpisode> first() => source.loadEpisode(original.id, groupId: 'files', episodeId: '9');
      await first();
      expect(source.activeSession, same(original));
      await select(source);
      expect(original.opened, [9]);
      expect(restored.opened, [2]);
      expect(source.activeSession, same(restored));
      expect(restored.viewers, 1);
      restored.release.complete();
      await Future.wait(restored.jobs);
      final key = cache.entries.single.key;
      final ready = Completer<void>();
      void check() {
        if (cache.entryOf(key)?.status == SourceVideoCacheStatus.completed && !ready.isCompleted) ready.complete();
      }

      cache.addListener(check);
      check();
      await ready.future.timeout(const Duration(seconds: 5));
      cache.removeListener(check);
      expect(restored.viewers, 1);
      await first();
      expect(restored.viewers, 0);
      expect(source.activeSession, same(original));
      expect((await select(source)).uri, startsWith('file:'));
      expect(source.activeSession, isNull);
      expect(original.opened, [9, 9]);
      expect(restored.opened, [2]);
    });

    test('leaving a borrowed episode releases the player without cancelling the download', () async {
      final other = _DownloadSession();
      await cacheTorrentVideo(cache, other, other.files.last);
      await other.started.future;
      await select(source);
      expect(other.viewers, 1);
      expect(session.opened, isEmpty);
      expect(session.saving, isEmpty);
      await source.dispose();
      expect(other.viewers, 0);
      expect(other.cancelled, isFalse);
      await cache.remove(cache.entries.single.key);
    });

    test('automatic saving starts the current episode even when the background queue is full', () async {
      cache.dispose();
      cache = SourceVideoCache(supportDirectory: () async => root, parallelDownloads: 1);
      source = TorrentVideoDataSource(session, cache: cache, autoDownload: true);
      final background = _DownloadSession();
      await cacheTorrentVideo(cache, background, background.files.first);
      await background.started.future;
      await select(source);
      await session.started.future.timeout(const Duration(seconds: 5));
      expect(session.saving, [2]);
      expect(background.saving, [9]);
      expect(background.cancelled, isFalse);
      for (final entry in cache.entries) {
        await cache.remove(entry.key);
      }
    });

    test('cancelling in video downloads releases the writer and discards staging', () async {
      await select(source);
      await session.started.future;
      await cache.remove(cache.entries.single.key);
      await Future.wait(session.jobs);
      expect(cache.entries, isEmpty);
      expect(session.cancelled, isTrue);
      expect(await root.list(recursive: true).where((file) => file is File).isEmpty, isTrue);
    });

    test('prefetch persists before playback, restarts automatically and lends one active session to the player', () async {
      await cacheTorrentVideo(cache, session, session.files.last);
      await session.started.future;
      final key = cache.entries.single.key;
      expect(session.opened, isEmpty);
      cache.dispose();
      await Future.wait(session.jobs);
      final next = _DownloadSession();
      cache = SourceVideoCache(
        supportDirectory: () async => root,
        createTorrent: (trackers) {
          expect(trackers, isTrue);
          return next;
        },
      );
      await cache.ready;
      await next.started.future;
      expect(next.restored, isTrue);
      expect(next.saving, [2]);
      expect(
        await cache.watchTorrent(key, (worker, file) async {
          expect(worker, same(next));
          expect(file.index, 2);
          await worker.play(file.index);
        }),
        isTrue,
      );
      expect(next.opened, [2]);
      expect(cache.entries.single.receivedBytes, 800);
      await cache.remove(key);
      expect(cache.entries, isEmpty);
    });

    test('paused and waiting tasks survive shutdown, cancellation does not resurrect them', () async {
      cache.dispose();
      cache = SourceVideoCache(supportDirectory: () async => root, parallelDownloads: 1);
      await cacheTorrentVideo(cache, session, session.files.last);
      await session.started.future;
      await cacheTorrentVideo(cache, session, session.files.first);
      expect(session.saving, [2]);
      final key = cache.entries.firstWhere((e) => e.key.episodeId == '2').key;
      final waiting = cache.entries.firstWhere((e) => e.key.episodeId == '9').key;
      await cache.pauseTorrent(waiting);
      await cache.pauseTorrent(key);
      expect(cache.entries.every((e) => e.paused), isTrue);
      cache.dispose();
      await Future.wait(session.jobs);
      final next = _DownloadSession();
      cache = SourceVideoCache(supportDirectory: () async => root, createTorrent: (_) => next);
      await cache.ready;
      expect(cache.entries, hasLength(2));
      expect(cache.entryOf(key)?.receivedBytes, 800);
      expect(next.saving, isEmpty);
      await cache.retryTorrent(key);
      await next.started.future;
      expect(next.saving, [2]);
      await cache.remove(key);
      await cache.remove(waiting);
      cache.dispose();
      cache = SourceVideoCache(supportDirectory: () async => root);
      await cache.ready;
      expect(cache.entries, isEmpty);
    });

    test('a video proxy prevents direct connections on startup and retry', () async {
      await cacheTorrentVideo(cache, session, session.files.last);
      await session.started.future;
      final key = cache.entries.single.key;
      cache.dispose();
      await Future.wait(session.jobs);
      final next = _DownloadSession();
      cache = SourceVideoCache(supportDirectory: () async => root, createTorrent: (_) => next, videoProxyEnabled: () => true);
      await cache.ready;
      await expectLater(cache.retryTorrent(key), throwsA(isA<SourceVideoCacheException>()));
      expect(next.restored, isFalse);
      expect(next.saving, isEmpty);
      await cache.remove(key);
    });

    test('truncated output never becomes available for offline playback', () async {
      session.length = 1999;
      await select(source);
      await session.started.future;
      session.release.complete();
      await Future.wait(session.jobs);
      expect(cache.entries.single.status, SourceVideoCacheStatus.failed);
      expect(await cache.findPlaybackUri(cache.entries.single.key), isNull);
    });
  });

  testWidgets('BT prefetch follows rate and duration, excluding stale episode snapshots and repeated positions', (tester) async {
    final session = _PrefetchSession();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    final source = TorrentVideoDataSource(session);
    addTearDown(source.dispose);
    final monitor = TorrentPlaybackPrefetch.forSource(controller, source);
    final backend = _PrefetchBackend();
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerView(
          contentId: session.id,
          dataSource: source,
          stateStore: TvFixtureVideoStore(),
          controller: controller,
          observer: monitor,
          backendFactory: () => backend,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(session.updates, [(9, 24, 1.0)]);
    await controller.seek(const Duration(minutes: 6));
    await controller.setRate(1.5);
    await controller.seek(const Duration(minutes: 7));
    expect(session.updates, [(9, 24, 1.0), (9, 24, 1.5)]);

    final switching = controller.selectEpisode(controller.snapshot.activeGroupId!, '2');
    await tester.pump();
    expect(controller.snapshot.activeEpisodeId, '2');
    // The backend still reports the old file while the new URL resolves.
    expect(backend.state.value.duration, const Duration(minutes: 24));
    expect(controller.snapshot.duration, Duration.zero);
    backend.state.value = backend.state.value.copyWith(duration: const Duration(minutes: 25));
    expect(controller.snapshot.duration, Duration.zero);
    expect(session.updates, hasLength(2));
    session.proceed.complete();
    await switching;
    await tester.pumpAndSettle();
    expect(session.updates, [(9, 24, 1.0), (9, 24, 1.5), (2, 48, 1.5)]);
    monitor.dispose();
    await controller.setRate(2);
    expect(session.updates, hasLength(3));
  });

  test('catalog is metadata only, preserves file indices and distinguishes duplicate leaf names', () async {
    final session = _Session();
    final source = TorrentVideoDataSource(session);
    final group = (await source.load(session.id)).groups.single;
    expect(group.episodes.map((episode) => episode.id), ['9', '2']);
    expect(group.episodes.map((episode) => episode.title), ['one/film.mp4', 'two/film.mp4']);
    expect(group.episodes.every((episode) => !episode.hasPlaybackResource), isTrue);
    expect(session.opened, isEmpty);

    await expectLater(source.loadEpisode(session.id, groupId: group.id, episodeId: '0'), throwsA(isA<VideoPlayerLoadException>()));
    expect(session.opened, isEmpty);
    final selected = await source.loadEpisode(session.id, groupId: group.id, episodeId: '2');
    expect(selected.uri, 'http://127.0.0.1:9999/stream/2');
    expect(session.opened, [2]);
    expect(group.episodes.last.uri, isNull);
  });

  testWidgets('dragging seeks the selected stream, switching opens the other original file index', (tester) async {
    final session = _Session();
    final source = TorrentVideoDataSource(session);
    final store = TorrentVideoPlaybackStateStore(
      session: session,
      selectedFileIndex: 2,
      // The user-selected file must still open if the library is unavailable.
      openLibrary: () async => throw StateError('unavailable'),
    );
    final backend = TvFixtureVideoBackend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerView(
          contentId: session.id,
          dataSource: source,
          stateStore: store,
          controller: controller,
          backendFactory: () => backend,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(session.opened, [2]);
    await tester.drag(find.byKey(const Key('video-player-slider')), const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(backend.state.value.position, greaterThan(const Duration(minutes: 12)));
    expect(session.opened, [2]);
    await controller.selectEpisode(controller.snapshot.activeGroupId!, '9');
    await tester.pumpAndSettle();
    expect(session.opened, [2, 9]);
    expect(backend.state.value.position, Duration.zero);
  });

  test('positions survive restart per task and file, skip duplicate flushes and stay local', () async {
    final root = await Directory.systemTemp.createTemp('mg-torrent-progress-');
    var library = await ContentLibrary.open(dataRoot: root);
    addTearDown(() async {
      await library.close();
      await root.delete(recursive: true);
    });
    final session = _Session();
    var opens = 0;
    TorrentVideoPlaybackStateStore create(int index) => TorrentVideoPlaybackStateStore(
      session: session,
      selectedFileIndex: index,
      openLibrary: () async {
        opens++;
        return library;
      },
    );
    final store = create(2);
    final current = (await store.load(session.id))!;
    final progress = VideoPlaybackProgress(
      contentId: session.id,
      groupId: current.groupId,
      episodeId: current.episodeId,
      position: const Duration(minutes: 7),
      duration: const Duration(minutes: 30),
    );
    await store.save(progress);
    final previousOpens = opens;
    await store.save(progress);
    expect(opens, previousOpens);
    await store.save(
      VideoPlaybackProgress(
        contentId: session.id,
        groupId: current.groupId,
        episodeId: '9',
        position: const Duration(minutes: 11),
        duration: progress.duration,
      ),
    );
    await library.close();
    library = await ContentLibrary.open(dataRoot: root);
    expect((await create(2).load(session.id))?.position, progress.position);
    final offline = TorrentVideoPlaybackStateStore.offline(contentId: session.id, fileIndex: 2, openLibrary: () async => library);
    expect((await offline.load(session.id))?.position, progress.position);
    expect((await create(9).load(session.id))?.position, const Duration(minutes: 11));
    expect(await library.loadTorrentVideoProgress('other-task', 2), isNull);
    expect(await library.listVideoHistory(includeRemoteBranches: true), isEmpty);
  });
}

class _DownloadSession extends _Session {
  @override
  String get id => 'bt-${'a' * 64}';
  @override
  bool get publicTrackers => true;
  @override
  final ValueNotifier<TorrentVideoStats> stats = ValueNotifier(const TorrentVideoStats());
  @override
  Future<Uint8List> restartMetadata() async => Uint8List.fromList([21, 32, 42]);
  @override
  Future<void> openRestartMetadata(Uint8List data) async {
    expect(data, [21, 32, 42]);
    restored = true;
  }

  bool restored = false;
  int viewers = 0;
  @override
  Future<void> get stopped => Future<void>.value();
  @override
  Future<void> close() async {}
  @override
  Future<void> withPlayback(Future<void> Function() play) async {
    viewers++;
    try {
      await play();
    } finally {
      viewers--;
    }
  }

  final started = Completer<void>();
  final release = Completer<void>();
  final saving = <int>[];
  final jobs = <Future<void>>[];
  int length = 2000;
  bool reportProgress = true;
  bool cancelled = false;

  @override
  Future<void> withDownload(Future<void> Function(TorrentFileSaver save) run) {
    final job = run((index, file, progress, cancellation, createWorkspace) async {
      saving.add(index);
      if (reportProgress) progress(800);
      if (!started.isCompleted) started.complete();
      await Future.any([
        release.future,
        cancellation.then((_) {
          cancelled = true;
        }),
      ]);
      if (cancelled) throw const TorrentVideoException('cancelled');
      await file.writeAsBytes(List.filled(length, 42));
    });
    jobs.add(job);
    return job;
  }
}

class _PrefetchSession extends _Session {
  final proceed = Completer<void>();
  final updates = <(int, int, double)>[];

  @override
  Future<Uri> play(int fileIndex) async {
    if (fileIndex == 2) await proceed.future;
    return super.play(fileIndex);
  }

  @override
  void updatePlayback({required int fileIndex, required Duration duration, required double rate}) =>
      updates.add((fileIndex, duration.inMinutes, rate));
}

class _PrefetchBackend extends TvFixtureVideoBackend {
  @override
  Future<void> open(VideoEpisode episode, {required Duration initialPosition, required bool play}) async {
    state.value = VideoPlaybackBackendState(
      playing: play,
      rate: state.value.rate,
      duration: Duration(minutes: episode.id == '9' ? 24 : 48),
      firstFrameReady: true,
    );
  }
}

class _Session extends Fake implements TorrentVideoSession {
  @override
  String get id => 'bt-task';

  @override
  String get title => 'Collection';

  @override
  List<TorrentVideoFile> get files => const [
    TorrentVideoFile(index: 9, path: 'one/film.mp4', size: 1000),
    TorrentVideoFile(index: 2, path: 'two/film.mp4', size: 2000),
  ];

  final opened = <int>[];

  @override
  Future<Uri> play(int fileIndex) async {
    opened.add(fileIndex);
    return Uri.parse('http://127.0.0.1:9999/stream/$fileIndex');
  }
}
