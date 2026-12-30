/// Touch regressions using the production player and a controllable backend.
part of 'video_player_layout_test.dart';

void _registerTouchTests() {
  const right = Offset(690, 230);
  const left = Offset(100, 230);

  Future<void> twice(WidgetTester tester, Offset position) async {
    await tester.tapAt(position);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(position);
    await tester.pump();
  }

  testWidgets('full screen lock does not turn the rewind target into unlock', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final backend = _Backend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _playerApp(backend: backend, controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('video-player-fullscreen')));
    await tester.pumpAndSettle();
    final rewind = tester.getCenter(find.byIcon(Icons.replay_10_rounded));
    final lock = find.byKey(const Key('video-player-controls-lock'));
    await tester.tap(lock);
    await tester.pumpAndSettle();
    await twice(tester, rewind);
    await tester.pumpAndSettle();
    expect(controller.snapshot.controlsLocked, isTrue);
    expect(backend.seeks, isEmpty);
    await tester.tap(lock);
    await tester.pumpAndSettle();
    expect(controller.snapshot.controlsLocked, isFalse);
    await tester.tap(lock);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.snapshot.controlsLocked, isFalse);
    expect(controller.snapshot.fullscreenRequested, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.snapshot.fullscreenRequested, isFalse);
  });

  testWidgets('repeated episode activation closes settings only once', (
    tester,
  ) async {
    final backend = _Backend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _playerApp(backend: backend, controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('video-player-fullscreen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('video-player-settings')));
    await tester.pumpAndSettle();
    final next = find.byKey(const Key('video-player-next-episode'));
    final activate = tester
        .widget<TextButton>(
          find.descendant(of: next, matching: find.byType(TextButton)),
        )
        .onPressed!;
    activate();
    activate();
    await tester.pumpAndSettle();
    expect(controller.snapshot.activeEpisodeId, 'episode-2');
    expect(controller.snapshot.fullscreenRequested, isTrue);
    expect(find.byKey(const Key('video-player-settings-sheet')), findsNothing);
    expect(controller.snapshot.playing, isTrue);
  });

  for (final reduceMotion in [false, true]) {
    testWidgets(
      'settings cancels a resting finger before it can seek or accelerate (reduced motion $reduceMotion)',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduceMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final backend = _Backend();
        final controller = VideoPlayerController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _playerApp(backend: backend, controller: controller),
        );
        await tester.pumpAndSettle();
        final settings = find.byKey(const Key('video-player-settings'));
        const point = Offset(80, 255);
        for (final hold in [true, false]) {
          final finger = await tester.startGesture(point);
          await tester.pump(const Duration(milliseconds: 90));
          await tester.tap(settings);
          await tester.pump();
          if (hold) {
            await tester.pump(kLongPressTimeout);
          } else {
            await finger.moveBy(const Offset(160, 0));
            await tester.pump();
          }
          await finger.up();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('video-player-settings-sheet')),
            findsOneWidget,
          );
          expect(backend.rates, isEmpty);
          expect(backend.seeks, isEmpty);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(settings.hitTestable(), findsOneWidget);
        }
        final fresh = await tester.startGesture(point);
        await tester.pump(kLongPressTimeout);
        await fresh.up();
        await tester.pumpAndSettle();
        expect(backend.rates, [2, 1]);
        expect(controller.snapshot.playing, isTrue);
        await tester.tap(find.byKey(const Key('video-player-rate-quick')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('video-player-rate-1-25')));
        await tester.pumpAndSettle();
        expect(backend.rates.last, 1.25);
        await tester.tap(settings);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('video-player-rate-1-5')));
        await tester.pumpAndSettle();
        expect(backend.rates.last, 1.5);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('video-player-settings-sheet')),
          findsNothing,
        );
      },
    );
  }

  testWidgets('side taps accumulate, preserve pause and respect both ends', (
    tester,
  ) async {
    final backend = _Backend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _playerApp(backend: backend, controller: controller),
    );
    await tester.pumpAndSettle();
    await controller.pause();
    await controller.toggleControls();
    await tester.pumpAndSettle();

    await twice(tester, right);
    expect(backend.seeks.single, const Duration(seconds: 10));
    expect(find.text('快进 10 秒'), findsOneWidget);
    await tester.tapAt(right);
    await tester.pump();
    expect(backend.seeks.last, const Duration(seconds: 20));
    expect(find.text('快进 20 秒'), findsOneWidget);
    expect(find.text('0:20'), findsOneWidget);
    expect(controller.snapshot.controlsVisible, isFalse);
    expect(controller.snapshot.playing, isFalse);

    await twice(tester, left);
    expect(backend.seeks.last, const Duration(seconds: 10));
    expect(find.text('后退 10 秒'), findsOneWidget);
    await tester.tapAt(left);
    await tester.pump();
    await tester.tapAt(left);
    await tester.pump();
    expect(backend.seeks.last, Duration.zero);
    expect(backend.seeks, hasLength(4));
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byKey(const Key('video-player-gesture-hud')), findsNothing);

    await controller.seek(const Duration(minutes: 23, seconds: 57));
    await tester.pumpAndSettle();
    await twice(tester, right);
    expect(backend.seeks.last, const Duration(minutes: 24));
    expect(find.text('快进 3 秒'), findsOneWidget);
    expect(controller.snapshot.playing, isFalse);
  });

  testWidgets('rapid taps coalesce while a slow seek is waiting', (
    tester,
  ) async {
    final backend = _SlowSeekBackend();
    await tester.pumpWidget(_playerApp(backend: backend));
    await tester.pumpAndSettle();
    await twice(tester, right);
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(right);
      await tester.pump(const Duration(milliseconds: 70));
    }
    expect(find.text('快进 50 秒'), findsOneWidget);
    expect(backend.seeks, isEmpty);
    backend.release.complete();
    await tester.pumpAndSettle();
    expect(backend.seeks, [
      const Duration(seconds: 10),
      const Duration(seconds: 50),
    ]);
    expect(backend.state.value.playing, isTrue);
  });

  testWidgets(
    'reverse double tap uses the pending target even after feedback fades',
    (tester) async {
      final backend = _SlowSeekBackend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      await twice(tester, right);
      await tester.tapAt(right);
      await tester.tapAt(right);
      await tester.pump(const Duration(seconds: 1));
      await twice(tester, left);
      expect(find.text('后退 10 秒'), findsOneWidget);
      expect(find.text('0:20'), findsOneWidget);
      backend.release.complete();
      await tester.pumpAndSettle();
      expect(backend.seeks, [
        const Duration(seconds: 10),
        const Duration(seconds: 20),
      ]);
    },
  );

  testWidgets('unknown duration blocks side taps and horizontal swipes', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(_playerApp(backend: backend));
    await tester.pumpAndSettle();
    backend.state.value = backend.state.value.copyWith(duration: Duration.zero);
    await tester.pump();
    await twice(tester, right);
    expect(find.text('暂时无法跳转'), findsOneWidget);
    await tester.dragFrom(left, const Offset(200, 0));
    await tester.pump();
    expect(backend.seeks, isEmpty);
    expect(backend.state.value.playing, isTrue);
  });

  testWidgets('cancel discards an accepted horizontal drag and hold', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(_playerApp(backend: backend));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(left);
    await drag.moveBy(const Offset(50, 0));
    await drag.moveBy(const Offset(140, 0));
    await tester.pump();
    expect(find.text('拖动进度'), findsOneWidget);
    await drag.cancel();
    await tester.pump();
    expect(backend.seeks, isEmpty);
    expect(find.text('拖动进度'), findsNothing);

    await backend.setRate(1.25);
    await tester.pump();
    final hold = await tester.startGesture(right);
    await tester.pump(kLongPressTimeout);
    await hold.moveBy(const Offset(0, -70));
    await tester.pump();
    expect(backend.rates.last, 3);
    await hold.moveBy(const Offset(0, 150));
    await tester.pump();
    expect(backend.rates.last, 1.5);
    await hold.cancel();
    await tester.pumpAndSettle();
    expect(backend.rates, [1.25, 2, 3, 1.5, 1.25]);
    expect(find.byKey(const Key('video-player-gesture-hud')), findsNothing);
  });

  testWidgets(
    'holding never slows high speeds or transfers acceleration to the next episode',
    (tester) async {
      final backend = _Backend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(backend: backend, controller: controller),
      );
      await tester.pumpAndSettle();
      await controller.setRate(2.5);
      await tester.pump();
      final hold = await tester.startGesture(right);
      await tester.pump(kLongPressTimeout);
      expect(backend.rates.last, 3);
      await controller.playNextEpisode();
      await tester.pumpAndSettle();
      await hold.up();
      await tester.pumpAndSettle();
      expect(backend.rates, [2.5, 3, 2.5]);
      expect(controller.snapshot.activeEpisodeId, 'episode-2');
      expect(find.byKey(const Key('video-player-gesture-hud')), findsNothing);
    },
  );

  testWidgets(
    'lock cancels pending taps, drags and asynchronous brightness reads',
    (tester) async {
      final backend = _Backend();
      final controller = VideoPlayerController();
      final observer = _DelayedBrightnessObserver();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(
          backend: backend,
          controller: controller,
          observer: observer,
        ),
      );
      await tester.pumpAndSettle();
      await controller.requestFullscreen(true);
      await tester.pump();
      await tester.tapAt(right);
      await controller.setControlsLocked(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.snapshot.controlsVisible, isTrue);
      await twice(tester, right);
      await tester.longPressAt(right);
      await tester.pump();
      expect(backend.seeks, isEmpty);
      expect(backend.rates, isEmpty);
      await controller.setControlsLocked(false);
      await tester.pumpAndSettle();

      final drag = await tester.startGesture(left);
      await drag.moveBy(const Offset(120, 0));
      await tester.pump();
      await controller.setControlsLocked(true);
      await tester.pump();
      await drag.up();
      expect(backend.seeks, isEmpty);
      expect(find.text('拖动进度'), findsNothing);

      await controller.setControlsLocked(false);
      await tester.pump();
      await tester.dragFrom(left, const Offset(0, -100));
      await tester.pump();
      expect(find.text('读取中'), findsOneWidget);
      await controller.setControlsLocked(true);
      await tester.pump();
      observer.read.complete(.7);
      await tester.pump();
      expect(observer.writes, isEmpty);
      expect(find.byKey(const Key('video-player-gesture-hud')), findsNothing);
    },
  );

  testWidgets('background cancels acceleration and discards a pending skip', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(_playerApp(backend: backend));
    await tester.pumpAndSettle();
    final hold = await tester.startGesture(right);
    await tester.pump(kLongPressTimeout);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    await hold.up();
    expect(backend.rates, [2, 1]);
    expect(backend.state.value.playing, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await tester.tapAt(left);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 400));
    expect(backend.seeks, isEmpty);
    expect(backend.state.value.playing, isTrue);
    expect(
      find.byKey(const Key('video-player-play-pause')).hitTestable(),
      findsOneWidget,
    );
  });
}

final class _SlowSeekBackend extends _Backend {
  final release = Completer<void>();
  @override
  Future<void> seek(Duration position) async {
    await release.future;
    await super.seek(position);
  }
}

final class _DelayedBrightnessObserver extends VideoPlayerObserver {
  final read = Completer<double>();
  final writes = <double>[];

  @override
  Future<double?> onBrightnessReadRequested() => read.future;

  @override
  void onBrightnessRequested(double value) => writes.add(value);
}
