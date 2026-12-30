/// 字体选项和外部目录的边界：调整内置字体不触发仓库 IO。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/src/api/contracts.dart';
import 'package:novel_reader_ui/src/api/models.dart';
import 'package:novel_reader_ui/src/core/auto_reading_coordinator.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';
import 'package:novel_reader_ui/src/ui/fonts/reader_font_strings.dart';
import 'package:novel_reader_ui/src/ui/reader_strings.dart';
import 'package:novel_reader_ui/src/ui/settings/reader_settings_sheet.dart';

void main() {
  testWidgets(
    'the catalog loads only when requested, then back returns to font choices',
    (tester) async {
      final repository = _Fonts();
      await tester.pumpWidget(_host(repository: repository));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReaderStrings.miSans));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReaderStrings.serif));
      await tester.pumpAndSettle();
      expect(repository.loads, 0);

      await tester.tap(find.text(ReaderStrings.externalFonts));
      await tester.pumpAndSettle();
      expect(repository.loads, 1);
      expect(find.text(ReaderFontStrings.empty), findsOneWidget);
      await tester.tap(find.byTooltip(ReaderStrings.back));
      await tester.pumpAndSettle();
      expect(find.text(ReaderStrings.fontWeight), findsOneWidget);
      expect(repository.loads, 1);
    },
  );

  testWidgets(
    'without a repository font reset preserves layout and reading colors',
    (tester) async {
      TextReaderPreferences? saved;
      await tester.pumpWidget(_host(onCommit: (value) => saved = value));
      await tester.pumpAndSettle();
      await tester.tap(find.text(ReaderStrings.miSans));
      await tester.pumpAndSettle();
      expect(find.text(ReaderStrings.externalFonts), findsNothing);
      await tester.tap(find.text(ReaderStrings.serif));
      await tester.pumpAndSettle();
      expect(saved!.font, ReaderFontPreset.serif);
      await tester.tap(find.byKey(const ValueKey('reader-reset-type')));
      await tester.pumpAndSettle();
      expect(saved!.font, ReaderFontPreset.system);
      expect(saved!.fontWeight, TextReaderPreferences.defaults.fontWeight);
      expect(saved!.fontSize, TextReaderPreferences.defaults.fontSize);
      expect(saved!.horizontalPadding, 40);
      expect(saved!.lineHeight, 2.1);
      expect(saved!.theme, ReaderThemePreset.deepNight);
    },
  );
}

Widget _host({
  ReaderFontRepository? repository,
  ValueChanged<TextReaderPreferences>? onCommit,
}) => MaterialApp(
  home: ReaderSettingsSheet(
    preferences: const TextReaderPreferences(
      fontSize: 27,
      fontWeight: 600,
      lineHeight: 2.1,
      horizontalPadding: 40,
      theme: ReaderThemePreset.deepNight,
    ),
    platformCapabilities: const ReaderPlatformCapabilities(),
    commentsAvailable: false,
    autoReadingPace: ReaderAutoReadingPace.normal,
    layoutDebugMode: false,
    fontRepository: repository,
    onCustomFontSelected: (_, _) {},
    onFontError: (error) => fail(error.toString()),
    onPreferencesPreview: (_) {},
    onPreferencesCommit: onCommit ?? (_) {},
    onStartAutoReading: () {},
    onAutoReadingPaceChanged: (_) {},
    onLayoutDebugModeChanged: (_) {},
    onFinish: () {},
  ),
);

final class _Fonts implements ReaderFontRepository {
  int loads = 0;

  @override
  Future<List<ReaderFontDescriptor>> loadCatalog() async {
    loads++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected font request: ${invocation.memberName}');
}
