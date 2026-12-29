/// Interaction boundaries exercised on a mounted player and a fake video clock.
part of 'video_player_layout_test.dart';

void _registerInteractionTests() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets(
    'timeline hover is read-only and elapsed time can show remaining',
    (tester) async {
      final backend = _Backend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      backend.state.value = backend.state.value.copyWith(
        position: const Duration(minutes: 3),
      );
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(100, 120));
      await mouse.moveTo(
        tester.getCenter(find.byKey(const Key('video-player-slider'))),
      );
      await tester.pump();
      expect(find.text('12:00'), findsOneWidget);
      expect(backend.seeks, isEmpty);
      await mouse.moveTo(const Offset(100, 120));
      await tester.pump();
      expect(find.byKey(const Key('video-player-hover-time')), findsNothing);
      await mouse.removePointer();
      await tester.tap(find.byKey(const Key('video-player-time')));
      await tester.pump();
      expect(find.text('3:00 / -21:00'), findsOneWidget);
      await tester.tap(find.byKey(const Key('video-player-time')));
      await tester.pump();
      expect(find.text('3:00 / 24:00'), findsOneWidget);
      expect(backend.seeks, isEmpty);
    },
    variant: desktop,
  );

  testWidgets(
    'fine timeline scrub changes sensitivity without jumping or submitting early',
    (tester) async {
      final backend = _Backend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      final slider = find.byKey(const Key('video-player-slider'));
      double value() => tester.widget<Slider>(slider).value;
      final drag = await tester.startGesture(tester.getCenter(slider));
      await tester.pump();
      final start = value();
      await drag.moveBy(const Offset(80, 0));
      await tester.pump();
      final coarse = value();
      expect(coarse, greaterThan(start));
      await drag.moveBy(const Offset(0, -96));
      await tester.pump();
      expect(find.text('精细定位'), findsOneWidget);
      expect(value(), coarse);
      await drag.moveBy(const Offset(80, 0));
      await tester.pump();
      final fine = value();
      expect(fine - coarse, closeTo((coarse - start) / 10, 2));
      await drag.moveBy(const Offset(0, 96));
      await tester.pump();
      expect(value(), fine);
      expect(backend.seeks, isEmpty);
      await drag.up();
      await tester.pumpAndSettle();
      expect(backend.seeks.single.inMilliseconds, fine);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'pinching replaces a drag, cancel discards scale, lock blocks it',
    (tester) async {
      final backend = _Backend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(backend: backend, controller: controller),
      );
      await tester.pumpAndSettle();
      Future<void> pinch(
        double dx, {
        bool cancel = false,
        bool startDragging = false,
      }) async {
        final first = await tester.startGesture(const Offset(160, 205));
        if (startDragging) {
          await first.moveBy(const Offset(48, 0));
          await tester.pump();
          expect(find.text('拖动进度'), findsOneWidget);
        }
        final second = await tester.startGesture(const Offset(600, 205));
        await first.moveBy(Offset(-dx, 0));
        await second.moveBy(Offset(dx, 0));
        await tester.pump();
        if (cancel) {
          await first.cancel();
        } else {
          await first.up();
        }
        await second.up();
        await tester.pumpAndSettle();
        expect(backend.seeks, isEmpty);
        expect(backend.rates, isEmpty);
      }

      await pinch(60, startDragging: true);
      expect(controller.snapshot.fitMode, VideoFitMode.cover);
      await pinch(-60, cancel: true);
      expect(controller.snapshot.fitMode, VideoFitMode.cover);
      await pinch(-60);
      expect(controller.snapshot.fitMode, VideoFitMode.contain);
      await controller.requestFullscreen(true);
      await controller.setControlsLocked(true);
      await tester.pump();
      await pinch(60);
      expect(controller.snapshot.fitMode, VideoFitMode.contain);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(controller.snapshot.controlsLocked, isFalse);
      expect(controller.snapshot.fullscreenRequested, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(controller.snapshot.fullscreenRequested, isFalse);
    },
  );

  testWidgets(
    'rotation discards a live timeline target and restores hold speed',
    (tester) async {
      final backend = _Backend();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('video-player-slider'))),
      );
      await drag.moveBy(const Offset(120, 0));
      await tester.pump();
      expect(find.text('拖动进度'), findsOneWidget);
      tester.view.physicalSize = const Size(390, 844);
      await tester.pump();
      await drag.up();
      await tester.pump();
      expect(find.text('拖动进度'), findsNothing);
      expect(backend.seeks, isEmpty);
      final hold = await tester.startGesture(const Offset(60, 280));
      await tester.pump(kLongPressTimeout);
      expect(backend.rates, [2]);
      tester.view.physicalSize = const Size(844, 390);
      await tester.pump();
      await hold.up();
      await tester.pumpAndSettle();
      expect(backend.rates, [2, 1]);
    },
  );

  testWidgets(
    'desktop E opens episodes, A changes fit and Shift slash opens help',
    (tester) async {
      final backend = _Backend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(backend: backend, controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        find.byKey(const Key('video-player-episodes-close')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump();
      expect(controller.snapshot.fitMode, VideoFitMode.cover);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('video-player-guide-close')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.snapshot.playing, isTrue);
      expect(backend.seeks, isEmpty);
    },
    variant: desktop,
  );

  testWidgets('a toolbar tap cancels a delayed picture tap', (tester) async {
    final backend = _Backend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _playerApp(backend: backend, controller: controller),
    );
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(150, 230));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.byKey(const Key('video-player-forward')));
    await tester.pump(kDoubleTapTimeout);
    expect(controller.snapshot.controlsVisible, isTrue);
    expect(backend.seeks.single, const Duration(seconds: 10));
  });
}
