/// Widget and session regression tests using an injectible fake transport.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_audio_player/mg_read_audio_player.dart';

void main() {
  for (final (kind, reduceMotion) in [
    (PointerDeviceKind.mouse, false),
    (PointerDeviceKind.mouse, true),
    (PointerDeviceKind.touch, true),
  ]) {
    testWidgets(
      'audio $kind seeks once on release but never after cancel or track change (reduced motion $reduceMotion)',
      (tester) async {
        final backend = _FakeAudioBackend();
        final controller = AudioPlayerController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _testHost(
            backend: backend,
            store: _FakeAudioStateStore(),
            observer: const AudioPlayerObserver(),
            controller: controller,
            reduceMotion: reduceMotion,
          ),
        );
        await tester.pumpAndSettle();
        final slider = find.byKey(const Key('audio-progress-slider'));
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        Future<TestGesture> startDrag() async {
          final rect = tester.getRect(slider);
          final gesture = await tester.startGesture(rect.center, kind: kind);
          await gesture.moveBy(Offset(rect.width / 6, 0));
          await gesture.moveBy(Offset(rect.width / 8, 0));
          await tester.pump();
          expect(backend.seeks, isEmpty);
          return gesture;
        }

        final cancelled = await startDrag();
        await cancelled.cancel();
        await tester.pump();
        expect(backend.seeks, isEmpty);
        final interrupted = await startDrag();
        await controller.next();
        await tester.pumpAndSettle();
        await interrupted.up();
        await tester.pump();
        expect(backend.seeks, isEmpty);
        expect(controller.snapshot.currentIndex, 1);
        final committed = await startDrag();
        await committed.up();
        await tester.pump();
        expect(backend.seeks.single, greaterThan(const Duration(seconds: 70)));
      },
    );
  }

  testWidgets('audio trackpad scroll reaches settings on a short display', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _testHost(
        backend: _FakeAudioBackend(),
        store: _FakeAudioStateStore(),
        observer: const AudioPlayerObserver(),
      ),
    );
    await tester.pumpAndSettle();
    final settings = find.byKey(const Key('audio-settings'));
    expect(settings.hitTestable(), findsNothing);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    const point = Offset(110, 160);
    await pad.panZoomStart(point);
    await pad.panZoomUpdate(point, pan: const Offset(0, -50));
    await pad.panZoomUpdate(point, pan: const Offset(0, -400));
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsOneWidget);
    await tester.tap(settings, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio-settings-sheet')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio-settings-sheet')), findsNothing);
    expect(find.byType(AudioPlayerView), findsOneWidget);
  });

  testWidgets('owns transparent system bars while the audio session loads', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testHost(
        backend: _FakeAudioBackend(),
        store: _FakeAudioStateStore(),
        observer: const AudioPlayerObserver(),
      ),
    );

    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
    );
    expect(region.value.statusBarColor, Colors.transparent);
    expect(region.value.statusBarIconBrightness, Brightness.light);
    expect(region.value.systemNavigationBarColor, Colors.transparent);
    expect(region.value.systemNavigationBarIconBrightness, Brightness.light);
    expect(region.value.systemStatusBarContrastEnforced, isFalse);
    expect(find.text('正在准备音频…'), findsOneWidget);
  });

  testWidgets('restores the saved track and position before becoming ready', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore(
      initial: AudioPlaybackProgress(
        collectionId: 'book',
        trackId: 'track-2',
        position: const Duration(seconds: 42),
        updatedAt: DateTime.utc(2026),
      ),
    );

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: store,
        observer: const AudioPlayerObserver(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(backend.openedInitialIndex, 1);
    expect(backend.seeks, contains(const Duration(seconds: 42)));
    expect(find.text('第二章 风经过窗口'), findsOneWidget);
    expect(find.byKey(const Key('audio-play-pause')), findsOneWidget);
  });

  testWidgets('ignores progress owned by another collection', (tester) async {
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore(
      initial: AudioPlaybackProgress(
        collectionId: 'another-book',
        trackId: 'track-2',
        position: const Duration(seconds: 42),
        updatedAt: DateTime.utc(2026),
      ),
    );

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: store,
        observer: const AudioPlayerObserver(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(backend.openedInitialIndex, 0);
    expect(backend.seeks, isEmpty);
    expect(find.text('第一章 从这里开始'), findsOneWidget);
  });

  testWidgets('shows a host-safe failure location and diagnostic code', (
    tester,
  ) async {
    await tester.pumpWidget(
      _testHost(
        backend: _FakeAudioBackend(),
        store: _FakeAudioStateStore(),
        observer: const AudioPlayerObserver(),
        dataSource: const _FailingAudioDataSource(),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('数据源未返回播放地址。'), findsOneWidget);
    expect(find.text('发生位置：所选章节的播放地址'), findsOneWidget);
    expect(
      find.text('诊断编号：audio_selected_resource_unavailable'),
      findsOneWidget,
    );
    expect(find.text('技术原因：'), findsOneWidget);
    expect(find.text('Runtime request failed at getContent'), findsOneWidget);
    expect(find.byKey(const Key('audio-error-glass')), findsOneWidget);
  });

  testWidgets(
    'a short display can retry before scrolling through audio diagnostics',
    (tester) async {
      tester.view.physicalSize = const Size(568, 300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final first = Completer<AudioPlaylist>();
      final source = _SequencedDataSource(first);
      await tester.pumpWidget(
        _testHost(
          backend: _FakeAudioBackend(),
          store: _FakeAudioStateStore(),
          observer: const AudioPlayerObserver(),
          dataSource: source,
          size: const Size(568, 300),
          textScale: 1.7,
        ),
      );
      await tester.pump();
      first.completeError(
        AudioPlayerLoadException(
          code: 'audio_selected_resource_unavailable',
          location: '获取所选章节的播放地址',
          message: '暂时无法读取此章节。',
          debugDetail: 'request failed ' * 30,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('audio-back')).hitTestable(), findsOneWidget);
      final retry = find.byKey(const Key('audio-retry'));
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pump();
      await tester.pump();
      expect(source.calls, 2);
      expect(find.text('重试后的队列'), findsOneWidget);
    },
  );

  testWidgets('controls transport and saves before switching tracks', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore();

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: store,
        observer: const AudioPlayerObserver(),
      ),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.byKey(const Key('audio-play-pause')));
    await tester.pump();
    expect(backend.playCalls, 1);

    backend.emitPosition(const Duration(seconds: 20));
    await tester.pump();
    await tester.tap(find.byKey(const Key('audio-seek-forward')));
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 35));

    await tester.ensureVisible(find.byKey(const Key('audio-settings')));
    await tester.tap(find.byKey(const Key('audio-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audio-rate-125')));
    await tester.pump();
    expect(backend.rates.last, 1.25);
    await tester.tap(find.byKey(const Key('audio-settings-close')));
    await tester.pumpAndSettle();

    backend.emitPosition(const Duration(seconds: 37));
    await tester.pump();
    await tester.tap(find.byKey(const Key('audio-next')));
    await tester.pump();
    await tester.pump();

    expect(store.saved, isNotEmpty);
    expect(
      store.saved.any((progress) => progress.trackId == 'track-1'),
      isTrue,
    );
    expect(backend.nextCalls, 1);
    expect(find.text('第二章 风经过窗口'), findsOneWidget);
  });

  testWidgets('autoplays the selected chapter by default', (tester) async {
    final backend = _FakeAudioBackend();

    await tester.pumpWidget(
      MaterialApp(
        home: AudioPlayerView(
          collectionId: 'book',
          dataSource: _FakeAudioDataSource(),
          stateStore: _FakeAudioStateStore(),
          backend: backend,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(backend.playCalls, 0);
    expect(backend.snapshot.playing, isTrue);
  });

  testWidgets('prefetches source tracks before the queue reaches its tail', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final dataSource = _ContinuableAudioDataSource();

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: _FakeAudioStateStore(),
        observer: const AudioPlayerObserver(),
        dataSource: dataSource,
      ),
    );
    await tester.pump();
    await tester.pump();

    backend.emitPosition(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(dataSource.followingCalls, 1);
    expect(backend.tracks.map((track) => track.id), <String>[
      'track-1',
      'track-2',
    ]);
  });

  testWidgets('sleep timer pauses and exit flushes the latest position', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore();
    final observer = _RecordingObserver();
    final controller = AudioPlayerController();

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: store,
        observer: observer,
        controller: controller,
      ),
    );
    await tester.pump();
    await tester.pump();

    await controller.play();
    await controller.setSleepTimer(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 21));
    await tester.pump();
    expect(backend.pauseCalls, 1);

    backend.emitPosition(const Duration(seconds: 33));
    await tester.pump();
    await tester.tap(find.byKey(const Key('audio-back')));
    await tester.pump();
    await tester.pump();

    expect(observer.exitProgress?.trackId, 'track-1');
    expect(observer.exitProgress?.position, const Duration(seconds: 33));
    expect(store.saved.last.position, const Duration(seconds: 33));

    controller.dispose();
  });

  testWidgets('a stale first load cannot overwrite a retry result', (
    tester,
  ) async {
    final firstLoad = Completer<AudioPlaylist>();
    final dataSource = _SequencedDataSource(firstLoad);
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore();
    final controller = AudioPlayerController();

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: store,
        observer: const AudioPlayerObserver(),
        controller: controller,
        dataSource: dataSource,
      ),
    );
    await tester.pump();

    await controller.retry();
    await tester.pump();
    await tester.pump();
    expect(find.text('重试后的队列'), findsOneWidget);

    firstLoad.complete(_playlist(title: '过期队列'));
    await tester.pump();
    await tester.pump();
    expect(find.text('重试后的队列'), findsOneWidget);
    expect(find.text('过期队列'), findsNothing);

    controller.dispose();
  });

  testWidgets(
    'blocked backend initialization stays loading and latest retry wins',
    (tester) async {
      final firstOpen = Completer<void>();
      final secondOpen = Completer<void>();
      final backend = _FakeAudioBackend(
        openGates: <Completer<void>>[firstOpen, secondOpen],
      );
      final store = _FakeAudioStateStore(
        initial: AudioPlaybackProgress(
          collectionId: 'book',
          trackId: 'track-2',
          position: const Duration(seconds: 9),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final controller = AudioPlayerController();
      final dataSource = _ImmediateSequencedDataSource(<AudioPlaylist>[
        _singleTrackPlaylist(title: '旧 open 队列'),
        _playlist(title: '最终队列'),
      ]);

      await tester.pumpWidget(
        _testHost(
          backend: backend,
          store: store,
          observer: const AudioPlayerObserver(),
          controller: controller,
          dataSource: dataSource,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(backend.openCalls, 1);
      expect(controller.snapshot.status, AudioPlayerStatus.loading);
      await controller.play();
      expect(backend.playCalls, 0);

      unawaited(controller.retry());
      await tester.pump();
      await tester.pump();
      expect(dataSource.calls, 2);
      expect(backend.openCalls, 1);
      expect(controller.snapshot.status, AudioPlayerStatus.loading);

      firstOpen.complete();
      await tester.pump();
      await tester.pump();
      expect(backend.openCalls, 2);
      expect(controller.snapshot.status, AudioPlayerStatus.loading);

      secondOpen.complete();
      await tester.pumpAndSettle();
      expect(controller.snapshot.status, AudioPlayerStatus.ready);
      expect(controller.snapshot.collectionTitle, '最终队列');
      expect(controller.snapshot.currentTrack?.id, 'track-2');
      expect(backend.seeks, contains(const Duration(seconds: 9)));

      controller.dispose();
    },
  );

  testWidgets('repeated snapshots report one backend failure until cleared', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final observer = _RecordingObserver();

    await tester.pumpWidget(
      _testHost(
        backend: backend,
        store: _FakeAudioStateStore(),
        observer: observer,
      ),
    );
    await tester.pump();
    await tester.pump();

    backend.emitError('decoder failed');
    backend.emitPosition(const Duration(seconds: 1));
    backend.emitPosition(const Duration(seconds: 2));
    await tester.pump();
    expect(observer.failureCalls, 1);
    expect(find.byKey(const Key('audio-inline-failure')), findsOneWidget);
    expect(find.textContaining('技术原因：decoder failed'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('audio-inline-failure'))).dy,
      lessThan(200),
    );

    backend.clearError();
    backend.emitError('decoder failed');
    await tester.pump();
    expect(observer.failureCalls, 2);
  });

  testWidgets('system back is intercepted and flushes through exit observer', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore();
    final navigatorKey = GlobalKey<NavigatorState>();
    final observer = _PoppingObserver(navigatorKey);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Center(child: Text('宿主页'))),
      ),
    );
    navigatorKey.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _motionDisabled(
          AudioPlayerView(
            collectionId: 'book',
            dataSource: _FakeAudioDataSource(),
            stateStore: store,
            observer: observer,
            backend: backend,
            saveInterval: const Duration(hours: 1),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump();

    backend.emitPosition(const Duration(seconds: 51));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(AudioPlayerView), findsNothing);
    expect(find.text('宿主页'), findsOneWidget);
    expect(observer.exitCalls, 1);
    expect(observer.exitProgress?.position, const Duration(seconds: 51));
    expect(store.saved.last.position, const Duration(seconds: 51));
    expect(navigatorKey.currentState!.canPop(), isFalse);
  });

  testWidgets('external removal during a slow flush cannot double-pop', (
    tester,
  ) async {
    final saveGate = Completer<void>();
    final store = _FakeAudioStateStore(saveGate: saveGate);
    final backend = _FakeAudioBackend();
    final navigatorKey = GlobalKey<NavigatorState>();
    final observer = _PoppingObserver(navigatorKey);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Center(child: Text('底层页面'))),
      ),
    );
    final hostRoute = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Center(child: Text('宿主页'))),
    );
    navigatorKey.currentState!.push<void>(hostRoute);
    await tester.pumpAndSettle();
    final playerRoute = MaterialPageRoute<void>(
      builder: (_) => _motionDisabled(
        AudioPlayerView(
          collectionId: 'book',
          dataSource: _FakeAudioDataSource(),
          stateStore: store,
          observer: observer,
          backend: backend,
          saveInterval: const Duration(hours: 1),
        ),
      ),
    );
    navigatorKey.currentState!.push<void>(playerRoute);
    await tester.pumpAndSettle();

    backend.emitPosition(const Duration(seconds: 18));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(store.saved, isNotEmpty);

    navigatorKey.currentState!.removeRoute(playerRoute);
    await tester.pump();
    saveGate.complete();
    await tester.pumpAndSettle();

    expect(observer.exitCalls, 0);
    expect(find.byType(AudioPlayerView), findsNothing);
    expect(find.text('宿主页'), findsOneWidget);
    expect(find.text('底层页面'), findsNothing);
    expect(navigatorKey.currentState!.canPop(), isTrue);
  });

  testWidgets(
    'route teardown releases transport before the final save completes',
    (tester) async {
      final saveGate = Completer<void>();
      final store = _FakeAudioStateStore(saveGate: saveGate);
      final backend = _FakeAudioBackend();
      final controller = AudioPlayerController();
      final navigatorKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          home: const Scaffold(body: Center(child: Text('资源宿主页'))),
        ),
      );
      final playerRoute = MaterialPageRoute<void>(
        builder: (_) => _motionDisabled(
          AudioPlayerView(
            collectionId: 'book',
            dataSource: _FakeAudioDataSource(),
            stateStore: store,
            controller: controller,
            backend: backend,
            saveInterval: const Duration(hours: 1),
          ),
        ),
      );
      navigatorKey.currentState!.push<void>(playerRoute);
      await tester.pumpAndSettle();

      backend.emitPosition(const Duration(seconds: 10));
      await tester.pump();
      unawaited(controller.pause());
      await tester.pump();
      expect(store.saved.map((item) => item.position), <Duration>[
        const Duration(seconds: 10),
      ]);

      backend.emitPosition(const Duration(seconds: 20));
      await tester.pump();
      navigatorKey.currentState!.removeRoute(playerRoute);
      await tester.pump();

      expect(controller.isAttached, isFalse);
      expect(backend.disposeCalls, 1);
      expect(store.saved.map((item) => item.position), <Duration>[
        const Duration(seconds: 10),
      ]);

      saveGate.complete();
      await tester.pumpAndSettle();
      expect(store.saved.map((item) => item.position), <Duration>[
        const Duration(seconds: 10),
        const Duration(seconds: 20),
      ]);

      controller.dispose();
    },
  );

  testWidgets('exit can be requested again when the host keeps the route', (
    tester,
  ) async {
    final backend = _FakeAudioBackend();
    final store = _FakeAudioStateStore();
    final observer = _RecordingObserver();

    await tester.pumpWidget(
      _testHost(backend: backend, store: store, observer: observer),
    );
    await tester.pump();
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(AudioPlayerView), findsOneWidget);
    expect(observer.exitCalls, 2);
  });

  testWidgets('system back pops one route when no observer is supplied', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final backend = _FakeAudioBackend();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Center(child: Text('默认宿主页'))),
      ),
    );
    navigatorKey.currentState!.push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _motionDisabled(
          AudioPlayerView(
            collectionId: 'book',
            dataSource: _FakeAudioDataSource(),
            stateStore: _FakeAudioStateStore(),
            backend: backend,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(AudioPlayerView), findsNothing);
    expect(find.text('默认宿主页'), findsOneWidget);
    expect(navigatorKey.currentState!.canPop(), isFalse);
  });
}

