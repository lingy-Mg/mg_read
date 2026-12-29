/// 从普通模式设置进入 TV，遥控操作后切回普通模式。仅替换渲染通道和应用测试环境，
/// 保留实际路由、主题和焦点遍历，避免在目标控件上预先注入焦点。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/features/profile/presentation/tv_profile_page.dart';

import 'mg_read_app_test_support.dart';

void main() {
  const channel = MethodChannel('mgread/rendering_settings');
  for (final (mobile, tv, scale, reduced) in [
    (const Size(390, 844), const Size(1280, 720), 1.0, false),
    (const Size(320, 640), const Size(640, 360), 1.6, true),
  ]) {
    testWidgets('touch and remote round trip at $tv, scale $scale, reduced motion $reduced', (tester) async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => {'selected': 'auto', 'activeRenderer': 'opengl', 'restartRequired': false});
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = mobile;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final settings = await createTestAppSettings(themeMode: 'light');
      addTearDown(settings.close);
      await settings.set(AppSettingKeys.noAnimations, reduced);
      await settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, false);
      await tester.pumpWidget(testMgReadApp(settings));
      await tester.pumpAndSettle();
      const ProfileRoute().go(appRootNavigatorKey.currentContext!);
      await tester.pumpAndSettle();

      Future<void> tap(String key) async {
        final target = find.byKey(Key(key));
        if (target.hitTestable().evaluate().isEmpty) {
          if (target.evaluate().isEmpty) {
            final scrollable = find.descendant(of: find.byType(ProfilePage), matching: find.byType(Scrollable)).first;
            await tester.scrollUntilVisible(target, 100, scrollable: scrollable);
          }
          await Scrollable.ensureVisible(tester.element(target), alignment: .5);
          await tester.pumpAndSettle();
        }
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      String focusedAction() {
        final ancestors = <String>[];
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((element) {
          if (element.widget.key != null) ancestors.add(element.widget.key.toString());
          return ancestors.length < 3;
        });
        return ancestors.join(' / ');
      }

      Future<void> press(LogicalKeyboardKey key, [String? target]) async {
        final before = focusedAction();
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (target == null) return;
        final action = find.byKey(Key(target));
        final focus = tester.widget<Focus>(find.descendant(of: action, matching: find.byType(Focus)).first).focusNode!;
        expect(focus.hasFocus, isTrue, reason: 'After ${key.debugName} from $before, got ${focusedAction()}, expected $target');
        expect(action.hitTestable(), findsOneWidget, reason: target);
      }

      await tap('profile-setting-theme-appearance');
      await tap('profile-setting-display-settings');
      await tap('appearance-theme-mode-dark');
      expect(settings.get(AppSettingKeys.themeMode), 'dark');
      await tap('secondary-placeholder-back');
      await tap('secondary-placeholder-back');
      await tap('profile-quick-tv');
      expect(settings.get(AppSettingKeys.tvMode), isTrue);
      tester.view.physicalSize = tv;
      await tester.pumpAndSettle();
      expect(find.byType(TvProfilePage), findsOneWidget);

      const down = LogicalKeyboardKey.arrowDown;
      const right = LogicalKeyboardKey.arrowRight;
      const left = LogicalKeyboardKey.arrowLeft;
      const select = LogicalKeyboardKey.select;
      const back = LogicalKeyboardKey.escape;
      await press(down, 'tv-settings-section-0');
      await press(right, 'tv-setting-novel-settings');
      await press(select, 'bookshelf-auto-catalog-refresh');
      expect(find.byKey(const Key('profile-general-setting-novel-settings')), findsOneWidget);
      await press(select, 'bookshelf-auto-catalog-refresh');
      expect(settings.get(AppSettingKeys.bookshelfCatalogAutoRefreshEnabled), isFalse);
      await press(back, 'tv-setting-novel-settings');
      await press(left, 'tv-settings-section-0');
      await press(down, 'tv-settings-section-1');
      await press(right, 'tv-setting-display-settings');
      final wide = tv.width == 1280;
      if (wide) {
        await press(down, 'tv-setting-bookshelf-settings');
        await press(LogicalKeyboardKey.arrowUp, 'tv-setting-display-settings');
      }
      await press(wide ? right : down, 'tv-setting-theme-colors');
      await press(select);
      expect(find.byKey(const Key('profile-general-setting-theme-colors')), findsOneWidget);
      await press(back, 'tv-setting-theme-colors');
      if (wide) await press(left, 'tv-setting-display-settings');
      await press(left, 'tv-settings-section-1');
      await press(down, 'tv-settings-section-2');
      await press(right, 'tv-setting-source-management');
      await press(wide ? right : down, 'source-auto-update-check');
      await press(select, 'source-auto-update-check');
      expect(settings.get(AppSettingKeys.sourceAutoUpdateCheckEnabled), isTrue);
      if (wide) await press(left, 'tv-setting-source-management');
      await press(left, 'tv-settings-section-2');
      await press(down, 'tv-settings-section-3');
      await press(right, 'tv-setting-data-backup');
      await press(wide ? right : down, 'tv-setting-tv-companion');
      if (wide) await press(left, 'tv-setting-data-backup');
      await press(left, 'tv-settings-section-3');
      await press(down, 'tv-settings-section-4');
      await press(right, 'tv-setting-network-proxy');
      await press(left, 'tv-settings-section-4');
      await press(down, 'tv-settings-section-5');
      await press(right, 'tv-setting-edit-profile');
      await press(down, 'tv-setting-about');
      await press(select);
      expect(find.byKey(const Key('about-page-content')), findsOneWidget);
      await press(back, 'tv-setting-about');
      await press(left, 'tv-settings-section-5');
      await press(down, 'tv-settings-exit-mode');
      await press(select);
      tester.view.physicalSize = mobile;
      await tester.pumpAndSettle();
      expect(settings.get(AppSettingKeys.tvMode), isFalse);
      expect(settings.get(AppSettingKeys.themeMode), 'dark');
      expect(find.byKey(const Key('profile-quick-tv')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
