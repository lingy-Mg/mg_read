/// TV remote regressions, sharing the injected backend fixtures of the session tests.
part of 'video_player_view_test.dart';

void _registerTvTests() {
  testWidgets(
    'phone remote seeks once on the picture and never seeks at a toolbar edge',
    (tester) async {
      final controller = VideoPlayerController();
      final backend = _FakeVideoBackend();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
            controlsAutoHideDelay: const Duration(seconds: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(VideoRemoteKey key) async {
        await controller.handleRemoteKey(key);
        await tester.pumpAndSettle();
      }

      await press(VideoRemoteKey.right);
      await tester.pump(const Duration(seconds: 1));
      expect(backend.seekCalls, [const Duration(seconds: 10)]);
      expect(find.textContaining('长按加速'), findsOneWidget);
      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.playing, isFalse);
      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.playing, isTrue);
      await press(VideoRemoteKey.up);
      final play = tester.widget<FilledButton>(
        find.byKey(const Key('tv-video-play')),
      );
      expect(play.focusNode!.hasPrimaryFocus, isTrue);
      expect(find.textContaining('方向键选择'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await press(VideoRemoteKey.left);
      await tester.pump(const Duration(seconds: 2));
      expect(controller.snapshot.controlsVisible, isTrue);
      expect(backend.seekCalls, hasLength(1));
      await press(VideoRemoteKey.right);
      expect(backend.seekCalls, hasLength(1));
      await press(VideoRemoteKey.confirm);
      expect(backend.seekCalls, [const Duration(seconds: 10), Duration.zero]);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      backend.state.value = backend.state.value.copyWith(
        duration: Duration.zero,
      );
      await tester.pump();
      await press(VideoRemoteKey.right);
      expect(backend.seekCalls, hasLength(2));
    },
  );

  testWidgets(
    'phone remote navigates an overlay above a hidden toolbar and backs out one layer at a time',
    (tester) async {
      final controller = VideoPlayerController();
      final observer = _RecordingObserver();
      final backend = _FakeVideoBackend();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            observer: observer,
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(VideoRemoteKey key) async {
        await controller.handleRemoteKey(key);
        await tester.pumpAndSettle();
      }

      var choice = 0;
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(VideoPlayerView)),
          builder: (context) => AlertDialog(
            actions: [
              TextButton(
                autofocus: true,
                onPressed: () => choice = 1,
                child: const Text('第一项'),
              ),
              TextButton(onPressed: () => choice = 2, child: const Text('第二项')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      await press(VideoRemoteKey.right);
      await press(VideoRemoteKey.confirm);
      expect(choice, 2);
      expect(backend.seekCalls, isEmpty);
      expect(controller.snapshot.playing, isTrue);
      await press(VideoRemoteKey.back);
      expect(find.byType(AlertDialog), findsNothing);
      expect(observer.exitCount, 0);

      await press(VideoRemoteKey.confirm);
      expect(controller.snapshot.playing, isFalse);
      await press(VideoRemoteKey.down);
      for (var index = 0; index < 3; index++) {
        await press(VideoRemoteKey.right);
      }
      await press(VideoRemoteKey.confirm);
      final menu = find.byKey(const Key('video-player-episode-sheet'));
      expect(menu, findsOneWidget);
      await press(VideoRemoteKey.back);
      expect(menu, findsNothing);
      expect(controller.snapshot.controlsVisible, isTrue);
      await press(VideoRemoteKey.back);
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(observer.exitCount, 0);
      expect(backend.seekCalls, isEmpty);
      await press(VideoRemoteKey.back);
      expect(observer.exitCount, 1);
    },
  );

  testWidgets(
    'TV compact landscape keeps controls on one row and reaches episodes after three rights',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _FakeVideoBackend();
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            backendFactory: () => backend,
            tvAction: (
              label: '下载缓存',
              icon: Icons.download_rounded,
              onPressed: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final play = find.byKey(const Key('tv-video-play'));
      final exit = find.byKey(const Key('tv-video-exit'));
      expect(
        tester.getTopLeft(exit).dy,
        closeTo(tester.getTopLeft(play).dy, 1),
      );
      expect(tester.getSize(play).shortestSide, greaterThanOrEqualTo(48));
      expect(
        tester
            .getSize(find.byKey(const Key('tv-video-controls-scroll')))
            .height,
        lessThan(360 * .45),
      );
      expect(
        find.byKey(const Key('tv-video-host-action')).hitTestable(),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('退出播放'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(backend.state.value.playing, isFalse);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('video-player-episode-sheet')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(exit));
      await mouse.moveTo(tester.getCenter(exit));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(find.text('退出播放'), findsOneWidget);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TV Back closes only the active menu, controls, fullscreen or player',
    (tester) async {
      final controller = VideoPlayerController();
      final observer = _RecordingObserver();
      final store = _RecordingStore();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: store,
            observer: observer,
            controller: controller,
            backendFactory: _FakeVideoBackend.new,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      expect(observer.fullscreenRequests, [true]);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      for (final (button, menu, back) in [
        ('tv-video-rate', find.text('播放速度'), LogicalKeyboardKey.escape),
        (
          'tv-video-episodes',
          find.byKey(const Key('video-player-episode-sheet')),
          LogicalKeyboardKey.goBack,
        ),
      ]) {
        await tester.tap(find.byKey(Key(button)));
        // The episode selector animates its playing indicator continuously.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(menu, findsOneWidget);
        // Android's logical Back key has no matching Flutter scan code.
        const physicalKey = PhysicalKeyboardKey.escape;
        await tester.sendKeyDownEvent(back, physicalKey: physicalKey);
        await tester.pumpAndSettle();
        await tester.sendKeyRepeatEvent(back, physicalKey: physicalKey);
        await tester.sendKeyUpEvent(back, physicalKey: physicalKey);
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(controller.snapshot.controlsVisible, isTrue);
        expect(controller.snapshot.fullscreenRequested, isTrue);
        expect(observer.exitCount, 0);
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(observer.fullscreenRequests, [true]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(observer.fullscreenRequests, [true, false]);
      expect(observer.exitCount, 0);
      await tester.sendKeyEvent(
        LogicalKeyboardKey.browserBack,
        platform: 'windows',
      );
      await tester.pumpAndSettle();
      expect(observer.exitCount, 1);
      expect(store.saved.last.episodeId, 'episode-1');
    },
  );

  testWidgets(
    'desktop TV Escape dismisses a menu, restores the window then exits with the controls visible',
    (tester) async {
      final controller = VideoPlayerController();
      final observer = _RecordingObserver();
      final store = _RecordingStore();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            initiallyFullscreen: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: store,
            observer: observer,
            controller: controller,
            backendFactory: _FakeVideoBackend.new,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.snapshot.fullscreenRequested, isTrue);
      expect(observer.fullscreenRequests, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tv-video-rate')));
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsNothing);
      expect(observer.fullscreenRequests, isEmpty);
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(observer.fullscreenRequests, [false]);
      expect(controller.snapshot.fullscreenRequested, isFalse);
      expect(observer.exitCount, 0);
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(observer.exitCount, 1);
      expect(store.saved.last.episodeId, 'episode-1');
    },
    variant: TargetPlatformVariant.desktop(),
  );

  for (final button in [true, false]) {
    testWidgets(
      'TV fullscreen ${button ? 'exit button' : 'controller exit'} saves and exits once despite Back during save',
      (tester) async {
        final gate = Completer<void>();
        final store = _RecordingStore(firstSave: gate);
        final controller = VideoPlayerController();
        final observer = _RecordingObserver();
        final backend = _FakeVideoBackend();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: VideoPlayerView(
              tvMode: true,
              initiallyFullscreen: true,
              contentId: 'show',
              dataSource: const _ImmediateDataSource(),
              stateStore: store,
              observer: observer,
              controller: controller,
              backendFactory: () => backend,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        backend.emitPosition(const Duration(seconds: 33));
        if (button) {
          await tester.tap(find.byKey(const Key('tv-video-exit')));
        } else {
          unawaited(controller.requestExit());
        }
        await tester.pump();
        expect(store.saved.first.position, const Duration(seconds: 33));
        expect(observer.exitCount, 0);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await controller.handleRemoteKey(VideoRemoteKey.back);
        await tester.binding.handlePopRoute();
        await controller.requestExit();
        await tester.pump();
        expect(controller.snapshot.controlsVisible, isTrue);
        expect(observer.exitCount, 0);
        expect(backend.pauseCount, 1);
        gate.complete();
        await tester.pumpAndSettle();
        expect(observer.exitCount, 1);
        expect(observer.fullscreenRequests, isEmpty);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
  }

  testWidgets(
    'TV media and desktop keys work without stealing button navigation',
    (tester) async {
      final backend = _FakeVideoBackend();
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.numpadEnter);
      expect(backend.state.value.playing, isFalse);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.arrowRight);
      expect(backend.seekCalls, isEmpty);
      await press(LogicalKeyboardKey.keyK);
      expect(backend.state.value.playing, isTrue);
      await press(LogicalKeyboardKey.mediaPause);
      await press(LogicalKeyboardKey.mediaPause);
      expect(backend.state.value.playing, isFalse);
      await press(LogicalKeyboardKey.mediaPlay);
      expect(backend.state.value.playing, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await press(LogicalKeyboardKey.keyL);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(backend.seekCalls, isEmpty);
      await press(LogicalKeyboardKey.keyL);
      expect(backend.state.value.position, const Duration(seconds: 10));
      await press(LogicalKeyboardKey.mediaRewind);
      expect(backend.state.value.position, Duration.zero);
      await press(LogicalKeyboardKey.keyM);
      expect(backend.state.value.volume, 0);
      await press(LogicalKeyboardKey.mediaTrackNext);
      expect(backend.openCalls.last.episode.id, 'episode-2');
      await press(LogicalKeyboardKey.keyP);
      expect(backend.openCalls.last.episode.id, 'episode-1');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('TV host action remains available while its dialog is open', (
    tester,
  ) async {
    final controller = VideoPlayerController();
    final action = Completer<void>();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerView(
          tvMode: true,
          contentId: 'show',
          dataSource: const _ImmediateDataSource(),
          stateStore: _RecordingStore(),
          controller: controller,
          backendFactory: _FakeVideoBackend.new,
          controlsAutoHideDelay: const Duration(seconds: 1),
          tvAction: (
            label: '下载缓存',
            icon: Icons.download_rounded,
            onPressed: () => action.future,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv-video-host-action')));
    await tester.pump(const Duration(seconds: 2));
    expect(controller.snapshot.controlsVisible, isTrue);
    action.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(controller.snapshot.controlsVisible, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'TV held seek accelerates independently of repeated events and stops on key up',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      backend.state.value = backend.state.value.copyWith(
        duration: const Duration(hours: 3),
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 20; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      }
      expect(backend.seekCalls, [const Duration(seconds: 10)]);
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      }
      expect(
        controller.snapshot.position,
        greaterThan(const Duration(minutes: 30)),
      );
      final steps = [
        for (var i = 1; i < backend.seekCalls.length; i++)
          (backend.seekCalls[i] - backend.seekCalls[i - 1]).inSeconds,
      ];
      expect(steps, containsAll([10, 30, 60, 120]));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      final stopped = controller.snapshot.position;
      final count = backend.seekCalls.length;
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(backend.seekCalls.length, count);
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
        controller.snapshot.position,
        stopped - const Duration(seconds: 10),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV held seek cancels when controls take focus or the player enters background',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final backend = _FakeVideoBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      backend.state.value = backend.state.value.copyWith(
        duration: const Duration(hours: 3),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 650));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final controlsCount = backend.seekCalls.length;
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(seconds: 1));
      expect(backend.seekCalls.length, controlsCount);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await controller.toggleControls();
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 650));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      final backgroundCount = backend.seekCalls.length;
      await tester.pump(const Duration(seconds: 4));
      expect(backend.seekCalls.length, backgroundCount);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV seeking chrome auto-hides and returns directional seeking to the stage',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
            controlsAutoHideDelay: const Duration(seconds: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.snapshot.position, const Duration(seconds: 10));
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.snapshot.position, const Duration(seconds: 20));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV focused controls hide after inactivity while remote movement restarts the delay',
    (tester) async {
      final controller = VideoPlayerController();
      final backend = _FakeVideoBackend();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
            controlsAutoHideDelay: const Duration(seconds: 3),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('tv-video-play')))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 1000));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(backend.seekCalls, isEmpty);
      await tester.pump(const Duration(milliseconds: 2000));
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.snapshot.position, const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV paused playback and open menus retain controls, then resume hiding after dismissal',
    (tester) async {
      final controller = VideoPlayerController();
      final backend = _FakeVideoBackend();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
            controlsAutoHideDelay: const Duration(seconds: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await controller.pause();
      await tester.pump(const Duration(seconds: 2));
      expect(controller.snapshot.controlsVisible, isTrue);
      await controller.play();
      await tester.pumpAndSettle();
      for (final key in ['tv-video-rate', 'tv-video-episodes']) {
        await tester.tap(find.byKey(Key(key)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(seconds: 2));
        expect(controller.snapshot.controlsVisible, isTrue);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(controller.snapshot.controlsVisible, isTrue);
        await tester.pump(const Duration(milliseconds: 1100));
        await tester.pumpAndSettle();
        expect(controller.snapshot.controlsVisible, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV playback starts unobstructed and holding OK does not repeatedly toggle playback',
    (tester) async {
      final backend = _FakeVideoBackend();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            controller: controller,
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(backend.state.value.playing, isFalse);
      expect(backend.pauseCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV controls fit enlarged text and directions reach the bottom action and rate menu',
    (tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _FakeVideoBackend();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // The responsive wrap can change rows. Every control must still be
      // reachable through the actual four-direction focus graph, without Tab.
      final queue = <FocusNode>[FocusManager.instance.primaryFocus!];
      final visited = <FocusNode>{queue.single};
      final reachable = <String, FocusNode>{};
      for (var i = 0; i < queue.length && i < 40; i++) {
        for (final direction in [
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowLeft,
        ]) {
          queue[i].requestFocus();
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(direction);
          await tester.pumpAndSettle();
          final focus = FocusManager.instance.primaryFocus;
          if (focus == null) continue;
          final key = focus.context
              ?.findAncestorWidgetOfExactType<FilledButton>()
              ?.key;
          if (key is ValueKey<String>) reachable[key.value] = focus;
          if (visited.add(focus)) queue.add(focus);
        }
      }
      expect(
        reachable.keys,
        containsAll(['tv-video-exit', 'tv-video-rate', 'tv-video-fit']),
      );
      reachable['tv-video-exit']!.requestFocus();
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const Key('tv-video-exit'))).bottom,
        lessThanOrEqualTo(360),
      );
      reachable['tv-video-rate']!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'TV remote separates stage seeking from control traversal and backs out in two steps',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final backend = _FakeVideoBackend();
      final observer = _RecordingObserver();
      final controller = VideoPlayerController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerView(
            tvMode: true,
            contentId: 'show',
            dataSource: const _ImmediateDataSource(),
            stateStore: _RecordingStore(),
            observer: observer,
            controller: controller,
            backendFactory: () => backend,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(backend.state.value.playing, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(backend.state.value.playing, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(backend.seekCalls.last, const Duration(seconds: 10));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('tv-video-play')))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      final seeks = backend.seekCalls.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(backend.seekCalls.length, seeks);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(backend.seekCalls.length, seeks + 1);
      await tester.tap(find.byKey(const Key('tv-video-episodes')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('video-player-episode-sheet')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('video-player-episode-sheet')), findsNothing);
      expect(observer.exitCount, 0);
      await tester.tap(find.byKey(const Key('tv-video-rate')));
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(observer.exitCount, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(observer.exitCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