Widget _motionDisabled(Widget child) => MediaQuery(
  data: const MediaQueryData(disableAnimations: true),
  child: child,
);

Widget _testHost({
  required _FakeAudioBackend backend,
  required _FakeAudioStateStore store,
  required AudioPlayerObserver observer,
  AudioPlayerController? controller,
  AudioPlayerDataSource? dataSource,
  bool reduceMotion = true,
  Size size = const Size(390, 844),
  double textScale = 1.15,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData.light(useMaterial3: true),
    home: MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
        disableAnimations: reduceMotion,
      ),
      child: AudioPlayerView(
        collectionId: 'book',
        dataSource: dataSource ?? _FakeAudioDataSource(),
        stateStore: store,
        observer: observer,
        controller: controller,
        backend: backend,
        autoplay: false,
        saveInterval: const Duration(hours: 1),
      ),
    ),
  );
}

AudioPlaylist _playlist({String title = '风声书场'}) => AudioPlaylist(
  collectionId: 'book',
  title: title,
  creator: '讲述者',
  tracks: <AudioTrack>[
    AudioTrack(
      id: 'track-1',
      title: '第一章 从这里开始',
      collectionTitle: title,
      creator: '讲述者',
      resource: Uri.parse('https://example.test/audio/1.mp3'),
      httpHeaders: const <String, String>{'Authorization': 'test'},
    ),
    AudioTrack(
      id: 'track-2',
      title: '第二章 风经过窗口',
      collectionTitle: title,
      creator: '讲述者',
      resource: Uri.parse('https://example.test/audio/2.mp3'),
    ),
  ],
);

