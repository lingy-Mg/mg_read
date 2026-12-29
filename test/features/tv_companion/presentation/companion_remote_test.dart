import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/tv_companion/application/companion_controller.dart';
import 'package:mg_read/features/tv_companion/domain/companion_models.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_remote.dart';

import '../application/companion_controller_testkit.dart';

void main() {
  late CompanionPairFixture fixture;

  tearDown(() async => fixture.close());

  testWidgets('holding a direction repeats through the connection until release or cancel', (tester) async {
    final received = <String>[];
    await tester.runAsync(() async {
      fixture = await CompanionPairFixture.create(onNavigate: (key) async => received.add(key));
      await HttpOverrides.runWithHttpOverrides(() => fixture.connect(), _LoopbackHttp());
      await fixture.waitFor(() => fixture.phone.remoteState != null);
      await fixture.phone.beginInteraction();
    });
    expect(fixture.phone.hasControl, isTrue);
    await tester.pumpWidget(MaterialApp(home: CompanionRemote(service: fixture.phone)));

    // Pump the widget's clock separately from the real loopback connection.
    Future<void> waitForCommand(int count) async {
      for (var i = 0; i < 50 && received.length < count; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(received, hasLength(count));
    }

    for (final (icon, direction) in [(Icons.keyboard_arrow_right, 'right'), (Icons.keyboard_arrow_left, 'left')]) {
      final button = find.byIcon(icon);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final start = received.length;
      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(kLongPressTimeout);
      for (var i = 1; i <= 2; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        await waitForCommand(start + i);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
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
    }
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
