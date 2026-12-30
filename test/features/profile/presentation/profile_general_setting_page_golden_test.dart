/// 外观页验证日夜配色、宽屏并排和书架分组的真实字体截图。
/// 这些基线只覆盖 Flutter 布局，不替代设备和物理遥控器验收。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/presentation/profile_general_setting_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  setUpAll(() async {
    final FontLoader miSans = FontLoader('packages/novel_reader_ui/MiSans')
      ..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'));
    final FontLoader materialIcons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait(<Future<void>>[miSans.load(), materialIcons.load()]);
  });

  for (final (String settingId, String goldenName) in <(String, String)>[
    ('reading-settings', 'reading_settings_compact_light.png'),
    ('theme-appearance', 'appearance_settings_compact_light.png'),
    ('novel-settings', 'novel_settings_compact_light.png'),
    ('audio-settings', 'audio_settings_compact_light.png'),
    ('video-settings', 'video_settings_compact_light.png'),
    ('display-settings', 'display_settings_compact_light.png'),
    ('data-storage', 'data_storage_compact_light.png'),
  ]) {
    testWidgets('matches $settingId compact light reference', (WidgetTester tester) async {
      final AppSettingsManager settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
      await settings.initialize();
      addTearDown(settings.close);
      await _setViewport(tester);
      if (settingId == 'video-settings') {
        const channel = MethodChannel('mgread/rendering_settings');
        final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => {'selected': 'auto', 'activeRenderer': 'opengl', 'restartRequired': false},
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      }
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWithValue(settings)],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            builder: (context, child) => TvModeScope(enabled: false, onChanged: (_) {}, child: child!),
            home: ProfileGeneralSettingPage(settingId: settingId, onBackRequested: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$goldenName'));
      if (settingId == 'video-settings') {
        await tester.tap(find.byKey(const Key('video-advanced')));
        await tester.pumpAndSettle();
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/video_settings_advanced_light.png'));
      }
    });
  }

  for (final (name, size, dark, shelf) in <(String, Size, bool, bool)>[
    ('appearance_settings_palette_light.png', const Size(390, 844), false, false),
    ('appearance_settings_compact_dark.png', const Size(390, 844), true, false),
    ('appearance_settings_wide_light.png', const Size(1280, 900), false, false),
    ('appearance_settings_shelf_light.png', const Size(390, 844), false, true),
  ]) {
    testWidgets('matches theme-appearance $name', (tester) async {
      final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
      await settings.initialize();
      addTearDown(settings.close);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appSettingsProvider.overrideWithValue(settings)],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            builder: (context, child) => TvModeScope(enabled: false, onChanged: (_) {}, child: child!),
            home: ProfileGeneralSettingPage(settingId: shelf ? 'bookshelf-settings' : 'theme-colors', onBackRequested: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name'));
      if (shelf) {
        await tester.tap(find.byKey(const Key('appearance-layout-mode-card')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('appearance-cover-metadata-mode')), findsOneWidget);
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/appearance_settings_shelf_card_light.png'));
      }
    });
  }
}

Future<void> _setViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}