AudioPlaylist _singleTrackPlaylist({required String title}) => AudioPlaylist(
  collectionId: 'book',
  title: title,
  tracks: <AudioTrack>[
    AudioTrack(
      id: 'track-1',
      title: '旧队列曲目',
      resource: Uri.parse('https://example.test/audio/old.mp3'),
    ),
  ],
);

final class _FakeAudioDataSource implements AudioPlayerDataSource {
  @override
  Future<AudioPlaylist> loadPlaylist(String collectionId) async => _playlist();
}

final class _ContinuableAudioDataSource
    implements AudioPlaylistContinuationDataSource {
  int followingCalls = 0;

  @override
  Future<AudioPlaylist> loadPlaylist(String collectionId) async =>
      _singleTrackPlaylist(title: '连续播放');

  @override
  Future<List<AudioTrack>> loadFollowingTracks(
    String collectionId, {
    required String afterTrackId,
    required int limit,
  }) async {
    followingCalls++;
    if (afterTrackId != 'track-1') return const <AudioTrack>[];
    return <AudioTrack>[
      AudioTrack(
        id: 'track-2',
        title: '下一章',
        resource: Uri.parse('https://example.test/audio/2.mp3'),
      ),
    ];
  }
}

final class _FailingAudioDataSource implements AudioPlayerDataSource {
  const _FailingAudioDataSource();

