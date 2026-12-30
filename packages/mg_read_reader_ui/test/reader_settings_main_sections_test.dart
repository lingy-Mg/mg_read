import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/src/api/models.dart';
import 'package:novel_reader_ui/src/core/auto_reading_coordinator.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';
import 'package:novel_reader_ui/src/ui/reader_strings.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_controls.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_font_size_control.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_sheet.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_tokens.dart';

const _settingsCapture = ValueKey('settings-capture');

void main() {
  testWidgets('double text size keeps quick settings and comments reachable', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 500)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_host(scale: 2, commentsAvailable: true));
    await tester.pumpAndSettle();
    expect(
      MediaQuery.textScalerOf(
        tester.element(find.text(ReaderStrings.readerSettings)),
      ).scale(14),
      28,
    );
    expect(
      find.byIcon(Icons.play_circle_outline_rounded).hitTestable(),
      findsOneWidget,
    );
    for (final name in [
      ReaderStrings.moreSettings,
      ReaderStrings.commentSettings,
    ]) {
      final target = find.text(name);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(find.text(ReaderStrings.displayParagraphComments), findsOneWidget);
  });

  testWidgets(
    'narrow settings reveal the restored color and keep all choices reachable',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      TextReaderPreferences? saved;
      await tester.pumpWidget(
        _host(
          scale: 1.6,
          commentsAvailable: true,
          preferences: const TextReaderPreferences(
            theme: ReaderThemePreset.oled,
            brightness: .5,
          ),
          onCommit: (preferences) => saved = preferences,
        ),
      );
      await tester.pumpAndSettle();

      Finder swatch(ReaderThemePreset preset) => find
          .byWidgetPredicate(
            (widget) => widget is ReaderThemeSwatch && widget.preset == preset,
          )
          .hitTestable();
      Future<void> tap(String text) async {
        final target = find.text(text).hitTestable();
        expect(target, findsOneWidget, reason: text);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      expect(swatch(ReaderThemePreset.oled), findsOneWidget);
      expect(find.text(ReaderStrings.commentSettings), findsNothing);
      expect(find.text(ReaderStrings.layoutDebugMode), findsNothing);
      await tester.tap(swatch(ReaderThemePreset.day));
      await tester.pumpAndSettle();
      await tester.tap(swatch(ReaderThemePreset.oled));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('reader-settings-brightness-slider')),
      );
      await tester.pumpAndSettle();
      expect(saved!.brightnessMode, ReaderBrightnessMode.manual);
      expect(
        find.text('${(saved!.brightness * 100).round()}%'),
        findsOneWidget,
      );
      await tap(ReaderStrings.noAnimation);
      await tester.tap(find.byKey(const ValueKey('reader-settings-paper')));
      await tester.pumpAndSettle();
      expect(find.text(ReaderStrings.color), findsOneWidget);
      expect(find.text(ReaderStrings.background), findsOneWidget);
      await tester.ensureVisible(
        find.text(ReaderStrings.distantLandscapeBackground),
      );
      await tester.pumpAndSettle();
      await tap(ReaderStrings.distantLandscapeBackground);
      expect(saved!.theme, ReaderThemePreset.oled);
      expect(saved!.brightnessMode, ReaderBrightnessMode.manual);
      expect(saved!.pageAnimation, ReaderPageAnimation.none);
      expect(saved!.background, ReaderBackgroundPreset.distantLandscape);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(ReaderStrings.moreSettings);
      await tap(ReaderStrings.commentSettings);
      expect(find.text(ReaderStrings.displayParagraphComments), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(ReaderStrings.singleHandMode), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('mouse hover stays inside the visible settings controls', (
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    TextReaderPreferences? committed;
    await tester.pumpWidget(
      _host(
        preferences: TextReaderPreferences.defaults.copyWith(
          theme: ReaderThemePreset.parchment,
        ),
        onCommit: (value) => committed = value,
      ),
    );
    await tester.pumpAndSettle();

    Finder labeledButton(String label) => find.byWidgetPredicate(
      (Widget widget) =>
          widget is Semantics &&
          widget.properties.button == true &&
          widget.properties.label == label,
    );

    final Rect cover = tester.getRect(labeledButton(ReaderStrings.cover));
    final Rect slide = tester.getRect(labeledButton(ReaderStrings.slide));
    final Rect font = tester.getRect(
      find.ancestor(
        of: find.text(ReaderStrings.miSans),
        matching: find.byType(ReaderSettingsCapsule),
      ),
    );
    expect(font.height, ReaderSettingsTokens.touchTarget);
    final double capsuleEdge = ReaderSettingsTokens.controlHeight / 2;
    final capsulePixels = await _pixels(tester, [
      for (final dy in [
        -capsuleEdge - 1,
        -capsuleEdge + 1,
        capsuleEdge - 1,
        capsuleEdge + 1,
      ])
        font.center.translate(0, dy),
    ]);
    expect(capsulePixels[0], capsulePixels[3]);
    expect(capsulePixels[1], capsulePixels[2]);
    expect(capsulePixels[0], isNot(capsulePixels[1]));
    final Rect swatch = tester.getRect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is ReaderThemeSwatch &&
            widget.preset == ReaderThemePreset.day,
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);

    for (final (Rect target, Offset filled, Offset outside) in [
      (cover, const Offset(0, -11), const Offset(0, -21)),
      (slide, const Offset(0, -11), const Offset(0, -21)),
      (font, const Offset(0, -11), const Offset(0, -21)),
      (swatch, const Offset(0, -10), const Offset(12, -12)),
    ]) {
      final points = [target.center + filled, target.center + outside];
      final before = await _pixels(tester, points);
      await mouse.moveTo(target.center);
      await tester.pumpAndSettle();
      final hovered = await _pixels(tester, points);
      expect(
        hovered.first,
        isNot(before.first),
        reason: 'Hover at ${points.first}',
      );
      expect(hovered.last, before.last, reason: 'Padding at ${points.last}');

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(await _pixels(tester, points), before);
    }

    await tester.tapAt(cover.center.translate(0, -21));
    await tester.pumpAndSettle();
    expect(committed, isNotNull);
    expect(labeledButton(ReaderStrings.cover), findsOneWidget);
    expect(
      tester
          .widget<Semantics>(labeledButton(ReaderStrings.cover))
          .properties
          .selected,
      isTrue,
    );
  });

  testWidgets('layout presets and reset preserve font and color settings', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    TextReaderPreferences? committed;
    final initial = TextReaderPreferences.defaults.copyWith(
      fontSize: 28,
      lineHeight: 2.1,
      theme: ReaderThemePreset.parchment,
      brightness: .4,
      background: ReaderBackgroundPreset.ricePaper,
    );
    await tester.pumpWidget(
      _host(preferences: initial, onCommit: (value) => committed = value),
    );
    await tester.pumpAndSettle();
    expect(find.text('纸张纹理'), findsNothing);
    await tester.tap(find.text('排版'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-layout-preview')), findsOneWidget);
    await tester.tap(find.text('紧凑'));
    await tester.pumpAndSettle();
    expect(committed!.lineHeight, 1.5);
    expect(committed!.paragraphSpacing, 8);
    await tester.tap(find.byKey(const ValueKey('reader-reset-layout')));
    await tester.pumpAndSettle();
    expect(committed!.fontSize, initial.fontSize);
    expect(committed!.lineHeight, TextReaderPreferences.defaults.lineHeight);
    expect(committed!.theme, initial.theme);
    expect(committed!.background, initial.background);
    expect(committed!.brightness, initial.brightness);
    expect(tester.takeException(), isNull);
  });

  testWidgets('font controls share one adaptive row with a labeled icon', (
    WidgetTester tester,
  ) async {
    // Update both layout and MediaQuery, which limits the sheet height.
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 500);
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final Finder sizeControl = find.byType(ReaderSettingsFontSizeControl);
    final Finder fontControl = find.ancestor(
      of: find.text(ReaderStrings.miSans),
      matching: find.byType(ReaderSettingsCapsule),
    );
    final Rect sizeRect = tester.getRect(sizeControl);
    final Rect fontRect = tester.getRect(fontControl);

    expect(find.byTooltip(ReaderStrings.fontSize), findsOneWidget);
    expect(sizeRect.top, fontRect.top);
    expect(sizeRect.height, fontRect.height);
    expect(sizeRect.right, lessThan(fontRect.left));
    expect(fontRect.right, lessThanOrEqualTo(360));

    tester.view.physicalSize = const Size(600, 740);
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final Finder resizedFontControl = find.ancestor(
      of: find.text(ReaderStrings.miSans),
      matching: find.byType(ReaderSettingsCapsule),
    );
    expect(
      tester.getRect(resizedFontControl).width,
      greaterThan(fontRect.width),
    );

    await tester.tap(resizedFontControl);
    await tester.pumpAndSettle();
    expect(find.text(ReaderStrings.fontSize), findsOneWidget);
  });
}

