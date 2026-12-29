/// Lazy resource and stable host-port regression tests.
///
/// Responsibilities:
/// - Resolve only the restored metadata episode before opening the backend.
/// - Keep one session when a first-frame callback rebuilds the parent.
///
/// Notes:
/// - Fakes never initialize MediaKit or native platform libraries.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

void main() {
  testWidgets(
    'group browsing and locate keep the playing episode visible in long catalogs',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _Backend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          contentId: 'series',
          backend: backend,
          controller: controller,
          source: _Catalog(),
          store: _Store(restored: _Catalog.progress),
        ),
      );
      await tester.pumpAndSettle();
      await controller.pause();
      await tester.tap(find.byKey(const Key('video-player-episodes')));
      await tester.pumpAndSettle();
      final activeGroup = find.byKey(const Key('video-player-group-g10'));
      final current = find.byKey(const Key('video-player-episode-g10-e96'));
      expect(activeGroup.hitTestable(), findsOneWidget);
      expect(current.hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('video-player-group-g9')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('video-player-episode-g9-e0')).hitTestable(),
        findsOneWidget,
      );
      expect(backend.opened, hasLength(1));
      await tester.tap(find.byKey(const Key('video-player-locate-episode')));
      await tester.pumpAndSettle();
      expect(current.hitTestable(), findsOneWidget);
      tester.view.physicalSize = const Size(844, 390);
      await tester.pumpAndSettle();
      expect(current.hitTestable(), findsOneWidget);
      await tester.tap(current);
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(1));
      expect(controller.snapshot.position, _Catalog.progress.position);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets(
      'TV episode focus starts at the restored row and follows remote and keyboard, reduced=$reduced',
      (tester) async {
        tester.view.physicalSize = reduced
            ? const Size(640, 320)
            : const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final backend = _Backend();
        final controller = VideoPlayerController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: reduced,
                textScaler: TextScaler.linear(reduced ? 1.65 : 1),
              ),
              child: child!,
            ),
            home: VideoPlayerView(
              tvMode: true,
              contentId: 'series',
              backendFactory: () => backend,
              controller: controller,
              dataSource: _Catalog(),
              stateStore: _Store(restored: _Catalog.progress),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await controller.handleRemoteKey(VideoRemoteKey.down);
        await tester.pumpAndSettle();
        final selector = find.byKey(const Key('tv-video-episodes'));
        await tester.ensureVisible(selector);
        await tester.pumpAndSettle();
        await tester.tap(selector);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        final current = find.byKey(const Key('video-player-episode-g10-e96'));
        expect(current.hitTestable(), findsOneWidget);
        expect(
          tester.widget<TextButton>(current).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        await controller.handleRemoteKey(VideoRemoteKey.left);
        await tester.pump(const Duration(milliseconds: 200));
        final tab = find.byKey(const Key('video-player-group-g10'));
        expect(
          tester.widget<TextButton>(tab).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(
          tester.widget<TextButton>(current).focusNode!.hasPrimaryFocus,
          isTrue,
        );
        await tester.sendKeyEvent(
          reduced
              ? LogicalKeyboardKey.arrowDown
              : LogicalKeyboardKey.arrowRight,
        );
        await tester.pump(const Duration(milliseconds: 300));
        await controller.handleRemoteKey(VideoRemoteKey.confirm);
        await tester.pumpAndSettle();
        expect(controller.snapshot.activeGroupId, 'g10');
        expect(controller.snapshot.activeEpisodeId, 'e97');
        expect(controller.snapshot.position, Duration.zero);
      },
    );
  }

  testWidgets(
    'TV remote can retry a deferred group and choose its first episode',
    (tester) async {
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final backend = _Backend();
      final source = _DeferredSource()..failFirstGroupLoad = true;
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            contentId: 'series',
            controller: controller,
            backendFactory: () => backend,
            tvMode: true,
            dataSource: source,
            stateStore: _Store(),
            autoPlay: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(VideoRemoteKey key) async {
        await controller.handleRemoteKey(key);
        await tester.pumpAndSettle();
      }

      await press(VideoRemoteKey.down);
      await tester.tap(find.byKey(const Key('tv-video-episodes')));
      await tester.pumpAndSettle();
      await press(VideoRemoteKey.left);
      await press(VideoRemoteKey.right);
      await press(VideoRemoteKey.confirm);
      expect(find.text('加载失败，按确认重试'), findsOneWidget);
      await press(VideoRemoteKey.down);
      await press(VideoRemoteKey.confirm);
      expect(source.groupsLoaded, ['route-b', 'route-b']);
      expect(backend.opened.map((e) => e.id), ['a1']);
      await press(VideoRemoteKey.down);
      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.activeGroupId, 'route-b');
      expect(controller.snapshot.activeEpisodeId, 'b1');
      expect(source.episodesLoaded, ['a1', 'b1']);
    },
  );

  testWidgets(
    'episode marker follows automatic advancement inside an open selector',
    (tester) async {
      final backend = _Backend();
      await tester.pumpWidget(
        _app(
          contentId: 'lazy-show',
          backend: backend,
          source: _LazySource(),
          store: _Store(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('video-player-episodes')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      backend.state.value = backend.state.value.copyWith(
        playing: false,
        completed: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(backend.opened.map((e) => e.id), ['episode-1', 'episode-2']);
      expect(
        find.descendant(
          of: find.byKey(const Key('video-player-episode-route-a-episode-2')),
          matching: find.byKey(
            const Key('video-player-episode-playing-indicator'),
          ),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'desktop rate picker starts keyboard navigation at the actual speed',
    (tester) async {
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final backend = _Backend();
      await tester.pumpWidget(
        _app(
          contentId: 'lazy-show',
          backend: backend,
          controller: controller,
          source: _LazySource(),
          store: _Store(),
        ),
      );
      await tester.pumpAndSettle();
      await controller.setRate(1.5);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('video-player-rate-quick')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.snapshot.rate, 2);
      expect(controller.snapshot.position, Duration.zero);
      expect(controller.snapshot.playing, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'settings reflect backend state and close before switching episodes',
    (tester) async {
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      final backend = _Backend();
      await tester.pumpWidget(
        _app(
          contentId: 'lazy-show',
          backend: backend,
          controller: controller,
          source: _LazySource(),
          store: _Store(),
        ),
      );
      await tester.pumpAndSettle();
      await controller.seek(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('video-player-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('video-player-anime4k')));
      await tester.pumpAndSettle();
      expect(find.text('当前设备或播放方式不支持该设置'), findsOneWidget);
      await controller.setRate(2.5);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('video-player-rate-2-5')))
            .selected,
        isTrue,
      );
      final previous = find.byKey(const Key('video-player-previous-episode'));
      await tester.ensureVisible(previous);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: previous,
                matching: find.bySubtype<TextButton>(),
              ),
            )
            .enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const Key('video-player-next-episode')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('video-player-settings-sheet')),
        findsNothing,
      );
      expect(controller.snapshot.activeEpisodeId, 'episode-2');
    },
  );

  testWidgets(
    'retry opens the failed selected episode instead of resuming the prior episode',
    (tester) async {
      final backend = _Backend()..failSecondOpen = true;
      final controller = VideoPlayerController();
      final store = _Store();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          contentId: 'lazy-show',
          backend: backend,
          source: _LazySource(),
          store: store,
          controller: controller,
        ),
      );
      await tester.pumpAndSettle();
      await controller.seek(const Duration(seconds: 45));
      await controller.selectEpisode('route-a', 'episode-2');
      await tester.pumpAndSettle();
      backend.failSecondOpen = false;
      await tester.tap(find.byKey(const Key('video-player-retry')));
      await tester.pumpAndSettle();
      expect(controller.snapshot.activeEpisodeId, 'episode-2');
      expect(controller.snapshot.status, VideoPlayerStatus.ready);
      expect(backend.state.value.position, Duration.zero);
      await controller.seek(const Duration(seconds: 8));
      await controller.pause();
      expect(store.saved.last.episodeId, 'episode-2');
      expect(store.saved.last.position, const Duration(seconds: 8));
    },
  );

  for (final failResolution in [false, true]) {
    testWidgets(
      'switch failure or waiting exit preserves the old episode progress: resolution=$failResolution',
      (tester) async {
        final backend = _Backend();
        final source = _BlockedSource();
        final store = _Store();
        final controller = VideoPlayerController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _app(
            contentId: 'lazy-show',
            backend: backend,
            source: source,
            store: store,
            controller: controller,
          ),
        );
        await tester.pumpAndSettle();
        await controller.seek(const Duration(seconds: 45));
        final switching = controller.selectEpisode('route-a', 'episode-2');
        await tester.pump();
        await tester.pump();
        if (failResolution) {
          source.gate.completeError(StateError('offline'));
          await tester.pumpAndSettle();
          await switching;
          expect(controller.snapshot.status, VideoPlayerStatus.failure);
        }
        final exiting = controller.requestExit();
        await tester.pump();
        await tester.pump();
        await exiting;
        expect(store.saved, isNotEmpty);
        expect(store.saved.last.episodeId, 'episode-1');
        expect(store.saved.last.position, const Duration(seconds: 45));
        expect(store.saved.where((p) => p.episodeId == 'episode-2'), isEmpty);
        if (!failResolution) {
          source.gate.complete(
            VideoEpisode(
              id: 'episode-2',
              title: '2',
              uri: 'https://example.test/2.mp4',
            ),
          );
          await tester.pump();
          await switching;
          expect(backend.opened.map((episode) => episode.id), ['episode-1']);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );
  }
  testWidgets('backend open failure cannot inherit old episode time', (
    tester,
  ) async {
    final backend = _Backend()..failSecondOpen = true;
    final store = _Store();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        contentId: 'lazy-show',
        backend: backend,
        source: _LazySource(),
        store: store,
        controller: controller,
      ),
    );
    await tester.pumpAndSettle();
    await controller.seek(const Duration(seconds: 45));
    await controller.selectEpisode('route-a', 'episode-2');
    await tester.pumpAndSettle();
    expect(controller.snapshot.status, VideoPlayerStatus.failure);
    final exiting = controller.requestExit();
    await tester.pumpAndSettle();
    await exiting;
    expect(store.saved.last.episodeId, 'episode-1');
    expect(store.saved.last.position, const Duration(seconds: 45));
    expect(store.saved.where((p) => p.episodeId == 'episode-2'), isEmpty);
  });

  testWidgets('restores a deferred line before resolving the saved episode', (
    tester,
  ) async {
    final source = _DeferredSource();
    final backend = _Backend();
    await tester.pumpWidget(
      _app(
        contentId: 'lazy-show',
        backend: backend,
        source: source,
        store: _Store(
          restored: const VideoPlaybackProgress(
            contentId: 'lazy-show',
            groupId: 'route-b',
            episodeId: 'b2',
            position: Duration(seconds: 12),
            duration: Duration(minutes: 2),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.groupsLoaded, ['route-b']);
    expect(source.episodesLoaded, ['b2']);
    expect(backend.opened.single.id, 'b2');
    expect(backend.state.value.position, const Duration(seconds: 12));
  });

  testWidgets('resolves only the restored metadata episode for playback', (
    tester,
  ) async {
    final backend = _Backend();
    final source = _LazySource();
    final store = _Store(
      restored: const VideoPlaybackProgress(
        contentId: 'lazy-show',
        groupId: 'route-a',
        episodeId: 'episode-2',
        position: Duration(seconds: 12),
        duration: Duration(minutes: 2),
      ),
    );

    await tester.pumpWidget(
      _app(
        contentId: 'lazy-show',
        backend: backend,
        source: source,
        store: store,
      ),
    );
    await tester.pumpAndSettle();

    expect(source.loadedEpisodes, <String>['route-a/episode-2']);
    expect(backend.opened, hasLength(1));
    expect(backend.opened.single.id, 'episode-2');
    expect(
      backend.opened.single.uri,
      'https://media.example.test/episode-2.m3u8',
    );
  });

  testWidgets('parent first-frame rebuild keeps stable ports and one session', (
    tester,
  ) async {
    final backend = _Backend();
    final source = _CountingSource();
    final store = _Store();
    var parentRebuilds = 0;
    late StateSetter rebuildParent;
    final observer = _Observer(() {
      rebuildParent(() => parentRebuilds++);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuildParent = setState;
            return Column(
              children: <Widget>[
                Text('$parentRebuilds'),
                Expanded(
                  child: VideoPlayerView(
                    contentId: 'show',
                    dataSource: source,
                    stateStore: store,
                    observer: observer,
                    backendFactory: () => backend,
                    controlsAutoHideDelay: const Duration(hours: 1),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(parentRebuilds, 1);
    expect(source.loadCount, 1);
    expect(backend.opened, hasLength(1));
  });
}

Widget _app({
  required String contentId,
  required _Backend backend,
  required VideoDataSource source,
  required _Store store,
  VideoPlayerController? controller,
}) => MaterialApp(
  home: VideoPlayerView(
    contentId: contentId,
    dataSource: source,
    stateStore: store,
    controller: controller,
    backendFactory: () => backend,
    controlsAutoHideDelay: const Duration(hours: 1),
  ),
);

VideoContent _content(String contentId) => VideoContent(
  id: contentId,
  title: '测试视频',
  groups: <VideoEpisodeGroup>[
    VideoEpisodeGroup(
      id: 'route-a',
      title: '线路 A',
      episodes: <VideoEpisode>[
        VideoEpisode(
          id: 'episode-1',
          title: '第 1 集',
          uri: 'https://media.example.test/episode-1.m3u8',
        ),
      ],
    ),
  ],
);

final class _Catalog implements VideoDataSource {
  static const progress = VideoPlaybackProgress(
    contentId: 'series',
    groupId: 'g10',
    episodeId: 'e96',
    position: Duration(seconds: 31),
    duration: Duration(minutes: 2),
  );

  @override
  Future<VideoContent> load(String contentId) async => VideoContent(
    id: contentId,
    title: '长篇选集',
    groups: [
      for (int group = 0; group < 12; group++)
        VideoEpisodeGroup(
          id: 'g$group',
          title: '分组 $group',
          episodes: [
            for (int index = 0; index < 144; index++)
              VideoEpisode(
                id: 'e$index',
                title: '第 ${index + 1} 集',
                uri: 'https://example.test/$group/$index',
                durationHint: const Duration(hours: 1, minutes: 30),
              ),
          ],
        ),
    ],
  );
}

final class _CountingSource implements VideoDataSource {
  int loadCount = 0;

  @override
  Future<VideoContent> load(String contentId) async {
    loadCount++;
    return _content(contentId);
  }
}

final class _LazySource implements VideoEpisodeDataSource {
  final List<String> loadedEpisodes = <String>[];

  @override
  Future<VideoContent> load(String contentId) async => VideoContent(
    id: contentId,
    title: '按需视频',
    groups: <VideoEpisodeGroup>[
      VideoEpisodeGroup(
        id: 'route-a',
        title: '线路 A',
        episodes: <VideoEpisode>[
          VideoEpisode(id: 'episode-1', title: '第 1 集'),
          VideoEpisode(id: 'episode-2', title: '第 2 集'),
        ],
      ),
    ],
  );

  @override
  Future<VideoEpisode> loadEpisode(
    String contentId, {
    required String groupId,
    required String episodeId,
  }) async {
    loadedEpisodes.add('$groupId/$episodeId');
    return VideoEpisode(
      id: episodeId,
      title: episodeId == 'episode-1' ? '第 1 集' : '第 2 集',
      uri: 'https://media.example.test/$episodeId.m3u8',
    );
  }
}

final class _Store implements VideoPlaybackStateStore {
  _Store({this.restored});

  final VideoPlaybackProgress? restored;
  final saved = <VideoPlaybackProgress>[];

  @override
  Future<VideoPlaybackProgress?> load(String contentId) async => restored;

  @override
  Future<void> save(VideoPlaybackProgress progress) async {
    saved.add(progress);
  }
}

final class _Observer extends VideoPlayerObserver {
  const _Observer(this.callback);

  final VoidCallback callback;

  @override
  void onFirstFrame(VideoPlayerSnapshot snapshot) => callback();
}

final class _Backend implements VideoPlaybackBackend {
  @override
  final ValueNotifier<VideoPlaybackBackendState> state =
      ValueNotifier<VideoPlaybackBackendState>(
        const VideoPlaybackBackendState(),
      );
  final List<VideoEpisode> opened = <VideoEpisode>[];
  bool failSecondOpen = false;

  @override
  Widget buildSurface({required BoxFit fit, Key? key}) =>
      ColoredBox(key: key, color: Colors.black);

  @override
  Future<void> open(
    VideoEpisode episode, {
    required Duration initialPosition,
    required bool play,
  }) async {
    if (failSecondOpen && episode.id == 'episode-2') {
      throw StateError('cannot open');
    }
    opened.add(episode);
    state.value = VideoPlaybackBackendState(
      playing: play,
      position: initialPosition,
      duration: const Duration(minutes: 2),
      firstFrameReady: true,
    );
  }

  @override
  Future<void> pause() async =>
      state.value = state.value.copyWith(playing: false);

  @override
  Future<void> play() async =>
      state.value = state.value.copyWith(playing: true);

  @override
  Future<void> seek(Duration position) async =>
      state.value = state.value.copyWith(position: position);

  @override
  Future<void> setRate(double rate) async =>
      state.value = state.value.copyWith(rate: rate);

  @override
  Future<void> setVolume(double volume) async =>
      state.value = state.value.copyWith(volume: volume);

  @override
  Future<void> dispose() async => state.dispose();
}

final class _DeferredSource implements VideoGroupDataSource {
  bool failFirstGroupLoad = false;
  final groupsLoaded = <String>[];
  final episodesLoaded = <String>[];
  @override
  Future<VideoContent> load(String id) async => VideoContent(
    id: id,
    title: '延迟目录',
    groups: [
      VideoEpisodeGroup(
        id: 'route-a',
        title: '线路 A',
        episodes: [VideoEpisode(id: 'a1', title: 'A1')],
      ),
      VideoEpisodeGroup(
        id: 'route-b',
        title: '线路 B',
        deferred: true,
        episodes: [],
      ),
    ],
  );
  @override
  Future<VideoEpisodeGroup> loadGroup(String contentId, String groupId) async {
    groupsLoaded.add(groupId);
    if (failFirstGroupLoad && groupsLoaded.length == 1) {
      throw StateError('offline');
    }
    return VideoEpisodeGroup(
      id: groupId,
      title: '线路 B',
      episodes: [
        VideoEpisode(id: 'b1', title: 'B1'),
        VideoEpisode(id: 'b2', title: 'B2'),
      ],
    );
  }

  @override
  Future<VideoEpisode> loadEpisode(
    String contentId, {
    required String groupId,
    required String episodeId,
  }) async {
    episodesLoaded.add(episodeId);
    return VideoEpisode(
      id: episodeId,
      title: episodeId,
      uri: 'https://example.test/$episodeId.m3u8',
    );
  }
}

final class _BlockedSource implements VideoEpisodeDataSource {
  final gate = Completer<VideoEpisode>();
  final _source = _LazySource();
  @override
  Future<VideoContent> load(String id) => _source.load(id);
  @override
  Future<VideoEpisode> loadEpisode(
    String id, {
    required String groupId,
    required String episodeId,
  }) => episodeId == 'episode-2'
      ? gate.future
      : _source.loadEpisode(id, groupId: groupId, episodeId: episodeId);
}