  @override
  Future<AudioPlaylist> loadPlaylist(String collectionId) =>
      throw const AudioPlayerLoadException(
        code: 'audio_selected_resource_unavailable',
        location: '所选章节的播放地址',
        message: '数据源未返回播放地址。',
        debugDetail: 'Runtime request failed at getContent',
      );
}

final class _SequencedDataSource implements AudioPlayerDataSource {
  _SequencedDataSource(this.firstLoad);

  final Completer<AudioPlaylist> firstLoad;
  int calls = 0;

  @override
  Future<AudioPlaylist> loadPlaylist(String collectionId) {
    calls++;
    if (calls == 1) return firstLoad.future;
    return Future<AudioPlaylist>.value(_playlist(title: '重试后的队列'));
  }
}

final class _ImmediateSequencedDataSource implements AudioPlayerDataSource {
  _ImmediateSequencedDataSource(this.playlists);

  final List<AudioPlaylist> playlists;
  int calls = 0;

  @override
  Future<AudioPlaylist> loadPlaylist(String collectionId) async {
    final index = calls.clamp(0, playlists.length - 1);
    calls++;
    return playlists[index];
  }
}

final class _FakeAudioStateStore implements AudioPlaybackStateStore {
  _FakeAudioStateStore({this.initial, this.saveGate});

