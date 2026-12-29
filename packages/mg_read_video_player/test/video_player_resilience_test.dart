/// Ordering, lifecycle, first-frame and accessibility regression tests.
///
/// Responsibilities:
/// - Verify backend FIFO ordering and reload/background pause semantics.
/// - Verify per-episode first-frame reset and unbounded system text scaling.
///
/// Notes:
/// - A deterministic fake backend blocks open without native media libraries.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

void main() {
  testWidgets('retry after a failed open keeps the restored seek position', (
    tester,
  ) async {
    final backend = _OrderedBackend()..failNextOpen = true;
    final store = _Store(restored: _savedEpisode);
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(backend: backend, store: store, controller: controller),
    );
    await tester.pumpAndSettle();
    expect(controller.snapshot.status, VideoPlayerStatus.failure);
    await tester.tap(find.byKey(const Key('video-player-retry')));
    await tester.pumpAndSettle();
    expect(controller.snapshot.status, VideoPlayerStatus.ready);
    expect(controller.snapshot.activeEpisodeId, _savedEpisode.episodeId);
    expect(controller.snapshot.position, _savedEpisode.position);
    expect(store.saved, isEmpty);
  });

  testWidgets(
    'a late first frame cannot dismiss timeout or save startup zero',
    (tester) async {
      final backend = _OrderedBackend(firstFrameOnOpen: false);
      final controller = VideoPlayerController();
      final store = _Store(restored: _savedEpisode);
      final observer = _Observer();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          backend: backend,
          controller: controller,
          store: store,
          observer: observer,
        ),
      );
      await tester.pump();
      backend.emitPosition(Duration.zero);
      await tester.pump(const Duration(seconds: 26));
      expect(controller.snapshot.failure?.code, 'first_frame_timeout');
      backend.emitFirstFrame();
      await tester.pump();
      expect(controller.snapshot.status, VideoPlayerStatus.failure);
      expect(observer.firstFrames, 0);
      expect(store.saved, isEmpty);

      backend.firstFrameOnOpen = true;
      await tester.tap(find.byKey(const Key('video-player-retry')));
      await tester.pumpAndSettle();
      expect(controller.snapshot.position, _savedEpisode.position);
      expect(observer.firstFrames, 1);
      expect(store.saved, isEmpty);
    },
  );

  testWidgets('retry keeps a paused stream at the last good position', (
    tester,
  ) async {
    final backend = _OrderedBackend();
    final controller = VideoPlayerController();
    final store = _Store();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(backend: backend, store: store, controller: controller),
    );
    await tester.pumpAndSettle();
    await controller.seek(const Duration(seconds: 29));
    await controller.pause();
    backend.state.value = backend.state.value.copyWith(
      errorMessage: 'connection lost',
      position: Duration.zero,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('video-player-retry')));
    await tester.pumpAndSettle();
    expect(controller.snapshot.position, const Duration(seconds: 29));
    expect(controller.snapshot.playing, isFalse);
    expect(store.saved.last.position, const Duration(seconds: 29));
  });

  testWidgets('resume waits behind a slow background pause', (tester) async {
    final gate = Completer<void>();
    final backend = _OrderedBackend(pauseGate: gate);
    await tester.pumpWidget(_app(backend: backend));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(backend.events.last, 'pause');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    gate.complete();
    await tester.pumpAndSettle();
    expect(backend.events.last, 'play');
    expect(backend.state.value.playing, isTrue);
  });

  testWidgets('unmount releases a backend without waiting for a stuck pause', (
    tester,
  ) async {
    final gate = Completer<void>();
    final backend = _OrderedBackend(pauseGate: gate);
    final observer = _Observer();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(backend: backend, observer: observer, controller: controller),
    );
    await tester.pumpAndSettle();
    final exiting = controller.requestExit();
    await tester.pump();
    await tester.pump();
    expect(observer.exitProgress, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(backend.disposed, isTrue);
    gate.complete();
    await tester.pump();
    await exiting;
  });

  testWidgets(
    'old stream events cannot leak into the next episode resolution',
    (tester) async {
      final backend = _OrderedBackend();
      final source = _PendingEpisodeSource();
      final store = _Store();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(
          backend: backend,
          source: source,
          store: store,
          controller: controller,
        ),
      );
      await tester.pumpAndSettle();
      backend.emitPosition(const Duration(seconds: 46));
      final switching = controller.playNextEpisode();
      await tester.pump();
      expect(controller.snapshot.activeEpisodeId, 'episode-2');
      expect(controller.snapshot.position, Duration.zero);
      expect(controller.snapshot.firstFrameReady, isFalse);
      expect(store.saved.last.position, const Duration(seconds: 46));

      backend.emitError('late event from episode 1');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(backend.events, isNot(contains('play')));
      expect(controller.snapshot.status, VideoPlayerStatus.loading);
      source.request.complete(_content().groups.single.episodes.last);
      await switching;
      await tester.pumpAndSettle();
      expect(controller.snapshot.status, VideoPlayerStatus.ready);
      expect(controller.snapshot.position, Duration.zero);
      expect(store.saved.every((p) => p.episodeId == 'episode-1'), isTrue);
    },
  );

  testWidgets(
    'rapid remote skips accumulate and late seek cannot reopen chrome',
    (tester) async {
      final gate = Completer<void>();
      final backend = _OrderedBackend(seekGate: gate);
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _app(backend: backend, controller: controller, tvMode: true),
      );
      await tester.pumpAndSettle();
      final first = controller.handleRemoteKey(VideoRemoteKey.right);
      await tester.pump();
      final second = controller.handleRemoteKey(VideoRemoteKey.right);
      final third = controller.handleRemoteKey(VideoRemoteKey.right);
      await tester.pump();
      expect(backend.seeks, [const Duration(seconds: 10)]);
      await controller.handleRemoteKey(VideoRemoteKey.back);
      await tester.pump();
      expect(controller.snapshot.controlsVisible, isFalse);
      gate.complete();
      await Future.wait([first, second, third]);
      await tester.pumpAndSettle();
      expect(backend.seeks, [
        const Duration(seconds: 10),
        const Duration(seconds: 30),
      ]);
      expect(controller.snapshot.controlsVisible, isFalse);
    },
  );

  testWidgets('second toggle while pause is pending resumes playback', (
    tester,
  ) async {
    final gate = Completer<void>();
    final backend = _OrderedBackend(pauseGate: gate);
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(backend: backend, controller: controller));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(backend.events.last, 'pause');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    gate.complete();
    await tester.pumpAndSettle();
    expect(backend.events.last, 'play');
    expect(controller.snapshot.playing, isTrue);
  });

  testWidgets('auto-advance can finish the same episode again after replay', (
    tester,
  ) async {
    final backend = _OrderedBackend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(backend: backend, controller: controller));
    await tester.pumpAndSettle();
    await controller.setAutoAdvance(false);
    backend.complete();
    await tester.pumpAndSettle();
    await controller.replay();
    await controller.setAutoAdvance(true);
    await tester.pump();
    expect(controller.snapshot.activeEpisodeId, 'episode-1');
    backend.complete();
    await tester.pumpAndSettle();
    expect(controller.snapshot.activeEpisodeId, 'episode-2');
    expect(controller.snapshot.playing, isTrue);
  });

  testWidgets('a stuck seek cannot delay exit or save an unconfirmed target', (
    tester,
  ) async {
    final gate = Completer<void>();
    final backend = _OrderedBackend(seekGate: gate);
    final store = _Store();
    final observer = _Observer();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        backend: backend,
        store: store,
        observer: observer,
        controller: controller,
      ),
    );
    await tester.pumpAndSettle();
    backend.emitPosition(const Duration(seconds: 14));
    final seeking = controller.seek(const Duration(seconds: 90));
    await tester.pump();
    final exiting = controller.requestExit();
    await tester.pump();
    await tester.pump();
    expect(observer.exitProgress?.position, const Duration(seconds: 14));
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await tester.pump();
    await Future.wait([seeking, exiting]);
    expect(backend.disposed, isTrue);
    expect(store.saved.last.position, const Duration(seconds: 14));
  });

  testWidgets('open completion preserves a stream failure before first frame', (
    WidgetTester tester,
  ) async {
    final openGate = Completer<void>();
    final backend = _OrderedBackend(
      openGate: openGate,
      firstFrameOnOpen: false,
    );
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(backend: backend, controller: controller));
    await tester.pump();
    backend.emitError('Failed to open media');
    await tester.pump();
    expect(controller.snapshot.status, VideoPlayerStatus.failure);

    openGate.complete();
    await tester.pumpAndSettle();
    expect(controller.snapshot.status, VideoPlayerStatus.failure);
    expect(find.byKey(const Key('video-player-retry')), findsOneWidget);
    expect(find.byKey(const Key('video-player-loading')), findsNothing);
  });

  testWidgets('identifies an unavailable configured video proxy', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(backend: backend, controller: controller));
    await tester.pumpAndSettle();

    backend.emitError(
      'proxy unavailable',
      kind: VideoPlaybackBackendErrorKind.proxyUnavailable,
    );
    await tester.pump();

    expect(controller.snapshot.status, VideoPlayerStatus.failure);
    expect(controller.snapshot.failure?.code, 'video_proxy_unreachable');
    expect(find.text('视频代理无法连接，请启动代理服务；若已关闭视频代理，请退出播放器后重新打开。'), findsOneWidget);
  });

  testWidgets('identifies a failed Runtime media resource', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(backend: backend, controller: controller));
    await tester.pumpAndSettle();

    backend.emitError(
      'resource unavailable',
      kind: VideoPlaybackBackendErrorKind.runtimeResourceUnavailable,
    );
    await tester.pump();

    expect(controller.snapshot.status, VideoPlayerStatus.failure);
    expect(controller.snapshot.failure?.code, 'runtime_resource_unavailable');
    expect(
      find.text('播放资源服务未能打开视频。请检查“来源 HTTP 代理”或更换视频线路；关闭代理后需退出播放器再重新打开。'),
      findsOneWidget,
    );
  });

  testWidgets('queues background pause behind a blocked autoplay open', (
    WidgetTester tester,
  ) async {
    final openGate = Completer<void>();
    final backend = _OrderedBackend(openGate: openGate);
    await tester.pumpWidget(_app(backend: backend));
    await tester.pump();
    expect(backend.events, <String>['open:start']);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(backend.events, <String>['open:start']);
    openGate.complete();
    await tester.pumpAndSettle();

    expect(backend.events, containsAllInOrder(<String>['open:end', 'pause']));
    expect(backend.state.value.playing, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();

    expect(
      backend.events,
      containsAllInOrder(<String>['open:end', 'pause', 'play']),
    );
    expect(backend.state.value.playing, isTrue);
  });

  testWidgets('keeps video playing in the Windows and macOS background', (
    WidgetTester tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    try {
      for (final platform in <TargetPlatform>[
        TargetPlatform.windows,
        TargetPlatform.macOS,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        final backend = _OrderedBackend();
        await tester.pumpWidget(_app(backend: backend));
        await tester.pumpAndSettle();
        final pauseCount = backend.events
            .where((event) => event == 'pause')
            .length;

        for (final state in <AppLifecycleState>[
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
          await tester.pump();
        }
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();

        expect(
          backend.events.where((event) => event == 'pause').length,
          pauseCount,
        );
        expect(backend.state.value.playing, isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(backend.disposed, isTrue);
      }
    } finally {
      debugDefaultTargetPlatformOverride = previousPlatform;
    }
  });

  testWidgets('retains mobile background pause behavior', (
    WidgetTester tester,
  ) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final backend = _OrderedBackend();
      await tester.pumpWidget(_app(backend: backend));
      await tester.pumpAndSettle();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(backend.events, contains('pause'));
      expect(backend.state.value.playing, isFalse);
    } finally {
      debugDefaultTargetPlatformOverride = previousPlatform;
    }
  });

  testWidgets('foreground does not resume a user-paused video', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_app(backend: backend, controller: controller));
    await tester.pumpAndSettle();

    await controller.pause();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();

    expect(backend.events.where((event) => event == 'play'), isEmpty);
    expect(backend.state.value.playing, isFalse);
  });

  testWidgets('Escape exits a TV route even when backend open is blocked', (
    WidgetTester tester,
  ) async {
    final openGate = Completer<void>();
    final backend = _OrderedBackend(openGate: openGate);
    final store = _Store();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => VideoPlayerView(
                  tvMode: true,
                  contentId: 'show',
                  dataSource: _Source(_content()),
                  stateStore: store,
                  backendFactory: () => backend,
                ),
              ),
            ),
            child: const Text('打开视频'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开视频'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(backend.events, ['open:start']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(VideoPlayerView), findsNothing);
    expect(backend.disposed, isTrue);
    openGate.complete();
    await tester.pump();
    expect(store.saved, isEmpty);
    expect(backend.events, isNot(contains('open:end')));
  });

  testWidgets('route disposal starts cleanup while open is still blocked', (
    WidgetTester tester,
  ) async {
    final openGate = Completer<void>();
    final backend = _OrderedBackend(openGate: openGate);
    await tester.pumpWidget(_app(backend: backend));
    await tester.pump();
    expect(backend.events, <String>['open:start']);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(backend.disposed, isTrue);
    openGate.complete();
    await tester.pump();
  });

  testWidgets('reload pauses and saves old playback before a failed load', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final store = _Store();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    const playerKey = ValueKey<String>('reload-player');
    await tester.pumpWidget(
      _app(
        backend: backend,
        store: store,
        controller: controller,
        playerKey: playerKey,
      ),
    );
    await tester.pumpAndSettle();
    backend.emitPosition(const Duration(seconds: 27));

    await tester.pumpWidget(
      _app(
        contentId: 'failed',
        backend: backend,
        source: const _FailingSource(),
        store: store,
        controller: controller,
        playerKey: playerKey,
      ),
    );
    await tester.pumpAndSettle();

    expect(backend.events, contains('pause'));
    expect(backend.state.value.playing, isFalse);
    expect(store.saved.last.contentId, 'show');
    expect(store.saved.last.position, const Duration(seconds: 27));
    expect(controller.snapshot.status, VideoPlayerStatus.failure);
  });

  testWidgets('lifecycle pauses even while no episode is selected', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend(initialPlaying: true);
    await tester.pumpWidget(_app(backend: backend, source: _PendingSource()));
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump();
    expect(backend.events, contains('pause'));
    expect(backend.state.value.playing, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets('requires a new first frame after switching episodes', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend(firstFrameOnOpen: false);
    final observer = _Observer();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(backend: backend, observer: observer, controller: controller),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(controller.snapshot.firstFrameReady, isFalse);
    backend.emitFirstFrame();
    await tester.pump();
    expect(observer.firstFrames, 1);

    await controller.selectEpisode('group-a', 'episode-2');
    await tester.pump();
    expect(controller.snapshot.firstFrameReady, isFalse);
    expect(observer.firstFrames, 1);
    expect(
      find.byKey(const Key('video-player-status-message')),
      findsOneWidget,
    );
    backend.emitFirstFrame();
    await tester.pump();
    expect(observer.firstFrames, 2);
  });

  testWidgets('ignores restored progress owned by another content', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final store = _Store(
      restored: const VideoPlaybackProgress(
        contentId: 'other-show',
        groupId: 'group-a',
        episodeId: 'episode-2',
        position: Duration(seconds: 55),
        duration: Duration(minutes: 2),
      ),
    );
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(backend: backend, store: store, controller: controller),
    );
    await tester.pumpAndSettle();

    expect(controller.snapshot.activeGroupId, 'group-a');
    expect(controller.snapshot.activeEpisodeId, 'episode-1');
    expect(controller.snapshot.position, Duration.zero);
  });

  testWidgets('rejects content returned for a different identity', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _app(
        contentId: 'requested-show',
        backend: backend,
        controller: controller,
      ),
    );
    await tester.pumpAndSettle();

    expect(controller.snapshot.status, VideoPlayerStatus.failure);
    expect(controller.snapshot.failure?.code, 'content_identity_mismatch');
    expect(backend.events, isNot(contains('open:start')));
  });

  testWidgets('reports the same backend error again for a new episode', (
    WidgetTester tester,
  ) async {
    final backend = _OrderedBackend();
    final observer = _Observer();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(backend: backend, observer: observer, controller: controller),
    );
    await tester.pumpAndSettle();

    backend.emitError('decoder failed');
    await tester.pump();
    expect(observer.failures, hasLength(1));

    await controller.selectEpisode('group-a', 'episode-2');
    await tester.pumpAndSettle();
    backend.emitError('decoder failed');
    await tester.pump();
    expect(observer.failures, hasLength(2));
  });

  testWidgets('ignores stale ready state before queued episode open', (
    WidgetTester tester,
  ) async {
    final pauseGate = Completer<void>();
    final source = _PendingSource();
    final backend = _OrderedBackend(
      pauseGate: pauseGate,
      initialPlaying: true,
      initialFirstFrame: true,
    );
    final observer = _Observer();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        backend: backend,
        source: source,
        observer: observer,
        controller: controller,
      ),
    );
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(backend.events, contains('pause'));

    source.request.complete(_content());
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(controller.snapshot.activeEpisodeId, 'episode-1');
    expect(backend.events, isNot(contains('open:start')));

    backend.emitPosition(const Duration(seconds: 1));
    await tester.pump();
    expect(observer.firstFrames, 0);

    pauseGate.complete();
    await tester.pumpAndSettle();
    expect(observer.firstFrames, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets('narrow large-text chrome and grouped sheet do not overflow', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final backend = _OrderedBackend();
    await tester.pumpWidget(
      _app(backend: backend, source: _Source(_longTitleContent())),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('video-player-episodes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}

Widget _app({
  String contentId = 'show',
  bool tvMode = false,
  required _OrderedBackend backend,
  VideoDataSource? source,
  _Store? store,
  _Observer? observer,
  VideoPlayerController? controller,
  Key? playerKey,
}) => MaterialApp(
  home: VideoPlayerView(
    key: playerKey,
    tvMode: tvMode,
    contentId: contentId,
    dataSource: source ?? _Source(_content()),
    stateStore: store ?? _Store(),
    observer: observer,
    controller: controller,
    backendFactory: () => backend,
    controlsAutoHideDelay: const Duration(hours: 1),
    progressSaveThrottle: const Duration(hours: 1),
  ),
);

const _savedEpisode = VideoPlaybackProgress(
  contentId: 'show',
  groupId: 'group-a',
  episodeId: 'episode-2',
  position: Duration(seconds: 45),
  duration: Duration(minutes: 2),
);

VideoContent _content({bool lazySecond = false}) => VideoContent(
  id: 'show',
  title: '演示视频',
  groups: <VideoEpisodeGroup>[
    VideoEpisodeGroup(
      id: 'group-a',
      title: '第一季',
      episodes: <VideoEpisode>[
        VideoEpisode(
          id: 'episode-1',
          title: '第 1 集',
          uri: 'https://example.test/1.mp4',
          durationHint: const Duration(minutes: 2),
        ),
        VideoEpisode(
          id: 'episode-2',
          title: '第 2 集',
          uri: lazySecond ? null : 'https://example.test/2.mp4',
          durationHint: const Duration(minutes: 2),
        ),
      ],
    ),
  ],
);

VideoContent _longTitleContent() => VideoContent(
  id: 'show',
  title: '非常非常长的视频标题用于验证窄窗口与大字体布局',
  groups: <VideoEpisodeGroup>[
    VideoEpisodeGroup(
      id: 'group-a',
      title: '第一季这是一个非常长的通用分组标题',
      episodes: <VideoEpisode>[
        VideoEpisode(
          id: 'episode-1',
          title: '这是一个非常非常长的第一集标题用于布局验证',
          uri: 'https://example.test/1.mp4',
        ),
      ],
    ),
    VideoEpisodeGroup(
      id: 'group-b',
      title: '备用线路 B 同样拥有一个非常长的标题',
      episodes: <VideoEpisode>[
        VideoEpisode(
          id: 'episode-1',
          title: '备用线路第一集',
          uri: 'https://backup.example.test/1.mp4',
        ),
      ],
    ),
  ],
);

final class _Source implements VideoDataSource {
  const _Source(this.content);

  final VideoContent content;

  @override
  Future<VideoContent> load(String contentId) async => content;
}

final class _FailingSource implements VideoDataSource {
  const _FailingSource();

  @override
  Future<VideoContent> load(String contentId) =>
      Future<VideoContent>.error(StateError('load failed'));
}

final class _PendingSource implements VideoDataSource {
  final Completer<VideoContent> request = Completer<VideoContent>();

  @override
  Future<VideoContent> load(String contentId) => request.future;
}

final class _PendingEpisodeSource implements VideoEpisodeDataSource {
  final request = Completer<VideoEpisode>();

  @override
  Future<VideoContent> load(String contentId) async =>
      _content(lazySecond: true);

  @override
  Future<VideoEpisode> loadEpisode(
    String contentId, {
    required String groupId,
    required String episodeId,
  }) => request.future;
}

final class _Store implements VideoPlaybackStateStore {
  _Store({this.restored});

  final VideoPlaybackProgress? restored;
  final List<VideoPlaybackProgress> saved = <VideoPlaybackProgress>[];

  @override
  Future<VideoPlaybackProgress?> load(String contentId) async => restored;

  @override
  Future<void> save(VideoPlaybackProgress progress) async =>
      saved.add(progress);
}

final class _Observer extends VideoPlayerObserver {
  VideoPlaybackProgress? exitProgress;
  int firstFrames = 0;
  final List<VideoPlayerFailure> failures = <VideoPlayerFailure>[];

  @override
  void onFirstFrame(VideoPlayerSnapshot snapshot) => firstFrames++;

  @override
  void onFailure(VideoPlayerFailure failure) => failures.add(failure);

  @override
  void onExitRequested(VideoPlaybackProgress? progress) =>
      exitProgress = progress;
}

final class _OrderedBackend implements VideoPlaybackBackend {
  _OrderedBackend({
    this.openGate,
    this.pauseGate,
    this.seekGate,
    this.firstFrameOnOpen = true,
    bool initialPlaying = false,
    bool initialFirstFrame = false,
  }) : state = ValueNotifier<VideoPlaybackBackendState>(
         VideoPlaybackBackendState(
           playing: initialPlaying,
           firstFrameReady: initialFirstFrame,
         ),
       );

  final Completer<void>? openGate;
  final Completer<void>? pauseGate;
  final Completer<void>? seekGate;
  bool firstFrameOnOpen;
  bool failNextOpen = false;
  final seeks = <Duration>[];
  @override
  final ValueNotifier<VideoPlaybackBackendState> state;
  final List<String> events = <String>[];
  bool disposed = false;

  @override
  Widget buildSurface({required BoxFit fit, Key? key}) =>
      ColoredBox(key: key, color: Colors.black);

  @override
  Future<void> open(
    VideoEpisode episode, {
    required Duration initialPosition,
    required bool play,
  }) async {
    events.add('open:start');
    state.value = state.value.copyWith(
      buffering: true,
      firstFrameReady: false,
      clearError: true,
    );
    await openGate?.future;
    if (disposed) return;
    if (failNextOpen) {
      failNextOpen = false;
      throw StateError('failed to open');
    }
    events.add('open:end');
    state.value = VideoPlaybackBackendState(
      playing: play,
      position: initialPosition,
      duration: episode.durationHint ?? const Duration(minutes: 2),
      firstFrameReady: firstFrameOnOpen,
    );
  }

  @override
  Future<void> play() async {
    events.add('play');
    state.value = state.value.copyWith(playing: true);
  }

  @override
  Future<void> pause() async {
    events.add('pause');
    await pauseGate?.future;
    if (disposed) return;
    state.value = state.value.copyWith(playing: false);
  }

  @override
  Future<void> seek(Duration position) async {
    events.add('seek');
    seeks.add(position);
    await seekGate?.future;
    if (disposed) return;
    state.value = state.value.copyWith(position: position, completed: false);
  }

  void complete() => state.value = state.value.copyWith(
    position: state.value.duration,
    playing: false,
    completed: true,
  );

  @override
  Future<void> setRate(double rate) async {
    events.add('rate');
    state.value = state.value.copyWith(rate: rate);
  }

  @override
  Future<void> setVolume(double volume) async {
    events.add('volume');
    state.value = state.value.copyWith(volume: volume);
  }

  void emitPosition(Duration position) =>
      state.value = state.value.copyWith(position: position);

  void emitFirstFrame() =>
      state.value = state.value.copyWith(firstFrameReady: true);

  void emitError(String message, {VideoPlaybackBackendErrorKind? kind}) =>
      state.value = state.value.copyWith(
        errorMessage: message,
        errorKind: kind,
      );

  @override
  Future<void> dispose() async {
    disposed = true;
    state.dispose();
  }
}
