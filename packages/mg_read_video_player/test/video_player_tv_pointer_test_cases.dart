/// TV gestures use the actual pointer kind, independently of host platform.
part of 'video_player_view_test.dart';

void _registerTvPointerTests() {
  const stage = Offset(200, 80);

  Future<VideoPlayerController> mount(
    WidgetTester tester,
    _FakeVideoBackend backend, {
    bool reduceMotion = false,
    VideoContent? content,
  }) async {
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion),
          child: child!,
        ),
        home: VideoPlayerView(
          tvMode: true,
          contentId: content?.id ?? 'show',
          dataSource: content == null
              ? const _ImmediateDataSource()
              : _FixedDataSource(content),
          stateStore: _RecordingStore(),
          controller: controller,
          backendFactory: () => backend,
          controlsAutoHideDelay: const Duration(seconds: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets(
    'TV phone remote shows accumulated seeks, reverses and stops at the controls',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = await mount(tester, backend);
      Future<void> press(VideoRemoteKey key) async {
        await controller.handleRemoteKey(key);
        await tester.pump(const Duration(milliseconds: 200));
      }

      await press(VideoRemoteKey.right);
      await press(VideoRemoteKey.right);
      expect(find.text('快进 20 秒'), findsOneWidget);
      await press(VideoRemoteKey.left);
      expect(find.text('快退 10 秒'), findsOneWidget);
      await press(VideoRemoteKey.down);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('video-player-key-seek')), findsNothing);
      await press(VideoRemoteKey.right);
      expect(find.textContaining('后退 10 秒'), findsOneWidget);
      expect(backend.seekCalls, [
        const Duration(seconds: 10),
        const Duration(seconds: 20),
        const Duration(seconds: 10),
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TV returns to the menu opener across touch, remote selection and Back',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = await mount(tester, backend, reduceMotion: true);
      Future<void> press(VideoRemoteKey key) async {
        await controller.handleRemoteKey(key);
        await tester.pumpAndSettle();
      }

      void expectFocus(String name) {
        final button = tester.widget<FilledButton>(
          find.byKey(Key('tv-video-$name')),
        );
        expect(button.focusNode!.hasPrimaryFocus, isTrue, reason: name);
      }

      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.playing, isFalse);
      await tester.tap(find.byKey(const Key('tv-video-rate')));
      await tester.pumpAndSettle();
      await press(VideoRemoteKey.right);
      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.rate, 1.25);
      expectFocus('rate');
      await press(VideoRemoteKey.confirm);
      await press(VideoRemoteKey.left);
      await press(VideoRemoteKey.back);
      expect(controller.snapshot.rate, 1.25);
      expectFocus('rate');
      await press(VideoRemoteKey.right);
      expectFocus('fit');
      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.fitMode, VideoFitMode.cover);
      await tester.tap(find.byKey(const Key('tv-video-episodes')));
      await tester.pumpAndSettle();
      await press(VideoRemoteKey.back);
      expectFocus('episodes');
      await press(VideoRemoteKey.right);
      expectFocus('next');
      expect(backend.seekCalls, isEmpty);
      expect(backend.openCalls, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TV remote Back discards a drag before the original pointer is cancelled',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = await mount(tester, backend);
      await controller.handleRemoteKey(VideoRemoteKey.up);
      await tester.pumpAndSettle();
      final timeline = find.byKey(const Key('tv-video-progress'));
      final drag = await tester.startGesture(tester.getCenter(timeline));
      await drag.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(find.textContaining('定位'), findsOneWidget);
      await controller.handleRemoteKey(VideoRemoteKey.back);
      await tester.pumpAndSettle();
      expect(timeline, findsNothing);
      await drag.cancel();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(backend.seekCalls, isEmpty);
      await controller.handleRemoteKey(VideoRemoteKey.right);
      await tester.pump();
      expect(backend.seekCalls, [const Duration(seconds: 10)]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TV unknown duration cancels a drag and disables seeking without blocking playback options',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = await mount(tester, backend);
      await controller.handleRemoteKey(VideoRemoteKey.up);
      await tester.pumpAndSettle();
      final timeline = find.byKey(const Key('tv-video-progress'));
      final gesture = await tester.startGesture(tester.getCenter(timeline));
      await gesture.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(find.textContaining('定位'), findsOneWidget);
      backend.state.value = backend.state.value.copyWith(
        duration: Duration.zero,
      );
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.textContaining('定位'), findsNothing);
      expect(find.textContaining('--:--'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tv-video-forward')));
      await tester.pumpAndSettle();
      expect(backend.seekCalls, isEmpty);
      await tester.tap(find.byKey(const Key('tv-video-auto-advance')));
      await tester.pumpAndSettle();
      expect(controller.snapshot.autoAdvance, isFalse);
      expect(controller.snapshot.playing, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TV large text keeps the title and focused rate visible on a short screen',
    (tester) async {
      tester.view.physicalSize = const Size(720, 360);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = await mount(tester, _FakeVideoBackend());
      await controller.handleRemoteKey(VideoRemoteKey.confirm);
      await controller.setRate(3);
      await controller.handleRemoteKey(VideoRemoteKey.up);
      await tester.pumpAndSettle();
      final viewport = tester.getRect(
        find.byKey(const Key('tv-video-controls-scroll')),
      );
      expect(
        tester.getRect(find.text('演示视频')).top,
        greaterThanOrEqualTo(viewport.top),
      );
      expect(
        tester.getRect(find.byKey(const Key('tv-video-exit'))).bottom,
        lessThanOrEqualTo(viewport.bottom),
      );
      final rate = find.byKey(const Key('tv-video-rate'));
      await tester.tap(rate);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tv-video-rate-3.0')).hitTestable(),
        findsOneWidget,
      );
      await controller.handleRemoteKey(VideoRemoteKey.left);
      await tester.pumpAndSettle();
      await controller.handleRemoteKey(VideoRemoteKey.confirm);
      await tester.pumpAndSettle();
      expect(controller.snapshot.rate, 2.5);
      expect(
        tester.widget<FilledButton>(rate).focusNode!.hasPrimaryFocus,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TV single and double taps follow the pointer without firing twice',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = await mount(tester, backend);
      Future<void> tap(PointerDeviceKind kind, {bool twice = false}) async {
        await tester.tapAt(stage, kind: kind);
        if (twice) {
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(stage, kind: kind);
        }
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
      }

      await tap(PointerDeviceKind.touch);
      expect(controller.snapshot.controlsVisible, isTrue);
      expect(backend.state.value.playing, isTrue);
      await tap(PointerDeviceKind.touch, twice: true);
      expect(backend.state.value.playing, isFalse);
      expect(controller.snapshot.fullscreenRequested, isFalse);
      await tap(PointerDeviceKind.mouse);
      expect(backend.state.value.playing, isTrue);
      await tap(PointerDeviceKind.mouse, twice: true);
      expect(controller.snapshot.fullscreenRequested, isTrue);
      expect(backend.state.value.playing, isTrue);
      expect(backend.pauseCount, 1);
    },
  );

  for (final (kind, reduceMotion) in [
    (PointerDeviceKind.touch, false),
    (PointerDeviceKind.mouse, false),
    (PointerDeviceKind.touch, true),
  ]) {
    testWidgets(
      'TV timeline previews, cancels and commits once with $kind (reduced motion $reduceMotion)',
      (tester) async {
        final backend = _FakeVideoBackend();
        final controller = await mount(
          tester,
          backend,
          reduceMotion: reduceMotion,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        final timeline = find.byKey(const Key('tv-video-progress'));
        final rect = tester.getRect(timeline);
        final time = find.byKey(const Key('tv-video-time'));
        final initial = tester.widget<Text>(time).data;
        Future<TestGesture> drag() async {
          final gesture = await tester.startGesture(rect.center, kind: kind);
          await gesture.moveBy(const Offset(60, 0));
          await gesture.moveBy(const Offset(120, 0));
          await tester.pump(const Duration(seconds: 2));
          expect(controller.snapshot.controlsVisible, isTrue);
          expect(tester.widget<Text>(time).data, isNot(initial));
          expect(backend.seekCalls, isEmpty);
          return gesture;
        }

        final cancelled = await drag();
        await cancelled.cancel();
        await tester.pump();
        expect(backend.seekCalls, isEmpty);
        expect(tester.widget<Text>(time).data, initial);
        final committed = await drag();
        await committed.up();
        await tester.pumpAndSettle();
        expect(
          backend.seekCalls.single,
          greaterThan(const Duration(seconds: 70)),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(backend.seekCalls, hasLength(1));
        await tester.pump(const Duration(seconds: 2));
        expect(controller.snapshot.controlsVisible, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pumpAndSettle();
        expect(
          backend.seekCalls.last,
          backend.seekCalls.first - const Duration(seconds: 10),
        );
      },
    );
  }

  testWidgets(
    'TV compact touch picks a group and episode and returns directions to the picture',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = await mount(
        tester,
        _FakeVideoBackend(),
        content: _seasonContent(),
      );
      await tester.tapAt(stage);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final episodes = find.byKey(const Key('tv-video-episodes'));
      await tester.ensureVisible(episodes);
      await tester.pump();
      await tester.tap(episodes);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('video-player-group-season-2')));
      await tester.pump();
      await tester.tap(
        find.byKey(const Key('video-player-episode-season-2-episode-1')),
      );
      await tester.pumpAndSettle();
      expect(controller.snapshot.activeGroupId, 'season-2');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.snapshot.position, const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TV hover keeps controls visible until exit or remote navigation',
    (tester) async {
      final controller = await mount(tester, _FakeVideoBackend());
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: stage);
      await mouse.moveTo(stage + const Offset(20, 0));
      await tester.pumpAndSettle();
      final button = tester.getCenter(find.byKey(const Key('tv-video-play')));
      await mouse.moveTo(button);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.snapshot.controlsVisible, isTrue);
      await mouse.moveTo(stage);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.snapshot.controlsVisible, isFalse);
      await mouse.moveTo(button);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(controller.snapshot.controlsVisible, isFalse);
      await mouse.removePointer();
    },
  );

  testWidgets(
    'TV wheel and trackpad adjust volume over the picture only, menus remain clickable',
    (tester) async {
      final controller = await mount(tester, _FakeVideoBackend());
      Future<void> wheel(Offset at) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: at, scrollDelta: const Offset(0, 100)),
        );
        await tester.pumpAndSettle();
      }

      await wheel(stage);
      expect(controller.snapshot.volume, 95);
      final trackpad = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await trackpad.panZoomStart(stage);
      await trackpad.panZoomUpdate(stage, pan: const Offset(0, -100));
      await trackpad.panZoomEnd();
      await tester.pumpAndSettle();
      expect(controller.snapshot.volume, 90);
      final rate = find.byKey(const Key('tv-video-rate'));
      await wheel(tester.getCenter(rate));
      expect(controller.snapshot.volume, 90);
      await tester.tap(rate, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.tap(find.text('1.5×'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(controller.snapshot.rate, 1.5);
      expect(controller.snapshot.playing, isTrue);
    },
  );
}