  final AudioPlaybackProgress? initial;
  final Completer<void>? saveGate;
  final List<AudioPlaybackProgress> saved = <AudioPlaybackProgress>[];

  @override
  Future<AudioPlaybackProgress?> loadProgress(String collectionId) async =>
      initial;

  @override
  Future<void> saveProgress(AudioPlaybackProgress progress) async {
    saved.add(progress);
    await saveGate?.future;
  }
}

final class _RecordingObserver extends AudioPlayerObserver {
  int exitCalls = 0;
  int failureCalls = 0;
  AudioPlaybackProgress? exitProgress;

  @override
  Future<void> onExitRequested(AudioPlaybackProgress? progress) async {
    exitCalls++;
    exitProgress = progress;
  }

  @override
  Future<void> onFailure(AudioPlayerFailure failure) async {
    failureCalls++;
  }
}

final class _PoppingObserver extends AudioPlayerObserver {
  _PoppingObserver(this.navigatorKey);

  final GlobalKey<NavigatorState> navigatorKey;
  int exitCalls = 0;
  AudioPlaybackProgress? exitProgress;

  @override
  Future<void> onExitRequested(AudioPlaybackProgress? progress) async {
    exitCalls++;
    exitProgress = progress;
    final navigator = navigatorKey.currentState;
    if (navigator != null && navigator.canPop()) navigator.pop();
  }
}

