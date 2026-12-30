import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/src/api/models.dart';
import 'package:novel_reader_ui/src/core/auto_reading_coordinator.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';
import 'package:novel_reader_ui/src/ui/reader_theme.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_controls.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_sheet.dart';

void main() {
  final commits = <TextReaderPreferences>[];
  final previews = <TextReaderPreferences>[];
  Future<void> open(WidgetTester tester, Size size) async {
    commits.clear();
    previews.clear();
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showReaderSettingsSheet(
                context: context,
                preferences: TextReaderPreferences.defaults,
                palette: ReaderPalette.fromPreset(ReaderThemePreset.day),
                platformCapabilities: const ReaderPlatformCapabilities(),
                commentsAvailable: false,
                autoReadingPace: ReaderAutoReadingPace.normal,
                layoutDebugMode: false,
                fontRepository: null,
                onCustomFontSelected: (_, _) async {},
                onFontError: (_) {},
                onPreferencesPreview: previews.add,
                onPreferencesCommit: commits.add,
                onStartAutoReading: () {},
                onAutoReadingPaceChanged: (_) {},
                onLayoutDebugModeChanged: (_) {},
                onFinish: () {},
              ),
              child: const Text('设置'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
  }

  testWidgets('dragging brightness takes over and saves only at release', (
    tester,
  ) async {
    await open(tester, const Size(320, 568));
    final slider = find.byKey(
      const ValueKey('reader-settings-brightness-slider'),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(slider),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(-32, 0));
    await tester.pump();
    expect(commits, isEmpty);
    expect(previews.last.brightnessMode, ReaderBrightnessMode.manual);
    expect(previews.last.brightness, lessThan(.5));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(commits.single, previews.last);
    await tester.tap(find.text('跟随系统'));
    await tester.pumpAndSettle();
    expect(commits.last.brightnessMode, ReaderBrightnessMode.system);
    expect(commits.last.brightness, commits.first.brightness);
  });

  testWidgets(
    'all colors are clickable without a horizontal drag and a wheel reveals textures',
    (tester) async {
      await open(tester, const Size(600, 280));
      await tester.tap(find.byKey(const ValueKey('reader-settings-paper')));
      await tester.pumpAndSettle();
      expect(
        find.byType(ReaderThemeSwatch).hitTestable(),
        findsNWidgets(ReaderThemePreset.values.length),
      );
      final color = find.byWidgetPredicate(
        (widget) =>
            widget is ReaderThemeSwatch &&
            widget.preset == ReaderThemePreset.forestNight,
      );
      await tester.tap(color, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(commits.single.theme, ReaderThemePreset.forestNight);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: tester.getCenter(color),
          scrollDelta: const Offset(0, 180),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('雾山').hitTestable(),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(commits.last.background, ReaderBackgroundPreset.mistMountains);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(color.hitTestable(), findsOneWidget);
      expect(tester.widget<ReaderThemeSwatch>(color).selected, isTrue);
    },
  );
}
