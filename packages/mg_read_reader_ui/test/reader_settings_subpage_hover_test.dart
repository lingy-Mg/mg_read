import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:novel_reader_ui/src/api/models.dart';
import 'package:novel_reader_ui/src/core/auto_reading_coordinator.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';
import 'package:novel_reader_ui/src/ui/reader_strings.dart';
import 'package:novel_reader_ui/src/ui/reader_theme.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_sheet.dart';

void main() {
  testWidgets(
    'large text keeps spacing and font actions reachable on a narrow screen',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 420));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      TextReaderPreferences? saved;
      await tester.pumpWidget(
        _host(
          scale: 1.5,
          preferences: TextReaderPreferences.defaults.copyWith(
            theme: ReaderThemePreset.deepNight,
            fontSize: 32,
            lineHeight: 2.1,
            horizontalPadding: 40,
          ),
          onCommit: (preferences) => saved = preferences,
        ),
      );
      await tester.pumpAndSettle();
      Future<void> open(String label) async {
        final entry = find.text(label);
        await tester.ensureVisible(entry);
        await tester.pumpAndSettle();
        await tester.tap(entry);
        await tester.pumpAndSettle();
      }

      await open('排版');
      await open('页边距');
      final back = find.byTooltip(ReaderStrings.back);
      final initialBackPosition = tester.getCenter(back);
      final bottomMargin = find.text('64').last;
      await tester.ensureVisible(bottomMargin);
      await tester.pumpAndSettle();
      await tester.tap(bottomMargin);
      await tester.pumpAndSettle();
      expect(saved!.bottomPadding, 64);
      expect(tester.getCenter(back), initialBackPosition);
      await tester.tap(back);
      await tester.pumpAndSettle();

      await open(ReaderStrings.miSans);
      expect(find.text(ReaderStrings.typography), findsOneWidget);
      final decrease = find.byTooltip(ReaderStrings.decreaseFontSize);
      await tester.ensureVisible(decrease);
      await tester.pumpAndSettle();
      await tester.tap(decrease);
      await tester.pumpAndSettle();
      expect(saved!.fontSize, 31);
      expect(saved!.bottomPadding, 64);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'more settings follow the active night palette without reopening',
    (tester) async {
      TextReaderPreferences? saved;
      await tester.pumpWidget(
        _host(onCommit: (preferences) => saved = preferences),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == ReaderStrings.night,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReaderStrings.moreSettings));
      await tester.pumpAndSettle();
      final currentPalette = ReaderPalette.fromPreset(saved!.theme);
      expect(currentPalette.systemBrightness, Brightness.dark);
      expect(
        tester
            .widget<SwitchListTile>(find.byType(SwitchListTile).first)
            .activeTrackColor,
        currentPalette.accent,
      );
      final before = saved!.singleHandMode;
      await tester.tap(find.text(ReaderStrings.singleHandMode));
      await tester.pumpAndSettle();
      expect(saved!.singleHandMode, !before);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'reduced motion switches settings pages and controls immediately',
    (tester) async {
      await tester.pumpWidget(_host(disableAnimations: true));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReaderStrings.moreSettings));
      await tester.pump();
      expect(find.byType(MotionSwitchListTile), findsWidgets);
      for (final animated in tester.widgetList<AnimatedSize>(
        find.byType(AnimatedSize),
      )) {
        expect(animated.duration, Duration.zero);
      }
      for (final animated in tester.widgetList<AnimatedContainer>(
        find.byType(AnimatedContainer),
      )) {
        expect(animated.duration, Duration.zero);
      }
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('more settings switch rows clip hover feedback to their shape', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    await tester.tap(find.text(ReaderStrings.moreSettings));
    await tester.pumpAndSettle();

    final Finder switches = find.byType(SwitchListTile);
    expect(switches, findsWidgets);
    for (final Element tile in switches.evaluate()) {
      final Material material = tile.findAncestorWidgetOfExactType<Material>()!;
      expect(material.clipBehavior, Clip.antiAlias);
    }
  });
}

Widget _host({
  bool disableAnimations = false,
  double scale = 1,
  TextReaderPreferences preferences = TextReaderPreferences.defaults,
  ValueChanged<TextReaderPreferences>? onCommit,
}) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
        textScaler: TextScaler.linear(scale),
      ),
      child: child!,
    ),
    home: ReaderSettingsSheet(
      preferences: preferences,

      platformCapabilities: const ReaderPlatformCapabilities(),
      commentsAvailable: false,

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
  );
}
