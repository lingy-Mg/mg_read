/// Exercises the real player controls against a test backend and persisted
/// positions against a temporary app database. No public swarm is contacted.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/media/application/source_video_player_launcher.dart';
import 'package:mg_read/features/media/application/torrent_video_playback.dart';
import 'package:mg_read/features/media/application/torrent_video_session.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import '../../../support/tv_media_test_fixture.dart';

void main() {
  testWidgets('BT prefetch follows rate and duration, excluding stale episode snapshots and repeated positions', (tester) async {
    final session = _PrefetchSession();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    final monitor = TorrentPlaybackPrefetch(controller, session);
    final backend = _PrefetchBackend();
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerView(
          contentId: session.id,
          dataSource: TorrentVideoDataSource(session),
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
    expect(controller.snapshot.duration, const Duration(minutes: 24));
    backend.state.value = backend.state.value.copyWith(duration: const Duration(minutes: 25));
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
    expect((await create(9).load(session.id))?.position, const Duration(minutes: 11));
    expect(await library.loadTorrentVideoProgress('other-task', 2), isNull);
    expect(await library.listVideoHistory(includeRemoteBranches: true), isEmpty);
  });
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
