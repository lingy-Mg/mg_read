import 'dart:async';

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
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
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
    final restore = find.byKey(
      const ValueKey('reader-settings-brightness-mode'),
    );
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(commits.last.brightnessMode, ReaderBrightnessMode.system);
    expect(commits.last.brightness, commits.first.brightness);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(commits, hasLength(2));
    expect(commits.last.brightnessMode, ReaderBrightnessMode.system);
  });

  testWidgets('only the latest system brightness read can move the thumb', (
    tester,
  ) async {
    final previous = ReaderPlatform.instance;
    final platform = _DelayedBrightness();
    ReaderPlatform.instance = platform;
    addTearDown(() => ReaderPlatform.instance = previous);
    await open(tester, const Size(360, 774));
    final slider = find.byKey(
      const ValueKey('reader-settings-brightness-slider'),
    );
    final restore = find.byKey(
      const ValueKey('reader-settings-brightness-mode'),
    );
    double thumb() => tester.widget<Slider>(slider).value;

    await tester.tap(slider);
    await tester.pumpAndSettle();
    final manual = commits.single.brightness;
    expect(thumb(), manual);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    platform.reads.last.complete(.25);
    await tester.pumpAndSettle();
    expect(thumb(), .25);
    platform.reads.first.complete(.95);
    await tester.pumpAndSettle();
    expect(thumb(), .25);
    expect(commits.last.brightness, manual);
    expect(commits.last.brightnessMode, ReaderBrightnessMode.system);
    expect(commits, hasLength(2));
  });

  testWidgets(
    'paper preview can change the page without opening another panel',
    (tester) async {
      await open(tester, const Size(360, 774));
      await tester.tap(find.text('雾山'));
      await tester.pumpAndSettle();
      expect(commits.single.background, ReaderBackgroundPreset.mistMountains);
      expect(
        find
            .byKey(const ValueKey('reader-settings-brightness-slider'))
            .hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.text('排版'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reader-layout-preview')),
        findsOneWidget,
      );
    },
  );

  testWidgets('rotation keeps font and spacing samples above their controls', (
    tester,
  ) async {
    await open(tester, const Size(360, 774));
    await tester.tap(find.text('MiSans'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(774, 360);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('清风').first).dy,
      lessThan(tester.getTopLeft(find.text('字号')).dy),
    );
    await tester.tap(find.text('宋体'));
    await tester.pumpAndSettle();
    expect(commits.last.font, ReaderFontPreset.serif);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final layout = find.text('排版');
    await tester.ensureVisible(layout);
    await tester.pumpAndSettle();
    await tester.tap(layout);
    await tester.pumpAndSettle();
    final sample = find.byKey(const ValueKey('reader-layout-preview'));
    final adjustments = find.text('段落细调');
    expect(
      tester.getBottomLeft(sample).dy,
      lessThanOrEqualTo(tester.getTopLeft(adjustments).dy),
    );
    tester.view.physicalSize = const Size(360, 774);
    await tester.pumpAndSettle();
    expect(sample, findsOneWidget);
    expect(adjustments.hitTestable(), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.byType(ReaderSettingsSheet), findsNothing);
  });

  testWidgets(
    'narrow phones keep the chosen day and night colors within reach',
    (tester) async {
      await open(tester, const Size(324, 718));
      final picker = find.byKey(const ValueKey('reader-settings-paper'));
      Finder swatch(ReaderThemePreset shade) => find
          .byWidgetPredicate(
            (widget) => widget is ReaderThemeSwatch && widget.preset == shade,
          )
          .hitTestable();

      const day = ReaderThemePreset.mistBlue;
      const night = ReaderThemePreset.deepNight;
      await tester.tap(picker);
      await tester.pumpAndSettle();
      for (final shade in [day, night]) {
        await tester.tap(swatch(shade));
        await tester.pumpAndSettle();
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      for (final shade in [day, night]) {
        final target = swatch(shade);
        expect(tester.getSize(target).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(commits.last.theme, shade);
      }
      await tester.tap(find.byKey(const ValueKey('reader-settings-done')));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderSettingsSheet), findsNothing);
    },
  );

  testWidgets(
    'all colors are clickable without a horizontal drag and a wheel reveals textures',
    (tester) async {
      await open(tester, const Size(600, 280));
      final paper = find.byKey(const ValueKey('reader-settings-paper'));
      await tester.ensureVisible(paper);
      await tester.pumpAndSettle();
      await tester.tap(paper);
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

final class _DelayedBrightness extends ReaderPlatform {
  final reads = <Completer<double?>>[];

  @override
  Future<double?> readSystemBrightness() {
    final read = Completer<double?>();
    reads.add(read);
    return read.future;
  }
}