Future<List<int>> _pixels(WidgetTester tester, List<Offset> points) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_settingsCapture),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      return [
        for (final point in points)
          data.getUint32(
            (point.dy.floor() * image.width + point.dx.floor()) * 4,
          ),
      ];
    } finally {
      image.dispose();
    }
  }))!;
}

Widget _host({
  double scale = 1,
  bool commentsAvailable = false,
  TextReaderPreferences preferences = TextReaderPreferences.defaults,
  ValueChanged<TextReaderPreferences>? onCommit,
}) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: RepaintBoundary(
      key: _settingsCapture,
      child: ReaderSettingsSheet(
        preferences: preferences,

        platformCapabilities: const ReaderPlatformCapabilities(),
        commentsAvailable: commentsAvailable,

        autoReadingPace: ReaderAutoReadingPace.normal,
        layoutDebugMode: false,
        fontRepository: null,
        onCustomFontSelected: (ReaderFontDescriptor _, String _) async {},
        onFontError: (_) {},
        onPreferencesPreview: (_) {},
        onPreferencesCommit: onCommit ?? (_) {},

        onStartAutoReading: () {},
        onAutoReadingPaceChanged: (_) {},
        onLayoutDebugModeChanged: (_) {},
        onFinish: () {},
      ),
    ),
  );
}
