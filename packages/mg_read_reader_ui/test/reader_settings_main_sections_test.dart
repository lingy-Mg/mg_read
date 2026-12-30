import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/src/api/models.dart';
import 'package:novel_reader_ui/src/core/auto_reading_coordinator.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';
import 'package:novel_reader_ui/src/ui/reader_strings.dart';
import 'package:novel_reader_ui/src/ui/reader_theme.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_controls.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_font_size_control.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_sheet.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_tokens.dart';

const _settingsCapture = ValueKey('settings-capture');

void main() {
  testWidgets(
    'narrow settings reveal the restored color and keep all choices reachable',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      TextReaderPreferences? saved;
      final autoReading = <bool>[];
      await tester.pumpWidget(
        _host(
          scale: 1.6,
          commentsAvailable: true,
          preferences: const TextReaderPreferences(
            theme: ReaderThemePreset.oled,
            brightness: .5,
          ),
          onCommit: (preferences) => saved = preferences,
          onAutoReadingChanged: autoReading.add,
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
      await tester.tap(find.byTooltip('返回首组配色'));
      await tester.pumpAndSettle();
      expect(swatch(ReaderThemePreset.day), findsOneWidget);
      await tester.tap(find.byTooltip('查看更多配色'));
      await tester.pumpAndSettle();
      expect(swatch(ReaderThemePreset.day), findsNothing);
      expect(swatch(ReaderThemePreset.night), findsOneWidget);
      await tap(ReaderStrings.day);
      expect(swatch(ReaderThemePreset.day), findsOneWidget);
      await tap(ReaderStrings.night);
      expect(swatch(ReaderThemePreset.oled), findsOneWidget);
      await tap(ReaderStrings.manualBrightness);
      expect(find.text('50%'), findsOneWidget);
      await tap(ReaderStrings.noAnimation);
      await tap(ReaderStrings.distantLandscapeBackground);
      expect(saved!.theme, ReaderThemePreset.oled);
      expect(saved!.brightnessMode, ReaderBrightnessMode.manual);
      expect(saved!.pageAnimation, ReaderPageAnimation.none);
      expect(saved!.background, ReaderBackgroundPreset.distantLandscape);
      await tap(ReaderStrings.startAutoReading);
      await tap(ReaderStrings.stopAutoReading);
      expect(autoReading, [true, false]);
      await tap(ReaderStrings.commentSettings);
      expect(find.text(ReaderStrings.displayParagraphComments), findsOneWidget);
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
    final Rect more = tester.getRect(
      find.ancestor(
        of: find.text(ReaderStrings.moreSettings),
        matching: find.byType(ReaderSettingsCapsule),
      ),
    );
    expect(more.height, ReaderSettingsTokens.touchTarget);
    final double capsuleEdge = ReaderSettingsTokens.controlHeight / 2;
    final capsulePixels = await _pixels(tester, [
      for (final dy in [
        -capsuleEdge - 1,
        -capsuleEdge + 1,
        capsuleEdge - 1,
        capsuleEdge + 1,
      ])
        more.center.translate(0, dy),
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
    final Rect texture = tester.getRect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is ReaderBackgroundChoice &&
            widget.preset == ReaderBackgroundPreset.plain,
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);

    for (final (Rect target, Offset filled, Offset outside) in [
      (cover, const Offset(0, -11), const Offset(0, -21)),
      (slide, const Offset(0, -11), const Offset(0, -21)),
      (more, const Offset(0, -11), const Offset(0, -21)),
      (swatch, const Offset(0, -10), const Offset(12, -12)),
      (texture, const Offset(0, -10), const Offset(0, -21)),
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

  testWidgets(
    'layout preview resets typography while retaining reading preferences',
    (tester) async {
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
      expect(find.text('纸张颜色'), findsOneWidget);
      expect(find.text('纸张纹理'), findsOneWidget);
      await tester.ensureVisible(find.text(ReaderStrings.spacingSettings));
      await tester.tap(find.text(ReaderStrings.spacingSettings));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reader-layout-preview')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('reader-reset-layout')));
      await tester.pumpAndSettle();
      expect(committed!.fontSize, TextReaderPreferences.defaults.fontSize);
      expect(committed!.lineHeight, TextReaderPreferences.defaults.lineHeight);
      expect(committed!.theme, initial.theme);
      expect(committed!.background, initial.background);
      expect(committed!.brightness, initial.brightness);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('font controls share one adaptive row with a section label', (
    WidgetTester tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(360, 500));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final Finder sizeControl = find.byType(ReaderSettingsFontSizeControl);
    final Finder fontControl = find.ancestor(
      of: find.text(ReaderStrings.miSans),
      matching: find.byType(ReaderSettingsCapsule),
    );
    final Rect sizeRect = tester.getRect(sizeControl);
    final Rect fontRect = tester.getRect(fontControl);

    expect(find.text(ReaderStrings.fontSize), findsOneWidget);
    expect(sizeRect.top, fontRect.top);
    expect(sizeRect.height, fontRect.height);
    expect(sizeRect.width, closeTo(fontRect.width, 1));
    expect(fontRect.right, lessThanOrEqualTo(360));

    await tester.binding.setSurfaceSize(const Size(600, 500));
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
  ValueChanged<bool>? onAutoReadingChanged,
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
        palette: ReaderPalette.fromPreset(ReaderThemePreset.day),
        platformCapabilities: const ReaderPlatformCapabilities(),
        commentsAvailable: commentsAvailable,
        autoReading: false,
        autoReadingPace: ReaderAutoReadingPace.normal,
        layoutDebugMode: false,
        fontRepository: null,
        onCustomFontSelected: (ReaderFontDescriptor _, String _) async {},
        onFontError: (_) {},
        onPreferencesPreview: (_) {},
        onPreferencesCommit: onCommit ?? (_) {},
        onAutoReadingChanged: onAutoReadingChanged ?? (_) {},
        onAutoReadingPaceChanged: (_) {},
        onLayoutDebugModeChanged: (_) {},
        onCatalogPressed: () {},
        onBookmarksPressed: () {},
      ),
    ),
  );
}
