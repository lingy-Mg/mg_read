/// TV settings remote flows, durable video choices and large-text dashboard.
/// Native renderer preferences are stubbed; no restart or network is invoked.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/features/profile/presentation/profile_general_setting_page.dart';
import 'package:mg_read/features/profile/presentation/network_proxy_settings_page.dart';
import 'package:mg_read/features/profile/presentation/about_page.dart';
import 'package:mg_read/features/profile/presentation/about_document_page.dart';
import 'package:mg_read/features/profile/presentation/feedback_page.dart';
import 'package:mg_read/features/profile/presentation/profile_settings_catalog.dart';
import 'package:mg_read/features/profile/presentation/tv_profile_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import '../../../core/settings/settings_testkit.dart';

void main() {
  late AppSettingsManager settings;
  const channel = MethodChannel('mgread/rendering_settings');

  setUpAll(() async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  setUp(() async {
    settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => {'selected': 'auto', 'activeRenderer': 'opengl', 'restartRequired': false},
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await settings.close();
  });

  Widget host({ValueChanged<String>? onSetting, ValueChanged<bool>? onModeChanged, double scale = 1, Widget? page}) => ProviderScope(
    overrides: [appSettingsProvider.overrideWithValue(settings)],
    child: Builder(
      builder: (context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appTvTheme(AppTheme.dark(), viewport: MediaQuery.sizeOf(context)),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: TvModeScope(
            enabled: true,
            onChanged: onModeChanged ?? (_) {},
            child: TvRemoteShortcuts(child: child!),
          ),
        ),
        home:
            page ??
            ProfilePage(
              appVersion: 'test',
              onPendingSettingRequested: onSetting,
              onVideoDownloadsRequested: () => onSetting?.call('downloads'),
              onEditRequested: () => onSetting?.call('edit'),
            ),
      ),
    ),
  );

  for (final (size, dpr, scale, twoColumns) in const [
    (Size(640, 360), 2.0, 1.0, false),
    (Size(840, 390), 3.0, 1.0, true),
    (Size(900, 420), 2.0, 1.0, true),
    (Size(1024, 768), 2.0, 1.0, true),
    (Size(1280, 720), 1.0, 1.0, true),
    (Size(640, 360), 2.0, 1.6, false),
    (Size(840, 390), 3.0, 2.0, false),
    (Size(1024, 768), 2.0, 1.6, false),
  ]) {
    testWidgets('TV adaptive settings at $size DPR $dpr scale $scale keep controls reachable', (tester) async {
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = size * dpr;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(host(scale: scale));
      await tester.pumpAndSettle();

      final category = find.byKey(const Key('tv-settings-section-2'));
      final reading = find.byKey(const Key('tv-setting-novel-settings'));
      final audio = find.byKey(const Key('tv-setting-audio-settings'));
      for (final target in [category, reading, audio]) {
        expect(tester.getSize(target).height, greaterThanOrEqualTo(44));
      }
      expect(tester.getTopLeft(reading).dy == tester.getTopLeft(audio).dy, twoColumns);
      if (scale == 1 && size.height <= 420) {
        expect(tester.getSize(category).width, lessThanOrEqualTo(132));
        expect(find.byKey(const Key('tv-settings-section-5')).hitTestable(), findsOneWidget);
      }
      if (size == const Size(1280, 720)) {
        expect(tester.getSize(category).height, greaterThanOrEqualTo(52));
        expect(tester.getSize(reading).width, greaterThanOrEqualTo(450));
      }
      await tester.tap(category, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final source = find.byKey(const Key('tv-setting-source-management'));
      final update = find.byKey(const Key('source-auto-update-check'));
      expect(tester.getTopLeft(source).dy == tester.getTopLeft(update).dy, twoColumns);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_focus(tester, 'tv-setting-source-management').hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      final next = twoColumns ? 'tv-setting-downloads-cache' : 'source-auto-update-check';
      expect(_focus(tester, next).hasFocus, isTrue);
      expect(find.byKey(Key(next)).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('TV page and boundary keys keep focus in the active settings pane', (tester) async {
    tester.view.physicalSize = const Size(640, 360) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final opened = <String>[];
    await tester.pumpWidget(host(onSetting: opened.add, onModeChanged: (_) => opened.add('mode')));
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    final first = _focus(tester, 'tv-settings-section-0');
    first.requestFocus();
    await tester.pumpAndSettle();
    await press(LogicalKeyboardKey.pageDown);
    expect(first.hasFocus, isFalse);
    await press(LogicalKeyboardKey.end);
    expect(_focus(tester, 'tv-settings-exit-mode').hasFocus, isTrue);
    expect(find.byKey(const Key('tv-settings-exit-mode')).hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.home);
    expect(first.hasFocus, isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    final novel = _focus(tester, 'tv-setting-novel-settings');
    expect(novel.hasFocus, isTrue);
    await press(LogicalKeyboardKey.end);
    expect(novel.hasFocus, isFalse);
    await press(LogicalKeyboardKey.home);
    expect(novel.hasFocus, isTrue);
    expect(opened, isEmpty);
  });

  testWidgets('TV appearance opens Display first and restores both panel and rail focus at 640x360 DPR 2', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      host(
        onSetting: (id) {
          final navigator = Navigator.of(tester.element(find.byType(TvProfilePage)));
          navigator.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => ProfileGeneralSettingPage(settingId: id, onBackRequested: navigator.pop),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    _focus(tester, 'tv-settings-section-0').requestFocus();
    await tester.pumpAndSettle();
    await press(LogicalKeyboardKey.arrowDown);
    final appearance = _focus(tester, 'tv-settings-section-1');
    expect(appearance.hasFocus, isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    final display = _focus(tester, 'tv-setting-display-settings');
    expect(display.hasFocus, isTrue);
    expect(find.byKey(const Key('tv-setting-display-settings')).hitTestable(), findsOneWidget);
    await press(LogicalKeyboardKey.select);
    expect(find.byKey(const Key('profile-general-setting-display-settings')), findsOneWidget);
    expect(find.byKey(const Key('profile-tv-mode')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(display));
    await press(LogicalKeyboardKey.arrowLeft);
    expect(appearance.hasFocus, isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    expect(display.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV remote confirms the same setting after a mouse click and tablet rotation', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final opened = <String>[];
    await tester.pumpWidget(host(onSetting: opened.add));
    await tester.pumpAndSettle();
    final audio = find.byKey(const Key('tv-setting-audio-settings'));
    final novel = find.byKey(const Key('tv-setting-novel-settings'));
    expect(tester.getTopLeft(audio).dy, tester.getTopLeft(novel).dy);
    await tester.tap(audio, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(opened, ['audio-settings']);
    tester.view.physicalSize = const Size(720, 1280) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(audio).dy, greaterThan(tester.getTopLeft(novel).dy));
    expect(_focus(tester, 'tv-setting-audio-settings').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opened, ['audio-settings', 'audio-settings']);
  });

  testWidgets('wide TV settings accept mouse clicks and keep vertical focus in the same column', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final opened = <String>[];
    await tester.pumpWidget(host(onSetting: opened.add));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv-settings-section-2')), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    final source = find.byKey(const Key('tv-setting-source-management'));
    final update = find.byKey(const Key('source-auto-update-check'));
    expect(tester.getTopLeft(source).dy, tester.getTopLeft(update).dy);
    expect(tester.getTopRight(source).dx, lessThan(tester.getTopLeft(update).dx));
    final before = settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled);
    _focus(tester, 'source-auto-update-check').requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_focus(tester, 'tv-setting-import-export').hasFocus, isTrue);
    expect(settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled), before);
    await tester.tap(source, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(opened, ['source-management']);
    tester.view.physicalSize = const Size(2560, 1440) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    expect(_focus(tester, 'tv-setting-source-management').hasFocus, isTrue);
    expect(tester.getTopLeft(find.byKey(const Key('tv-setting-downloads-cache'))).dy, tester.getTopLeft(source).dy);
    expect(tester.takeException(), isNull);
  });

  testWidgets('returning from a child page restores the exact setting action', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      host(
        onSetting: (_) {
          Navigator.of(
            tester.element(find.byType(TvProfilePage)),
          ).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('子设置'))));
        },
      ),
    );
    await tester.pumpAndSettle();
    _focus(tester, 'tv-settings-section-4').requestFocus();
    await tester.pumpAndSettle();
    final focus = _focus(tester, 'tv-setting-network-proxy');
    focus.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('子设置'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(find.byKey(const Key('tv-setting-network-proxy')).hitTestable(), findsOneWidget);
  });

  testWidgets('TV video choices save by remote and keep focus through the save', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    expect(find.byType(TvProfilePage), findsOneWidget);
    _focus(tester, 'video-decoder-hardware').requestFocus();
    await tester.pumpAndSettle();
    final before = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.videoDecoderMode), 'hardware');
    expect(FocusManager.instance.primaryFocus, before);
    expect(tester.widget<TvFocusable>(find.byKey(const Key('video-decoder-hardware'))).selected, isTrue);
    await expectLater(find.byType(TvProfilePage), matchesGoldenFile('goldens/tv_settings_dashboard.png'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('category rail keeps focus and outgoing panels cannot capture right', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    String? opened;
    await tester.pumpWidget(host(onSetting: (id) => opened = id));
    await tester.pumpAndSettle();
    _focus(tester, 'tv-settings-section-0').requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 30));
    expect(FocusManager.instance.primaryFocus, _focus(tester, 'tv-settings-section-1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 30));
    expect(FocusManager.instance.primaryFocus, _focus(tester, 'tv-settings-section-2'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, _focus(tester, 'tv-setting-source-management'));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opened, 'source-management');
    expect(tester.takeException(), isNull);
  });

  testWidgets('every TV category exposes a direct remote mode exit', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    var exitCount = 0;
    await tester.pumpWidget(
      host(
        onModeChanged: (enabled) {
          expect(enabled, isFalse);
          exitCount++;
        },
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      _focus(tester, 'tv-settings-section-$i').requestFocus();
      await tester.pumpAndSettle();
      _focus(tester, 'tv-settings-exit-mode').requestFocus();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tv-settings-exit-mode')).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
    }
    expect(exitCount, 6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV exposes the same settings and platform tools without intermediate category routes', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final opened = <String>[];
    await tester.pumpWidget(host(onSetting: opened.add));
    await tester.pumpAndSettle();
    final categories = ProfileSettingsCatalog.categories;
    for (var i = 0; i < categories.length; i++) {
      final rail = _focus(tester, 'tv-settings-section-$i');
      rail.requestFocus();
      await tester.pumpAndSettle();
      for (final item in ProfileSettingsCatalog.children(categories[i].id)!) {
        final key = item.id == 'video-settings' ? 'profile-video-settings' : 'tv-setting-${item.id}';
        expect(find.byKey(Key(key)), findsOneWidget, reason: item.title);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(rail.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(rail.hasFocus, isTrue);
    }
    expect(opened, isEmpty);
    for (final (index, action) in [(2, 'video-downloads'), (5, 'edit-profile')]) {
      _focus(tester, 'tv-settings-section-$index').requestFocus();
      await tester.pumpAndSettle();
      _focus(tester, 'tv-setting-$action').requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
    }
    expect(opened, ['downloads', 'edit']);
  });

  testWidgets('direction keys reach both reading shortcuts and the video choices from the top tab', (tester) async {
    tester.view.physicalSize = const Size(1280, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    _focus(tester, 'app-nav-profile').requestFocus();
    await tester.pumpAndSettle();
    for (final (key, target) in [
      (LogicalKeyboardKey.arrowDown, 'tv-settings-section-0'),
      (LogicalKeyboardKey.arrowRight, 'tv-setting-novel-settings'),
      (LogicalKeyboardKey.arrowRight, 'tv-setting-audio-settings'),
      (LogicalKeyboardKey.arrowLeft, 'tv-setting-novel-settings'),
      (LogicalKeyboardKey.arrowDown, 'video-ad-filter-on'),
      (LogicalKeyboardKey.arrowRight, 'video-ad-filter-off'),
      (LogicalKeyboardKey.arrowLeft, 'video-ad-filter-on'),
      (LogicalKeyboardKey.arrowLeft, 'tv-settings-section-0'),
      (LogicalKeyboardKey.arrowUp, 'app-nav-profile'),
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(_focus(tester, target).hasFocus, isTrue, reason: target);
    }
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('short screen scrolls through categories to reach the mode switch at $scale', (tester) async {
      tester.view.physicalSize = const Size(640, 360) * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      bool? nextMode;
      await tester.pumpWidget(host(scale: scale, onModeChanged: (enabled) => nextMode = enabled));
      await tester.pumpAndSettle();
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final exit = find.byKey(const Key('tv-settings-exit-mode'));
      expect(exit.hitTestable(), findsNothing);
      if (scale == 1) {
        expect(find.byKey(const Key('tv-settings-section-3')).hitTestable(), findsOneWidget);
      }
      _focus(tester, 'tv-settings-section-0').requestFocus();
      await tester.pumpAndSettle();
      await key(LogicalKeyboardKey.arrowDown);
      await key(LogicalKeyboardKey.arrowDown);
      await key(LogicalKeyboardKey.arrowRight);
      expect(_focus(tester, 'tv-setting-source-management').hasFocus, isTrue);
      await key(LogicalKeyboardKey.arrowDown);
      final update = _focus(tester, 'source-auto-update-check');
      expect(update.hasFocus, isTrue);
      final before = settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled);
      await key(LogicalKeyboardKey.select);
      expect(settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled), !before);
      expect(update.hasFocus, isTrue);
      if (scale == 1) {
        await expectLater(find.byType(TvProfilePage), matchesGoldenFile('goldens/tv_settings_data_short.png'));
      }
      await key(LogicalKeyboardKey.arrowLeft);
      for (var i = 2; i < 6; i++) {
        final railKey = 'tv-settings-section-$i';
        expect(_focus(tester, railKey).hasFocus, isTrue);
        expect(find.byKey(Key(railKey)).hitTestable(), findsOneWidget);
        await key(LogicalKeyboardKey.arrowDown);
      }
      expect(_focus(tester, 'tv-settings-exit-mode').hasFocus, isTrue);
      expect(exit.hitTestable(), findsOneWidget);
      expect(nextMode, isNull);
      await key(LogicalKeyboardKey.arrowUp);
      expect(_focus(tester, 'tv-settings-section-5').hasFocus, isTrue);
      await key(LogicalKeyboardKey.arrowDown);
      await key(LogicalKeyboardKey.select);
      expect(nextMode, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('large-text remote changes reading, audio, appearance and shelf preferences in place', (tester) async {
    tester.view.physicalSize = const Size(640, 360) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);

    Future<void> open(String id) async {
      await tester.pumpWidget(
        host(
          scale: 1.6,
          page: ProfileGeneralSettingPage(settingId: id, onBackRequested: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> choose(String key) async {
      final node = _focus(tester, key);
      node.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue, reason: key);
      expect(tester.takeException(), isNull);
    }

    await open('novel-settings');
    await choose('novel-preload-5');
    await choose('bookshelf-auto-catalog-refresh');
    expect(settings.get(AppSettingKeys.novelPreloadChapterCount), 5);
    expect(settings.get(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled), isFalse);
    await open('audio-settings');
    await choose('audio-exit-behavior-continue');
    await choose('audio-mini-player-style-square');
    await choose('profile-audio-remember-position');
    expect(settings.get(AppSettingKeys.audioExitBehavior), 'continue');
    expect(settings.get(AppSettingKeys.audioMiniPlayerStyle), 'square');
    expect(settings.get(AppSettingKeys.audioRememberPosition), isFalse);
    await open('theme-colors');
    await choose('appearance-dark-theme-color-forestBlack');
    await choose('appearance-theme-color-green');
    expect(settings.get(AppSettingKeys.darkThemeColor), 'forestBlack');
    expect(settings.get(AppSettingKeys.themeColor), 'green');
    await open('display-settings');
    await choose('appearance-theme-mode-light');
    await choose('appearance-no-animations');
    expect(settings.get(AppSettingKeys.themeMode), 'light');
    expect(settings.get(AppSettingKeys.noAnimations), isTrue);
    await open('bookshelf-settings');
    await choose('appearance-layout-mode-card');
    await choose('appearance-cover-metadata-mode-insideCover');
    await choose('bookshelf-unread-badge');
    expect(settings.get(AppSettingKeys.homeLayoutMode), 'card');
    expect(settings.get(AppSettingKeys.homeCoverMetadataMode), 'insideCover');
    expect(settings.get(AppSettingKeys.bookshelfUnreadBadgeEnabled), isFalse);
  });

  testWidgets('remote can change proxy fields and open support actions at 640 by 360', (tester) async {
    tester.view.physicalSize = const Size(640, 360) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(host(scale: 1.6, page: NetworkProxySettingsPage(onBackRequested: () {})));
    await tester.pumpAndSettle();
    for (final key in ['network-proxy-protocol-socks5', 'network-proxy-audio']) {
      final target = find.byKey(Key(key));
      await tester.scrollUntilVisible(
        target,
        180,
        scrollable: find.descendant(of: find.byKey(const Key('network-proxy-content')), matching: find.byType(Scrollable)).first,
      );
      final node = _focus(tester, key);
      node.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(node.hasFocus, isTrue);
      expect(tester.widget<TvFocusable>(find.descendant(of: target, matching: find.byType(TvFocusable))).selected, isTrue);
    }
    String? requested;
    await tester.pumpWidget(
      host(
        scale: 1.6,
        page: AboutPage(appVersion: '1', onBackRequested: () {}, onDestinationRequested: (_) {}, onItemRequested: (id) => requested = id),
      ),
    );
    await tester.pumpAndSettle();
    _focus(tester, 'profile-detail-back').requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_focus(tester, 'about-action-update').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(_focus(tester, 'about-action-agreement').hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(requested, 'agreement');
    await tester.pumpWidget(
      host(
        scale: 1.6,
        page: AboutDocumentPage(kind: AboutDocumentKind.agreement, onBackRequested: () {}),
      ),
    );
    await tester.pumpAndSettle();
    final body = tester.state<ScrollableState>(find.descendant(of: find.byType(AboutDocumentPage), matching: find.byType(Scrollable)));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(body.position.pixels, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(body.position.pixels, lessThan(body.position.viewportDimension));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(body.position.pixels, body.position.maxScrollExtent);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(body.position.pixels, body.position.minScrollExtent);
    await tester.pumpWidget(
      host(
        scale: 1.6,
        page: FeedbackPage(onBackRequested: () {}, onDestinationRequested: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('feedback-open-github')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every TV settings category fits a short display with large text', (tester) async {
    tester.view.physicalSize = const Size(640, 360) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(host(scale: 1.6));
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      _focus(tester, 'tv-settings-section-$i').requestFocus();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}

FocusNode _focus(WidgetTester tester, String key) =>
    tester.widget<Focus>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Focus)).first).focusNode!;
