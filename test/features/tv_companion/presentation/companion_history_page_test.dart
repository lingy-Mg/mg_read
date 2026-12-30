import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/tv_companion/application/companion_controller.dart';
import 'package:mg_read/features/tv_companion/domain/companion_models.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_history_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

void main() {
  Future<ContentLibrary> openHistory(WidgetTester tester) async {
    final directory = await tester.runAsync(() => Directory.systemTemp.createTemp('companion-history-ui-'));
    expect(directory, isNotNull);
    final library = await tester.runAsync(() async {
      final opened = await ContentLibrary.open(dataRoot: directory!);
      await opened.saveVideoHistory(_checkpoint(contentId: 'resume-a', origin: 'tv-device-000001', session: 'session-a', order: 1));
      await opened.saveVideoHistory(_checkpoint(contentId: 'resume-b', origin: 'tv-device-000002', session: 'session-b', order: 2));
      return opened;
    });
    expect(library, isNotNull);
    addTearDown(() async {
      await library!.close();
      await directory!.delete(recursive: true);
    });
    return library!;
  }

  testWidgets('history keeps a failed resume beside the selected record and retries the same branch', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = await openHistory(tester);
    final attempts = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          companionLibraryProvider.overrideWithValue(() async => library),
          companionLocalResumeLauncherProvider.overrideWithValue((checkpoint) async {
            attempts.add(checkpoint.originDeviceId);
            if (attempts.length == 1) throw const CompanionFailure('phone_source_unavailable');
          }),
        ],
        child: MaterialApp(theme: AppTheme.light(), home: const CompanionHistoryPage()),
      ),
    );
    Future<void> loaded() async {
      await tester.pump();
      for (var i = 0; i < 50 && find.byKey(const Key('companion-history-loading')).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    await loaded();
    final card = find.ancestor(of: find.text('其他设备 · 000001 · 1:30 / 10:00'), matching: find.byType(Card));
    final resume = find.descendant(of: card, matching: find.text('在本机继续'));
    await tester.tap(resume);
    await loaded();
    final error = find.textContaining('本机未安装或启用');
    expect(find.descendant(of: card, matching: error), findsOneWidget);
    await tester.tap(resume);
    await loaded();
    expect(error, findsNothing);
    expect(attempts, ['tv-device-000001', 'tv-device-000001']);
  });

  testWidgets('TV history keeps the same device focused across refresh and blocks duplicate resume', (tester) async {
    final library = await openHistory(tester);
    final playing = Completer<void>();
    final resumed = <String>[];
    var loads = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          companionLibraryProvider.overrideWithValue(() async {
            loads++;
            return library;
          }),
          companionLocalResumeLauncherProvider.overrideWithValue((checkpoint) {
            resumed.add(checkpoint.originDeviceId);
            return playing.future;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: TvModeScope(enabled: true, onChanged: (_) {}, child: const CompanionHistoryPage()),
        ),
      ),
    );
    Future<void> settleLibrary() async {
      // The local history store runs outside the widget clock.
      for (var i = 0; i < 50; i++) {
        await tester.pump();
        if (find.byKey(const Key('companion-history-loading')).evaluate().isEmpty) break;
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      expect(find.byKey(const Key('companion-history-loading')), findsNothing);
      await tester.pumpAndSettle();
    }

    await settleLibrary();
    expect(tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).map((bar) => bar.value), [.15, .15]);
    final selectedCard = find.ancestor(of: find.text('其他设备 · 000002 · 1:30 / 10:00'), matching: find.byType(Card));
    final action = find.descendant(of: selectedCard, matching: find.text('在本机继续'));
    final focus = Focus.of(tester.element(action));
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await settleLibrary();
    expect(loads, 2);
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(resumed, ['tv-device-000002']);
    playing.complete();
    await settleLibrary();
    expect(focus.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline history exposes both device branches and resumes the explicitly selected local record', (tester) async {
    tester.view.physicalSize = const Size(480, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = await openHistory(tester);

    VideoHistoryCheckpoint? resumed;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          companionLibraryProvider.overrideWithValue(() async => library),
          companionLocalResumeLauncherProvider.overrideWithValue((checkpoint) async => resumed = checkpoint),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.35)),
            child: const CompanionHistoryPage(),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(find.text('本机与 TV 观看记录'), findsOneWidget);
    for (final label in ['其他设备 · 000001 · 1:30 / 10:00', '其他设备 · 000002 · 1:30 / 10:00']) {
      await tester.scrollUntilVisible(find.text(label), 100, scrollable: find.byType(Scrollable).first);
      expect(find.text(label), findsOneWidget);
      final card = find.ancestor(of: find.text(label), matching: find.byType(Card));
      final tvButton = tester.widget<TextButton>(find.descendant(of: card, matching: find.widgetWithText(TextButton, '在 TV 继续')));
      expect(tvButton.onPressed, isNull);
    }

    await tester.scrollUntilVisible(find.text('其他设备 · 000002 · 1:30 / 10:00'), 100, scrollable: find.byType(Scrollable).first);
    final selectedCard = find.ancestor(of: find.text('其他设备 · 000002 · 1:30 / 10:00'), matching: find.byType(Card));
    final localResume = find.descendant(of: selectedCard, matching: find.text('在本机继续'));
    await tester.ensureVisible(localResume);
    await tester.tap(localResume);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(resumed?.originDeviceId, 'tv-device-000002');
    expect(tester.takeException(), isNull);
  });
}

VideoHistoryCheckpoint _checkpoint({required String contentId, required String origin, required String session, required int order}) =>
    VideoHistoryCheckpoint(
      pluginId: 'video-source',
      contentId: contentId,
      pluginVersion: '1',
      title: 'Shared video',
      groupId: 'season-1',
      episodeId: 'episode-1',
      position: const Duration(minutes: 1, seconds: 30),
      duration: const Duration(minutes: 10),
      originDeviceId: origin,
      playbackSessionId: session,
      sequence: order,
      localGeneration: 1,
      updatedAtUtc: DateTime.utc(2026, 11, order),
    );
