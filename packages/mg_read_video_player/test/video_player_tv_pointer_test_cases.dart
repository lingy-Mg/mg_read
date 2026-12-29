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
