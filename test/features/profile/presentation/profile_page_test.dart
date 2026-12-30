import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/features/profile/presentation/profile_view_data.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_overview_card.dart';
import 'package:mg_read/features/profile/presentation/widgets/profile_settings_list.dart';
import 'package:mg_read/features/profile/domain/profile_identity.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';

void main() {
  testWidgets('places the Android profile header directly below the system inset', (WidgetTester tester) async {
    await tester.pumpWidget(_host(topInset: 24));
    await tester.pumpAndSettle();

    expect(tester.getRect(find.byType(ProfileTopBar)).top, 24);
  });

  testWidgets('groups preferences, management and support on mobile', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    expect(find.text('我的'), findsAtLeastNWidgets(2));
    expect(find.byType(ProfileOverviewCard), findsOneWidget);
    expect(find.text('书海行者'), findsOneWidget);
    expect(find.text('本地'), findsOneWidget);
    expect(find.text('VIP'), findsNothing);
    expect(find.text('使用偏好'), findsOneWidget);
    expect(find.text('内容与设备'), findsOneWidget);
    expect(find.text('数据源'), findsOneWidget);
    expect(find.text('阅读与播放'), findsOneWidget);
    expect(find.text('数据与存储'), findsOneWidget);
    expect(find.text('连接与设备'), findsOneWidget);
    expect(find.text('数据源管理'), findsNothing);
    expect(find.text('缓存管理'), findsNothing);
    expect(find.text('下载与缓存'), findsNothing);
    expect(find.text('清理缓存'), findsNothing);
    expect(find.text('隐私与权限'), findsNothing);
    expect(find.text('问题诊断'), findsNothing);
    expect(find.byKey(const Key('profile-tv-mode')), findsNothing);
    expect(find.byType(AppBottomNavigation), findsOneWidget);
    expect(find.byTooltip('通知'), findsNothing);
    expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);

    final Rect card = tester.getRect(find.byType(ProfileOverviewCard));
    final Rect firstSettingsRow = tester.getRect(find.byType(ProfileSettingsRow).first);
    expect(card.left, closeTo(AppSpacing.compactPagePadding, 0.1));
    expect(card.width, closeTo(350, 0.1));
    expect(card.bottom, lessThan(firstSettingsRow.top));
    expect(firstSettingsRow.height, AppSpacing.profileSettingsRowHeight);

    final ListView profileContent = tester.widget<ListView>(find.byKey(const Key('profile-page-content')));
    expect((profileContent.padding! as EdgeInsets).bottom, AppSpacing.profileContentBottomSafeDistance);
    final Scrollbar scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scrollbar.thumbVisibility, isFalse);
    expect(scrollbar.thickness, AppSpacing.unit - 1);

    final Finder firstSettingsIcon = find.descendant(of: find.byType(ProfileSettingsRow).first, matching: find.byType(Icon));
    expect(tester.widget<Icon>(firstSettingsIcon.first).size, AppSpacing.profileSettingsIconSize);
    final Finder firstSettingsChevron = find.descendant(
      of: find.byType(ProfileSettingsRow).first,
      matching: find.byIcon(Icons.chevron_right_rounded),
    );
    expect(
      tester.widget<Icon>(firstSettingsChevron),
      isA<Icon>().having((Icon icon) => icon.size, 'chevron size', AppSpacing.profileChevronSize),
    );
    await tester.scrollUntilVisible(
      find.text('系统与支持'),
      200,
      scrollable: find.descendant(of: find.byKey(const Key('profile-page-content')), matching: find.byType(Scrollable)),
    );
    expect(find.text('系统与支持'), findsOneWidget);
    expect(find.text('高级设置'), findsOneWidget);
  });

  testWidgets('keeps the full settings index above navigation and reads each description once', (tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_host(topInset: 24));
    await tester.pumpAndSettle();
    final reading = find.byKey(const Key('profile-setting-reading-settings'));
    expect(tester.getSemantics(reading).label, '阅读与播放，小说阅读、音频与视频播放器');
    final feedback = find.byKey(const Key('profile-setting-feedback'));
    expect(feedback.hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(feedback).dy, lessThanOrEqualTo(tester.getTopLeft(find.byType(AppBottomNavigation)).dy));
  });

  testWidgets('uses the reference text hierarchy and selected profile nav', (WidgetTester tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final Text pageTitle = tester.widget<Text>(find.descendant(of: find.byType(ProfileTopBar), matching: find.text('我的')));
    final Text settingTitle = tester.widget<Text>(find.text('阅读与播放'));
    final Text settingDescription = tester.widget<Text>(find.text('小说 · 音频 · 视频'));
    final Finder profileNavigation = find.byKey(const Key('app-nav-profile'));
    final SemanticsNode profileSemantics = tester.getSemantics(profileNavigation);

    expect(pageTitle.style?.fontSize, AppSpacing.pageTitleSize);
    expect(pageTitle.style?.fontWeight, AppTypography.heading);
    expect(settingTitle.style?.fontSize, AppTypography.itemTitle);
    expect(settingTitle.style?.fontWeight, AppTypography.medium);
    expect(settingDescription.style?.fontSize, AppTypography.secondary);
    expect(settingDescription.style?.fontWeight, AppTypography.regular);
    expect(profileSemantics.flagsCollection.isSelected, Tristate.isTrue);
    expect(profileSemantics.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('hides the theme action when no app callback is provided', (WidgetTester tester) async {
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('theme-mode-toggle')), findsNothing);

    await tester.tap(find.byKey(const Key('profile-setting-reading-settings')));
    await tester.pumpAndSettle();
    expect(find.text('此功能暂不可用。'), findsOneWidget);
  });

  testWidgets('delegates the remaining header theme action to the app layer', (WidgetTester tester) async {
    var themeRequested = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: ProfilePage(appVersion: '9.8.7', onToggleTheme: () => themeRequested = true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('通知'), findsNothing);
    await tester.tap(find.byKey(const Key('theme-mode-toggle')));

    expect(themeRequested, isTrue);
    expect(find.text('此功能暂不可用。'), findsNothing);
  });

  testWidgets('shows LAN sync as an explicit on-demand action', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    expect(find.text('局域网同步'), findsOneWidget);
    expect(find.byKey(const Key('profile-setting-data-backup')), findsNothing);
    expect(find.text('已开启'), findsNothing);
  });

  testWidgets('shows the supplied installed version in the about row', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(const Key('profile-page-content')), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(find.text('版本 9.8.7'), findsOneWidget);
  });

  testWidgets('shows local identity and delegates profile editing', (WidgetTester tester) async {
    var editRequested = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: ProfilePage(
          appVersion: '9.8.7',
          profileIdentity: const ProfileIdentity(displayName: '纸间旅人', motto: '在每一页里遇见新的世界。'),
          onEditRequested: () => editRequested = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('纸间旅人'), findsOneWidget);
    expect(find.text('在每一页里遇见新的世界。'), findsOneWidget);
    await tester.tap(find.byTooltip('编辑资料'));

    expect(editRequested, isTrue);
  });

  testWidgets('delegates a destination selection to the app layer', (WidgetTester tester) async {
    AppNavigationDestination? requestedDestination;
    await tester.pumpWidget(
      _host(
        onDestinationRequested: (AppNavigationDestination destination) {
          requestedDestination = destination;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-home')));
    expect(requestedDestination, AppNavigationDestination.home);
  });

  testWidgets('delegates each category to a separate route', (tester) async {
    final opened = <String>[];
    await tester.pumpWidget(_host(onPendingSettingRequested: opened.add));
    await tester.pumpAndSettle();
    for (final id in ['reading-settings', 'theme-appearance', 'data-storage', 'connection-devices', 'advanced-settings']) {
      final entry = find.byKey(Key('profile-setting-$id'));
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();
    }
    expect(opened, ['reading-settings', 'theme-appearance', 'data-storage', 'connection-devices', 'advanced-settings']);
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets('groups profile and support beside the settings on wide windows', (WidgetTester tester) async {
    await _setViewport(tester, const Size(1280, 900));
    await tester.pumpWidget(_host());
    await tester.pumpAndSettle();

    final Rect card = tester.getRect(find.byType(ProfileOverviewCard));
    final preferences = tester.getRect(find.text('使用偏好'));
    final support = tester.getRect(find.text('系统与支持'));
    expect(card.right, lessThan(preferences.left));
    expect(card.top, closeTo(preferences.top, 0.1));
    expect(card.bottom, lessThan(support.top));
    expect(card.left, closeTo(support.left, .1));
  });

  testWidgets('quick actions open sources, sync and TV directly on a narrow screen', (tester) async {
    await _setViewport(tester, const Size(320, 640));
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: TvModeScope(enabled: false, onChanged: (enabled) => opened.add('tv=$enabled'), child: child!),
        ),
        home: ProfilePage(
          appVersion: '1',
          onPluginCenterRequested: () => opened.add('sources'),
          onLanSyncRequested: () => opened.add('sync'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in ['sources', 'sync', 'tv']) {
      final target = find.byKey(Key('profile-quick-$key'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    expect(opened, ['sources', 'sync', 'tv=true']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile setting rows grow for large text without losing semantics', (WidgetTester tester) async {
    await _setViewport(tester, const Size(320, 640));
    final SemanticsHandle semantics = tester.ensureSemantics();
    try {
      const String longTitle = '一个很长的阅读器与播放器设置标题';
      const String longDescription = '这是一个很长的设置描述，用于验证大字体下仍然可以换行阅读完整内容。';
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: ProfileSettingsList(
              items: const <ProfileSettingsItemViewData>[
                ProfileSettingsItemViewData(
                  id: 'large-text',
                  title: longTitle,
                  description: longDescription,
                  icon: ProfileSettingsIcon.reading,
                ),
              ],
              onItemPressed: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder row = find.byKey(const Key('profile-setting-large-text'));
      expect(tester.getRect(row).height, greaterThan(AppSpacing.profileSettingsRowHeight));
      expect(find.text(longTitle), findsOneWidget);
      expect(find.text(longDescription), findsOneWidget);
      expect(tester.widget<Text>(find.text(longTitle)).maxLines, 2);
      expect(tester.widget<Text>(find.text(longDescription)).maxLines, 2);
      expect(tester.getSemantics(row).label, contains(longDescription));
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}

Widget _host({
  ValueChanged<AppNavigationDestination>? onDestinationRequested,
  VoidCallback? onToggleTheme,
  ValueChanged<String>? onPendingSettingRequested,
  double topInset = 0,
  TextScaler? textScaler,
}) {
  return MaterialApp(
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    builder: (BuildContext context, Widget? child) {
      final MediaQueryData mediaQuery = MediaQuery.of(context);
      return MediaQuery(
        data: mediaQuery.copyWith(
          padding: EdgeInsets.only(top: topInset),
          viewPadding: EdgeInsets.only(top: topInset),
          textScaler: textScaler ?? mediaQuery.textScaler,
        ),
        child: child ?? const SizedBox.shrink(),
      );
    },
    home: ProfilePage(
      appVersion: '9.8.7',
      onDestinationRequested: onDestinationRequested,
      onToggleTheme: onToggleTheme,
      onPendingSettingRequested: onPendingSettingRequested,
    ),
  );
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}
