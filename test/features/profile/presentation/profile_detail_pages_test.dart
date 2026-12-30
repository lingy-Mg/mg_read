/// 个人资料详情页的布局与交互测试。
///
/// 职责：
/// - 验证详情页路由、固定顶部栏和本地反馈交互。
///
/// 注意：
/// - 测试固定浅色 Widget 几何，不宣称设备视觉验收。
///
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/profile/presentation/about_page.dart';
import 'package:mg_read/features/profile/presentation/feedback_page.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';
import 'package:mg_read/features/lan_sync/presentation/lan_sync_page.dart';

import '../../../app/mg_read_app_test_support.dart';

void main() {
  testWidgets('profile opens typed about and feedback routes and back returns', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);

    final Finder profileScroll = find.byKey(const Key('profile-page-content'));
    final Finder profileScrollable = find.descendant(of: profileScroll, matching: find.byType(Scrollable));
    final Finder aboutAction = find.byKey(const Key('profile-setting-about'));
    await tester.scrollUntilVisible(aboutAction, 220, scrollable: profileScrollable);
    await tester.drag(profileScrollable, const Offset(0, -24));
    await tester.pumpAndSettle();
    await tester.tap(aboutAction);
    await tester.pumpAndSettle();
    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.text('统一阅读'), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);

    await tester.tap(find.byKey(const Key('profile-detail-back')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);

    final Finder feedbackAction = find.byKey(const Key('profile-setting-feedback'));
    await tester.scrollUntilVisible(feedbackAction, 180, scrollable: profileScrollable);
    await tester.tap(feedbackAction);
    await tester.pumpAndSettle();
    expect(find.byType(FeedbackPage), findsOneWidget);
    expect(find.byKey(const Key('feedback-open-github')), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);

    await tester.tap(find.byKey(const Key('profile-detail-back')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
  });

  testWidgets('profile opens the on-demand LAN sync page', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('局域网同步'));
    await tester.pumpAndSettle();

    expect(find.byType(LanSyncPage), findsOneWidget);
    expect(find.text('发送数据'), findsOneWidget);
    expect(find.byKey(const Key('lan-sync-scan')), findsOneWidget);
    expect(find.byKey(const Key('lan-sync-temporary-transfer')), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);

    await tester.tap(find.byKey(const Key('lan-sync-back')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
  });

  testWidgets('about keeps the version and update action together above support and documents', (tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_aboutHost());
    await tester.pumpAndSettle();
    final topBar = tester.getRect(find.byKey(const Key('profile-detail-top-bar')));
    final icon = tester.getRect(find.byKey(const Key('about-app-icon')));
    final update = tester.getRect(find.byKey(const Key('about-action-update')));
    final version = tester.getRect(find.text('版本 1.2.0'));

    expect(topBar.top, closeTo(24, 0.1));
    expect(topBar.height, AppSpacing.minimumTouchTarget);
    expect(icon.top, greaterThan(topBar.bottom));
    expect(update.center.dy, closeTo(icon.center.dy, 0.1));
    expect(update.left, greaterThan(version.right));
    expect(update.height, greaterThanOrEqualTo(AppSpacing.minimumTouchTarget));
    expect(find.byKey(const Key('about-action-licenses')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
  });

  testWidgets('feedback keeps the privacy notice visible and preparation optional', (tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_feedbackHost());
    await tester.pumpAndSettle();
    final privacy = find.textContaining('反馈内容会公开');
    final open = find.byKey(const Key('feedback-open-github'));
    final copy = find.byKey(const Key('feedback-copy-address'));
    expect(tester.getBottomLeft(privacy).dy, lessThan(tester.getTopLeft(open).dy));
    expect(tester.getSize(open).height, greaterThanOrEqualTo(AppSpacing.minimumTouchTarget));
    expect(tester.getSize(copy).width, greaterThanOrEqualTo(AppSpacing.minimumTouchTarget));
    expect(find.textContaining('附上截图'), findsNothing);
    await tester.tap(find.byKey(const Key('feedback-preparation')));
    await tester.pumpAndSettle();
    expect(find.textContaining('附上截图'), findsOneWidget);
    expect(privacy, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('feedback can copy the address without opening the browser', (tester) async {
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_feedbackHost());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('复制反馈地址'));
    await tester.pumpAndSettle();
    expect(calls.single.arguments, containsPair('text', githubFeedbackUrl));
    expect(find.text('已复制反馈地址。'), findsOneWidget);
  });

  testWidgets('about and feedback keep their title bars fixed while content scrolls', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_aboutHost());
    await tester.pumpAndSettle();

    await tester.drag(find.byKey(const Key('about-page-content')), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('profile-detail-top-bar'))).top, 24);

    await tester.pumpWidget(_feedbackHost());
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(const Key('feedback-page-content')), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('profile-detail-top-bar'))).top, 24);
  });

  testWidgets('feedback page exposes the GitHub Issues address and external-browser action', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_feedbackHost());
    await tester.pumpAndSettle();

    expect(find.text('在 GitHub 上反馈'), findsOneWidget);
    expect(find.text(githubFeedbackUrl), findsOneWidget);
    expect(find.byKey(const Key('feedback-open-github')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('feedback GitHub action opens the issue page externally', (WidgetTester tester) async {
    final calls = <MethodCall>[];
    const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, null));

    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_feedbackHost());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('feedback-open-github')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'launch');
    final arguments = calls.single.arguments as Map<Object?, Object?>;
    expect(arguments['url'], githubFeedbackUrl);
    expect(arguments['useWebView'], isFalse);
    expect(arguments['useSafariVC'], isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile detail pages omit the primary navigation bar', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    await tester.pumpWidget(_aboutHost());
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
    await tester.pumpWidget(_feedbackHost());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-bottom-navigation')), findsNothing);
  });

  testWidgets('profile exposes theme action while detail pages keep their own chrome', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    final settings = await createTestAppSettings(themeMode: 'light');
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('theme-mode-toggle')), findsOneWidget);

    final Finder profileScroll = find.byKey(const Key('profile-page-content'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('profile-setting-about')),
      220,
      scrollable: find.descendant(of: profileScroll, matching: find.byType(Scrollable)),
    );
    await tester.drag(find.descendant(of: profileScroll, matching: find.byType(Scrollable)), const Offset(0, -24));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-setting-about')));
    await tester.pumpAndSettle();

    final Finder aboutPage = find.byType(AboutPage);
    expect(aboutPage, findsOneWidget);
    expect(Theme.of(tester.element(aboutPage)).brightness, Brightness.light);
    expect(find.byKey(const Key('theme-mode-toggle')), findsNothing);
  });
}

Widget _aboutHost() {
  return _host(
    child: AboutPage(appVersion: '1.2.0', onBackRequested: () {}, onDestinationRequested: (_) {}),
  );
}

Widget _feedbackHost() {
  return _host(
    child: FeedbackPage(onBackRequested: () {}, onDestinationRequested: (_) {}),
  );
}

Widget _host({required Widget child}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    builder: (BuildContext context, Widget? routedChild) {
      final MediaQueryData mediaQuery = MediaQuery.of(context);
      return MediaQuery(
        data: mediaQuery.copyWith(padding: const EdgeInsets.only(top: 24), viewPadding: const EdgeInsets.only(top: 24)),
        child: routedChild ?? const SizedBox.shrink(),
      );
    },
    home: child,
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
