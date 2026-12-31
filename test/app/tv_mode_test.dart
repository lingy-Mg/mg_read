import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/app/app_tv_companion.dart';
import 'package:mg_read/features/tv_companion/application/companion_text_input.dart';
import 'package:mg_read/features/profile/presentation/profile_general_setting_page.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/features/profile/presentation/tv_profile_page.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/library/presentation/widgets/library_home_shell.dart';
import 'package:mg_read/features/library/presentation/widgets/tv_library_shell.dart';

import '../core/settings/settings_testkit.dart';
import 'mg_read_app_test_support.dart';

void main() {
  testWidgets('Android landscape phones, tablets and TV canvases retain safe targets across display scales', (tester) async {
    addTearDown(tester.view.reset);
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.tvMode, true);
    const screens = [
      // Physical pixels, DPR, logical left cutout and bottom gesture inset.
      // Two different phone resolutions share the same 640 x 360 canvas.
      (Size(1920, 1080), 3.0, 0.0, 0.0),
      (Size(2560, 1440), 4.0, 0.0, 0.0),
      (Size(1600, 900), 2.0, 0.0, 0.0),
      (Size(1280, 720), 2.0, 0.0, 0.0),
      (Size(1600, 720), 2.0, 28.0, 16.0),
      (Size(2400, 1080), 3.0, 32.0, 20.0),
      (Size(2400, 1080), 3.5, 28.0, 16.0),
      (Size(2712, 1220), 3.25, 32.0, 20.0),
      (Size(3200, 1440), 4.0, 32.0, 20.0),
      (Size(1280, 720), 1.5, 0.0, 0.0),
      (Size(1600, 900), 1.5, 0.0, 0.0),
      (Size(1920, 1080), 1.75, 0.0, 0.0),
      (Size(2560, 1440), 2.25, 0.0, 0.0),
      (Size(2048, 1536), 2.0, 0.0, 24.0),
      (Size(2560, 1600), 2.0, 0.0, 24.0),
      (Size(1280, 720), 1.0, 0.0, 0.0),
      (Size(1920, 1080), 1.5, 0.0, 0.0),
      (Size(1920, 1080), 1.0, 0.0, 0.0),
      (Size(3840, 2160), 2.0, 0.0, 0.0),
      (Size(3840, 2160), 1.0, 0.0, 0.0),
    ];
    final titles = <Size, double>{};
    final bars = <Size, double>{};
    for (final (pixels, ratio, left, bottom) in screens) {
      tester.view.devicePixelRatio = ratio;
      tester.view.physicalSize = pixels;
      final padding = FakeViewPadding(left: left * ratio, bottom: bottom * ratio);
      tester.view.viewPadding = padding;
      tester.view.padding = padding;
      if (titles.isEmpty) await tester.pumpWidget(testMgReadApp(settings));
      await tester.pumpAndSettle();
      final home = find.byKey(const Key('app-nav-home'));
      final history = find.byKey(const Key('tv-nav-history'));
      final size = pixels / ratio;
      final description = '$pixels @ $ratio';
      final title = tester.widget<Text>(find.descendant(of: home, matching: find.text('首页'))).style!.fontSize!;
      final barHeight = tester.getSize(find.byKey(const Key('tv-outer-navigation'))).height;
      expect(title, closeTo(titles.putIfAbsent(size, () => title), .01), reason: description);
      expect(barHeight, closeTo(bars.putIfAbsent(size, () => barHeight), .01), reason: description);
      if (size.height <= 400) {
        expect(title, inInclusiveRange(14, 15.5), reason: description);
        expect(barHeight, inInclusiveRange(44, 48), reason: description);
      }
      for (final target in [home, history, find.byKey(const Key('app-nav-profile'))]) {
        final bounds = tester.getRect(target);
        expect(target.hitTestable(), findsOneWidget, reason: description);
        expect(bounds.left, greaterThanOrEqualTo(left), reason: description);
        expect(bounds.right, lessThanOrEqualTo(size.width), reason: description);
        expect(bounds.height, greaterThanOrEqualTo(44), reason: description);
        expect(bounds.bottom, lessThanOrEqualTo(size.height - bottom), reason: description);
      }
      expect(tester.takeException(), isNull, reason: description);
    }
    expect(titles[const Size(3840, 2160)]!, greaterThan(titles[const Size(1920, 1080)]!));
    for (final sizes in [bars, titles]) {
      expect(sizes[const Size(800, 360)]!, lessThan(sizes[const Size(1024, 768)]!));
      expect(sizes[const Size(1024, 768)]!, lessThan(sizes[const Size(1280, 720)]!));
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-search-action')).hitTestable(), findsOneWidget);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1920, 1080);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final search = find.byKey(const Key('discovery-search-action'));
    final searchFocus = tester.widget<Focus>(find.descendant(of: search, matching: find.byType(Focus)).first).focusNode;
    expect(FocusManager.instance.primaryFocus, same(searchFocus));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<FilledButton>(), isNotNull);
  });

  testWidgets('high-DPI TV adapts to logical space and keeps pointer and focus targets aligned on resize', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.tvMode, true);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    final home = find.byKey(const Key('app-nav-home'));
    final bar = find.byKey(const Key('tv-outer-navigation'));
    final history = find.byKey(const Key('tv-nav-history'));
    final all = find.byKey(const Key('tv-nav-all'));
    final compactHeight = tester.getSize(bar).height;
    final compactText = Theme.of(tester.element(home)).textTheme.titleLarge!.fontSize!;
    expect(compactHeight, inInclusiveRange(44, 48));
    expect(tester.getSize(all).height, greaterThanOrEqualTo(44));
    expect(tester.getCenter(history).dy, closeTo(tester.getCenter(all).dy, 1));
    expect(history.hitTestable(), findsOneWidget);
    final reading = find.byKey(const Key('tv-nav-reading'));
    final touch = tester.getRect(reading);
    final painted = tester.getRect(find.descendant(of: reading, matching: find.byType(DecoratedBox)).first);
    expect(touch.height, greaterThanOrEqualTo(44));
    expect(painted.height, inInclusiveRange(34, 38));
    expect(painted.center.dy, closeTo(touch.center.dy, .5));
    // The clear space above the visible label remains tappable.
    await tester.tapAt(touch.topCenter + const Offset(0, 1));
    await tester.pumpAndSettle();
    expect(find.text('暂无阅读内容'), findsOneWidget);
    final focus = FocusManager.instance.primaryFocus;
    tester.view.physicalSize = const Size(2560, 1440);
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).height, greaterThan(compactHeight));
    expect(Theme.of(tester.element(home)).textTheme.titleLarge!.fontSize!, greaterThan(compactText));
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV destinations open on focus and Discovery search opens on OK', (tester) async {
    const renderingChannel = MethodChannel('mgread/rendering_settings');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      renderingChannel,
      (_) async => {'selected': 'auto', 'activeRenderer': 'opengl', 'restartRequired': false},
    );
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(renderingChannel, null));
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.tvMode, true);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    final router = ProviderScope.containerOf(tester.element(find.byType(TvLibraryShell))).read(appRouterProvider);
    final home = find.byKey(const Key('app-nav-home'));
    tester.widget<Focus>(find.descendant(of: home, matching: find.byType(Focus)).first).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    for (final entry in {'discover': '/discover', 'profile': '/profile'}.entries) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, entry.value);
      final action = find.byKey(Key('app-nav-${entry.key}'));
      final focus = tester.widget<Focus>(find.descendant(of: action, matching: find.byType(Focus)).first).focusNode;
      expect(FocusManager.instance.primaryFocus, focus);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/discover');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source-search-query')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source-search-query')), findsOneWidget);
    expect(find.byKey(const Key('tv-outer-navigation')), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('discovery-search-action')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');
    expect(
      FocusManager.instance.primaryFocus,
      tester.widget<Focus>(find.descendant(of: find.byKey(const Key('app-nav-home')), matching: find.byType(Focus)).first).focusNode,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV empty shelf search returns directly to the shelf', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.tvMode, true);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    final shortcut = find.byKey(const Key('tv-nav-empty-search'));
    await tester.ensureVisible(shortcut);
    await tester.tap(shortcut);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source-search-query')), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-back')));
    await tester.pumpAndSettle();
    expect(find.byType(TvLibraryShell), findsOneWidget);
  });

  testWidgets('phone opens one TV search editor and back detaches it', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await settings.set(AppSettingKeys.tvMode, true);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(TvLibraryShell)));
    final input = container.read(companionTextInputProvider);
    final openSearch = container.read(
      Provider(
        (ref) =>
            () => openCompanionSearch(ref),
      ),
    );
    final opened = openSearch();
    await tester.pumpAndSettle();
    await opened;
    expect(input.attached, isTrue);
    await openSearch();
    final session = input.begin('phone', 'search');
    input.update('phone', {...session, 'text': '山海', 'revision': 1});
    await tester.pumpAndSettle();
    expect(find.text('山海'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(input.attached, isFalse);
    expect(input.active, isFalse);
    expect(find.byType(TvLibraryShell), findsOneWidget);
  });

  testWidgets('TV activation repeats never retrigger standard controls', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TvRemoteShortcuts(
          child: Scaffold(
            body: FilledButton(autofocus: true, onPressed: () => calls++, child: const Text('确认')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in [LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.space, LogicalKeyboardKey.gameButtonA]) {
      final before = calls;
      await tester.sendKeyDownEvent(key);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(key);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(calls - before, 1, reason: key.debugName);
    }
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('TV shortcut and display settings both preserve the return path', (tester) async {
    const renderingChannel = MethodChannel('mgread/rendering_settings');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      renderingChannel,
      (_) async => {'selected': 'auto', 'activeRenderer': 'opengl', 'restartRequired': false},
    );
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(renderingChannel, null));
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(LibraryHomeShell)));
    final router = container.read(appRouterProvider);
    router.go('/profile');
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.byKey(const Key('profile-tv-mode')), findsNothing);
    await tester.tap(find.byKey(const Key('profile-quick-tv')));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.tvMode), isTrue);
    expect(find.byType(TvProfilePage), findsOneWidget);
    expect(router.routeInformationProvider.value.uri.path, '/profile');
    await tester.tap(find.byKey(const Key('tv-settings-section-1')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-general-setting-display-settings')), findsOneWidget);
    await tester.tap(find.byKey(const Key('secondary-placeholder-back')));
    await tester.pumpAndSettle();
    final display = find.byKey(const Key('tv-setting-display-settings'));
    expect(tester.widget<Focus>(find.descendant(of: display, matching: find.byType(Focus)).first).focusNode!.hasFocus, isTrue);
    await tester.tap(find.byKey(const Key('tv-settings-exit-mode')));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.tvMode), isFalse);
    await tester.tap(find.byKey(const Key('profile-setting-theme-appearance')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-tv-mode')), findsNothing);
    await tester.tap(find.byKey(const Key('profile-setting-display-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-tv-mode')));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.tvMode), isTrue);
    expect(find.byKey(const Key('profile-general-setting-display-settings')), findsOneWidget);
    await tester.tap(find.byKey(const Key('secondary-placeholder-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('profile-general-setting-theme-appearance')), findsOneWidget);
    await tester.tap(find.byKey(const Key('secondary-placeholder-back')));
    await tester.pumpAndSettle();
    expect(find.byType(TvProfilePage), findsOneWidget);
    await tester.tap(find.byKey(const Key('tv-settings-exit-mode')));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.tvMode), isFalse);
    expect(router.routeInformationProvider.value.uri.path, '/profile');
    expect(find.byKey(const Key('profile-tv-mode')), findsNothing);
    router.go('/profile/settings/display-settings');
    await tester.pumpAndSettle();
    expect(find.byType(ProfileGeneralSettingPage), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('profile-tv-mode'))).value, isFalse);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('TV preference survives store reload without replacing ordinary preferences', () async {
    final store = FakeSettingsStore();
    final first = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await first.initialize();
    expect(first.get(AppSettingKeys.tvMode), isFalse);
    await first.set(AppSettingKeys.themeMode, 'light');
    await first.set(AppSettingKeys.tvMode, true);
    await first.flush();
    final saved = Map<String, SettingsDocument>.of(store.documents);
    await first.close();
    final secondStore = FakeSettingsStore()..documents.addAll(saved);
    final second = AppSettingsManager(store: secondStore, registry: AppSettingKeys.registry);
    await second.initialize();
    expect(second.get(AppSettingKeys.tvMode), isTrue);
    expect(second.get(AppSettingKeys.themeMode), 'light');
    await second.close();
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('root switches in place and restores ordinary light theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final settings = await createTestAppSettings(themeMode: 'light');
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryHomeShell), findsOneWidget);
    await settings.set(AppSettingKeys.tvMode, true);
    await tester.pumpAndSettle();
    expect(find.byType(TvLibraryShell), findsOneWidget);
    expect(Theme.of(tester.element(find.byType(TvLibraryShell))).brightness, Brightness.dark);
    await settings.set(AppSettingKeys.tvMode, false);
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.tvMode), isFalse);
    expect(find.byType(LibraryHomeShell), findsOneWidget);
    expect(Theme.of(tester.element(find.byType(LibraryHomeShell))).brightness, Brightness.light);
  }, timeout: const Timeout(Duration(minutes: 1)));
}