final class _FakeAudioBackend implements AudioPlaybackBackend {
  _FakeAudioBackend({
    List<Completer<void>> openGates = const <Completer<void>>[],
  }) : _openGates = List<Completer<void>>.of(openGates);

  final List<Completer<void>> _openGates;
  final StreamController<AudioPlaybackBackendSnapshot> _controller =
      StreamController<AudioPlaybackBackendSnapshot>.broadcast(sync: true);
  AudioPlaybackBackendSnapshot _snapshot = const AudioPlaybackBackendSnapshot(
    duration: Duration(minutes: 2),
  );

  List<AudioTrack> tracks = const <AudioTrack>[];
  int? openedInitialIndex;
  int openCalls = 0;
  int disposeCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int nextCalls = 0;
  int previousCalls = 0;
  final List<Duration> seeks = <Duration>[];
  final List<double> rates = <double>[];
  final List<double> volumes = <double>[];

  @override
  AudioPlaybackBackendSnapshot get snapshot => _snapshot;

  @override
  Stream<AudioPlaybackBackendSnapshot> get snapshots => _controller.stream;

  void _emit(AudioPlaybackBackendSnapshot value) {
    _snapshot = value;
    _controller.add(value);
  }

  void emitPosition(Duration position) {
    _emit(_snapshot.copyWith(position: position));
  }

  void emitError(String message) {
    _emit(_snapshot.copyWith(errorMessage: message));
  }

  void clearError() {
    _emit(_snapshot.copyWith(clearError: true));
  }

  @override
  Future<void> open(
    List<AudioTrack> tracks, {
    required int initialIndex,
    bool play = false,
  }) async {
    final callIndex = openCalls;
    openCalls++;
    this.tracks = List<AudioTrack>.of(tracks);
    openedInitialIndex = initialIndex;
    _emit(
      AudioPlaybackBackendSnapshot(
        currentIndex: initialIndex,
        duration: const Duration(minutes: 2),
        playing: play,
        buffering: true,
      ),
    );
    if (callIndex < _openGates.length) {
      await _openGates[callIndex].future;
    }
    _emit(
      AudioPlaybackBackendSnapshot(
        currentIndex: initialIndex,
        duration: const Duration(minutes: 2),
        playing: play,
      ),
    );
  }

  @override
  Future<void> append(List<AudioTrack> tracks) async {
    this.tracks = <AudioTrack>[...this.tracks, ...tracks];
  }

  @override
  Future<void> play() async {
    playCalls++;
    _emit(_snapshot.copyWith(playing: true));
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    _emit(_snapshot.copyWith(playing: false));
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    _emit(_snapshot.copyWith(position: position));
  }

  @override
  Future<void> setRate(double rate) async {
    rates.add(rate);
    _emit(_snapshot.copyWith(rate: rate));
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
    _emit(_snapshot.copyWith(volume: volume));
  }

  @override
  Future<void> previous() async {
    previousCalls++;
    final index = (_snapshot.currentIndex - 1).clamp(0, tracks.length - 1);
    _emit(_snapshot.copyWith(currentIndex: index, position: Duration.zero));
  }

  @override
  Future<void> next() async {
    nextCalls++;
    final index = (_snapshot.currentIndex + 1).clamp(0, tracks.length - 1);
    _emit(_snapshot.copyWith(currentIndex: index, position: Duration.zero));
  }

  @override
  Future<void> jump(int index) async {
    _emit(_snapshot.copyWith(currentIndex: index, position: Duration.zero));
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _controller.close();
  }
}
