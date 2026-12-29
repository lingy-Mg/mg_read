/// Desktop keyboard routing through the real stage, dialogs and session.
part of 'video_player_layout_test.dart';

void _registerKeyHoldTests() {
  final desktop = TargetPlatformVariant.only(TargetPlatform.windows);
  const right = LogicalKeyboardKey.arrowRight;
  const left = LogicalKeyboardKey.arrowLeft;
  const step = Duration(seconds: 10);

  testWidgets('desktop speed keys and media stop keep the episode open', (
    tester,
  ) async {
    final backend = _Backend();
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _playerApp(backend: backend, controller: controller),
    );
    await tester.pumpAndSettle();
    await controller.toggleControls();
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.bracketRight,
      LogicalKeyboardKey.bracketLeft,
      LogicalKeyboardKey.bracketLeft,
      LogicalKeyboardKey.backslash,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    expect(backend.rates, [1.25, 1, .75, 1]);
    expect(controller.snapshot.controlsVisible, isTrue);
    await tester.sendKeyEvent(
      LogicalKeyboardKey.mediaStop,
      physicalKey: PhysicalKeyboardKey.mediaStop,
    );
    await tester.pump();
    expect(backend.state.value.playing, isFalse);
    expect(controller.snapshot.activeEpisodeId, 'episode-1');
  }, variant: desktop);

  testWidgets('desktop arrows seek on the player clock and stop on release', (
    tester,
  ) async {
    final backend = _Backend();
    await tester.pumpWidget(_playerApp(backend: backend));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(right);
    await tester.pump();
    expect(backend.seeks, [step]);
    await tester.sendKeyRepeatEvent(right);
    await tester.sendKeyRepeatEvent(right);
    await tester.pump(const Duration(milliseconds: 449));
    expect(backend.seeks, [step]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(backend.seeks.last, step * 2);
    expect(find.text('快进 20 秒'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyUpEvent(right);
    await tester.pump(const Duration(seconds: 1));
    expect(backend.seeks, [step, step * 2, step * 3]);
    expect(find.byKey(const Key('video-player-key-seek')), findsNothing);

    await tester.sendKeyEvent(left);
    await tester.pump();
    expect(find.text('快退 10 秒'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(right);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(backend.seeks, [step, step * 2, step * 3, step * 2]);
  }, variant: desktop);

  testWidgets(
    'held left accelerates backward, stops on release and preserves pause',
    (tester) async {
      final backend = _Backend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      await backend.pause();
      backend.state.value = backend.state.value.copyWith(
        position: const Duration(minutes: 15),
      );
      await tester.pump();
      await tester.sendKeyDownEvent(left);
      await tester.pump(const Duration(milliseconds: 2050));
      await tester.sendKeyUpEvent(left);
      await tester.pump();
      final targets = backend.seeks;
      expect(targets.first, const Duration(minutes: 14, seconds: 50));
      expect(
        targets[targets.length - 2] - targets.last,
        const Duration(seconds: 30),
      );
      expect(backend.state.value.playing, isFalse);
      final stopped = targets.last;
      await tester.pump(const Duration(seconds: 2));
      expect(targets.last, stopped);
    },
    variant: desktop,
  );

  testWidgets(
    'opening desktop settings stops a held arrow and keeps navigation local',
    (tester) async {
      final backend = _Backend();
      await tester.pumpWidget(_playerApp(backend: backend));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(right);
      await tester.pump();
      await tester.tap(find.byKey(const Key('video-player-settings')));
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(right);
      await tester.sendKeyUpEvent(right);
      await tester.sendKeyEvent(left);
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byKey(const Key('video-player-settings-sheet')),
        findsOneWidget,
      );
      expect(backend.seeks, [step]);
    },
    variant: desktop,
  );

  testWidgets(
    'locking desktop playback discards held targets behind a slow seek',
    (tester) async {
      final backend = _SlowSeekBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(backend: backend, controller: controller),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(right);
      await tester.pump(const Duration(milliseconds: 650));
      await controller.setControlsLocked(true);
      backend.release.complete();
      await tester.pump();
      await tester.sendKeyRepeatEvent(right);
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyUpEvent(right);
      expect(backend.seeks, [step]);
    },
    variant: desktop,
  );

  testWidgets(
    'desktop held arrows stop on another shortcut, deactivation and episode change',
    (tester) async {
      final backend = _Backend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _playerApp(backend: backend, controller: controller),
      );
      await tester.pumpAndSettle();

      Future<void> interruptHold(Future<void> Function() interrupt) async {
        final count = backend.seeks.length;
        await tester.sendKeyDownEvent(right);
        await tester.pump();
        expect(backend.seeks, hasLength(count + 1));
        await interrupt();
        await tester.pump();
        await tester.sendKeyRepeatEvent(right);
        await tester.pump(const Duration(seconds: 1));
        await tester.sendKeyUpEvent(right);
        expect(backend.seeks, hasLength(count + 1));
      }

      await interruptHold(() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      });
      expect(backend.state.value.volume, 0);
      await interruptHold(() async {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      expect(backend.state.value.playing, isTrue);
      await interruptHold(controller.playNextEpisode);
      expect(controller.snapshot.activeEpisodeId, 'episode-2');
      expect(controller.snapshot.position, Duration.zero);
    },
    variant: desktop,
  );
}
