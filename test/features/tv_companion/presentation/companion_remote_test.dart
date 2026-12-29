import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/tv_companion/application/companion_controller.dart';
import 'package:mg_read/features/tv_companion/domain/companion_command.dart';
import 'package:mg_read/features/tv_companion/domain/companion_models.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_remote.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import '../../../support/tv_media_test_fixture.dart';
import '../application/companion_controller_testkit.dart';

void main() {
  late CompanionPairFixture fixture;

  tearDown(() async => fixture.close());

  testWidgets('loopback remote holds seek until release or cancel, then navigate TV menus without seeking', (tester) async {
    tester.view.physicalSize = const Size(1680, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = VideoPlayerController();
    addTearDown(controller.dispose);
    final received = <String>[];
    await tester.runAsync(() async {
      fixture = await CompanionPairFixture.create(
        onNavigate: (key) async {
          await controller.handleRemoteKey(VideoRemoteKey.values.byName(key));
          received.add(key);
        },
      );
      await HttpOverrides.runWithHttpOverrides(() => fixture.connect(), _LoopbackHttp());
      await fixture.waitFor(() => fixture.phone.remoteState != null);
      await fixture.phone.beginInteraction();
    });
    expect(fixture.phone.hasControl, isTrue);
    // Separate navigators keep the phone usable while the TV shows a modal.
    // Touching the phone cannot take keyboard focus away from the TV.
    await tester.pumpWidget(
      Row(
        textDirection: TextDirection.ltr,
        children: [
          SizedBox(
            width: 400,
            child: ExcludeFocus(
              child: MaterialApp(home: CompanionRemote(service: fixture.phone)),
            ),
          ),
          Expanded(
            child: MaterialApp(
              home: VideoPlayerView(
                contentId: 'show',
                tvMode: true,
                dataSource: TvFixtureVideoSource(),
                stateStore: TvFixtureVideoStore(),
                backendFactory: TvFixtureVideoBackend.new,
                controller: controller,
              ),
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.snapshot.playing, isTrue);

    // Pump the widget's clock separately from the real loopback connection.
    var acknowledged = fixture.phone.lastReceipt?.commandId;
    Future<void> waitForCommand(int count) async {
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
        final receipt = fixture.phone.lastReceipt;
        if (receipt != null && receipt.commandId != acknowledged && receipt.isTerminal) break;
      }
      final receipt = fixture.phone.lastReceipt!;
      expect(receipt.commandId, isNot(acknowledged));
      expect(receipt.phase, CompanionCommandPhase.applied);
      acknowledged = receipt.commandId;
      expect(received, hasLength(count));
    }

    Finder phoneButton(IconData icon) => find.descendant(of: find.byType(CompanionRemote), matching: find.byIcon(icon));

    for (final (icon, direction) in [(Icons.keyboard_arrow_right, 'right'), (Icons.keyboard_arrow_left, 'left')]) {
      final button = phoneButton(icon);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final start = received.length;
      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(kLongPressTimeout);
      for (var i = 1; i <= 2; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        await waitForCommand(start + i);
        expect(controller.snapshot.position, Duration(seconds: 10 * (direction == 'right' ? i : 2 - i)));
      }
      if (direction == 'right') {
        await gesture.up();
      } else {
        await gesture.cancel();
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(received.skip(start), [direction, direction]);
      expect(controller.snapshot.position, Duration(seconds: direction == 'right' ? 20 : 0));
    }

    Future<void> press(IconData icon) async {
      final button = phoneButton(icon);
      await tester.ensureVisible(button);
      await tester.pump();
      final next = received.length + 1;
      await tester.tap(button);
      await waitForCommand(next);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    bool focused(String key) => tester.widget<FilledButton>(find.byKey(Key('tv-video-$key'))).focusNode!.hasPrimaryFocus;
    await press(Icons.keyboard_arrow_up);
    expect(focused('play'), isTrue);
    for (final key in ['backward', 'forward', 'episodes']) {
      await press(Icons.keyboard_arrow_right);
      expect(focused(key), isTrue);
      expect(controller.snapshot.position, Duration.zero);
    }
    await press(Icons.check);
    final menu = find.byKey(const Key('video-player-episode-sheet'));
    expect(menu, findsOneWidget);
    await press(Icons.keyboard_arrow_right);
    expect(controller.snapshot.position, Duration.zero);
    await press(Icons.arrow_back);
    expect(menu, findsNothing);
    expect(focused('episodes'), isTrue);
    await press(Icons.arrow_back);
    expect(controller.snapshot.controlsVisible, isFalse);
    await press(Icons.keyboard_arrow_right);
    expect(controller.snapshot.position, const Duration(seconds: 10));
    await press(Icons.keyboard_arrow_down);
    expect(focused('play'), isTrue);
    await press(Icons.check);
    expect(controller.snapshot.playing, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('shows TV idle and keeps playback controls disabled without fresh state', (tester) async {
    tester.view.physicalSize = const Size(480, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      fixture = await CompanionPairFixture.create();
    });
    fixture.phone.connectionStatus = CompanionConnectionStatus.connected;
    fixture.phone.remoteState = const CompanionPlaybackSnapshot(
      sequence: 1,
      hostEpoch: 'widget-host',
      serverMs: 0,
      controlGeneration: 0,
      playbackGeneration: 0,
      status: 'idle',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: CompanionRemote(service: fixture.phone),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.scrollUntilVisible(find.text('TV 待机'), 120);
    expect(find.text('TV 待机'), findsOneWidget);
    await tester.scrollUntilVisible(find.byTooltip('播放'), 120);
    final play = tester.widget<IconButton>(find.ancestor(of: find.byTooltip('播放'), matching: find.byType(IconButton)));
    expect(play.onPressed, isNull);
    expect(fixture.phone.connectionStatus, CompanionConnectionStatus.connected);
    expect(tester.takeException(), isNull);
  });
}

// Only the fixture's local WebSocket handshake needs a real HTTP client.
class _LoopbackHttp extends HttpOverrides {}
