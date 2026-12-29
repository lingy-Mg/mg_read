/// Desktop picture gestures exercise the actual chrome and controller.
part of 'video_player_layout_test.dart';

void _registerPointerTests() {
  const picture = Offset(280, 220);
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('desktop digits seek by percentage only with a duration', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(_playerApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit5);
    await tester.pump();
    expect(backend.seeks.single, const Duration(minutes: 12));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    backend.state.value = backend.state.value.copyWith(duration: Duration.zero);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(backend.seeks, hasLength(1));
  }, variant: desktop);

  Future<void> wheel(
    WidgetTester tester,
    Offset delta, {
    Offset at = picture,
  }) => tester.sendEventToBinding(
    PointerScrollEvent(position: at, scrollDelta: delta),
  );

  testWidgets(
    'desktop double click toggles fullscreen without also changing playback',
    (tester) async {
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(backend: _Backend(), controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(picture, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(picture, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.snapshot.fullscreenRequested, isTrue);
      expect(controller.snapshot.playing, isTrue);
      await tester.tapAt(picture, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.snapshot.playing, isFalse);
      expect(controller.snapshot.fullscreenRequested, isTrue);
    },
    variant: desktop,
  );

  testWidgets(
    'desktop drag previews until release and ignores cancellation and unknown duration',
    (tester) async {
      final backend = _Backend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      final preview = find.byKey(const Key('video-player-seek-preview'));
      Future<TestGesture> drag() async {
        final mouse = await tester.startGesture(
          picture,
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveBy(const Offset(40, 0));
        await mouse.moveBy(const Offset(160, 0));
        await tester.pump();
        return mouse;
      }

      final canceled = await drag();
      expect(preview, findsOneWidget);
      expect(backend.seeks, isEmpty);
      await canceled.cancel();
      await tester.pump();
      expect(preview, findsNothing);
      expect(backend.seeks, isEmpty);
      final committed = await drag();
      final slider = tester.widget<Slider>(
        find.byKey(const Key('video-player-slider')),
      );
      expect(slider.value, greaterThan(0));
      expect(backend.seeks, isEmpty);
      await committed.up();
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      expect(backend.seeks.single.inMilliseconds, slider.value);
      expect(backend.state.value.playing, isTrue);

      backend.state.value = backend.state.value.copyWith(
        duration: Duration.zero,
      );
      await tester.pump();
      final unknown = await drag();
      expect(preview, findsNothing);
      await unknown.up();
      await tester.pump(kDoubleTapTimeout);
      expect(backend.seeks, hasLength(1));
      expect(backend.state.value.playing, isTrue);
    },
    variant: desktop,
  );

  testWidgets(
    'desktop wheel and trackpad change player volume on the picture only',
    (tester) async {
      final backend = _Backend();
      final observer = _Observer();
      await tester.pumpWidget(_playerApp(backend: backend, observer: observer));
      await tester.pumpAndSettle();
      const down = Offset(0, 100);
      await wheel(
        tester,
        down,
        at: tester.getCenter(find.byKey(const Key('video-player-settings'))),
      );
      await wheel(tester, const Offset(120, 10));
      await tester.pump();
      expect(backend.volumes, isEmpty);
      await wheel(tester, down);
      await tester.pump();
      expect(backend.volumes.single, 95);
      expect(find.text('音量 95%'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      final trackpad = await tester.createGesture(
        kind: PointerDeviceKind.trackpad,
      );
      await trackpad.panZoomStart(picture);
      await trackpad.panZoomUpdate(picture, pan: -down);
      await trackpad.panZoomEnd();
      await tester.pump(const Duration(milliseconds: 300));
      expect(backend.volumes.last, 90);
      expect(find.text('音量 90%'), findsOneWidget);
      await trackpad.panZoomStart(picture);
      await trackpad.panZoomUpdate(picture, pan: -down, scale: 1.2);
      await trackpad.panZoomEnd();
      await trackpad.panZoomStart(picture);
      await trackpad.panZoomUpdate(picture, pan: const Offset(100, 0));
      await trackpad.panZoomEnd();
      await tester.pump(const Duration(seconds: 1));
      expect(backend.volumes, [95, 90]);
      expect(backend.seeks, isEmpty);
      expect(observer.systemVolumes, isEmpty);
      expect(
        find.byKey(const Key('video-player-volume-feedback')),
        findsNothing,
      );
    },
    variant: desktop,
  );

  testWidgets(
    'desktop scroll bursts with a slow backend apply the latest accumulated volume',
    (tester) async {
      final backend = _SlowVolumeBackend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      for (var index = 0; index < 5; index++) {
        await wheel(tester, const Offset(0, 100));
      }
      await wheel(tester, const Offset(0, -100));
      await tester.pump();
      expect(find.text('音量 80%'), findsOneWidget);
      expect(backend.volumes, isEmpty);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 120));
      expect(backend.volumes, [95, 80]);
      expect(backend.state.value.volume, 80);
    },
    variant: desktop,
  );
}

final class _SlowVolumeBackend extends _Backend {
  @override
  Future<void> setVolume(double volume) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await super.setVolume(volume);
  }
}
