/// “关于我们”页面族的独立组件测试。
///
/// 职责：
/// - 验证关于页包含手动更新入口和四个已接入条目。
/// - 验证仓库地址交给外部浏览器，调用失败时给出提示。
/// - 验证协议、隐私、开源许可与联系页面具备真实内容和交互。
///
/// 注意：
/// - 测试不加载根路由，避免与其他并发功能的编译状态耦合。
///
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/app_update/application/github_apk_update.dart';
import 'package:mg_read/features/profile/presentation/about_document_page.dart';
import 'package:mg_read/features/profile/presentation/about_page.dart';
import 'package:mg_read/features/profile/presentation/contact_page.dart';
import 'package:mg_read/features/profile/presentation/open_source_licenses_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

void main() {
  testWidgets('TV update retains focus and ignores repeat confirmations while the check is pending', (tester) async {
    final result = Completer<UpdateCheckResult<GitHubApkRelease>>();
    var checks = 0;
    await tester.pumpWidget(
      _host(
        AboutPage(
          appVersion: '1',
          onBackRequested: _noop,
          onDestinationRequested: (_) {},
          onCheckForUpdate: () {
            checks++;
            return result.future;
          },
        ),
        tv: true,
      ),
    );
    await tester.pumpAndSettle();
    final update = find.byKey(const Key('about-action-update'));
    await tester.ensureVisible(update);
    await tester.pumpAndSettle();
    await tester.tap(update, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('正在检查更新…'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(checks, 1);
    result.complete(const UpdateCheckResult(UpdateCheckStatus.upToDate));
    await tester.pumpAndSettle();
    expect(find.text('当前已是最新版本。'), findsOneWidget);
    expect(Focus.of(tester.element(find.text('检查更新'))).hasFocus, isTrue);
  });

  testWidgets('TV license opens by remote, pages through the full text and restores the selected package', (tester) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    LicenseRegistry.addLicense(
      () => Stream<LicenseEntry>.value(
        LicenseEntryWithLineBreaks(const ['mg_read_tv_component'], List.generate(80, (i) => 'License paragraph $i').join('\n\n')),
      ),
    );
    await tester.pumpWidget(_host(const OpenSourceLicensesPage(onBackRequested: _noop), tv: true));
    await tester.pumpAndSettle();
    final tile = find.text('mg_read_tv_component');
    await tester.scrollUntilVisible(tile, 100, scrollable: find.byType(Scrollable).first);
    final node = Focus.of(tester.element(tile));
    node.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    final document = find.byKey(const Key('tv-license-document'));
    final scroll = tester.state<ScrollableState>(find.descendant(of: document, matching: find.byType(Scrollable)).first);
    final point = tester.getCenter(document);
    final trackpad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await trackpad.panZoomStart(point);
    await trackpad.panZoomUpdate(point, pan: const Offset(0, -30));
    await trackpad.panZoomUpdate(point, pan: const Offset(0, -140));
    await trackpad.up();
    await tester.pumpAndSettle();
    final afterPan = scroll.position.pixels;
    expect(afterPan, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, greaterThan(afterPan));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, scroll.position.maxScrollExtent);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(document, findsNothing);
    expect(node.hasFocus, isTrue);
  });

  testWidgets('about page shows manual update and four completed items', (WidgetTester tester) async {
    await _setViewport(tester);
    final requestedItems = <String>[];
    await tester.pumpWidget(
      _host(
        AboutPage(
          appVersion: '9.8.7',
          onBackRequested: () {},
          onDestinationRequested: (_) {},
          onItemRequested: requestedItems.add,
          onCheckForUpdate: () async => const UpdateCheckResult(UpdateCheckStatus.upToDate),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('检查更新'), findsOneWidget);
    expect(find.byKey(const Key('about-action-update')), findsOneWidget);
    expect(find.byKey(const Key('about-action-agreement')), findsOneWidget);
    expect(find.byKey(const Key('about-action-privacy')), findsOneWidget);
    expect(find.byKey(const Key('about-action-licenses')), findsOneWidget);
    expect(find.byKey(const Key('about-action-contact')), findsOneWidget);
    expect(find.byKey(const Key('about-action-app-data')), findsNothing);
    expect(find.byKey(const Key('about-action-runtime-data')), findsNothing);
    expect(find.text('版本 9.8.7'), findsOneWidget);
    expect(find.text('GitHub 仓库'), findsOneWidget);
    expect(find.text(githubRepositoryUrl), findsOneWidget);
    expect(find.byKey(const Key('about-data-directories')), findsNothing);
    expect(tester.getTopLeft(find.text('交流与支持')).dy, lessThan(tester.getTopLeft(find.text('联系我们')).dy));
    expect(tester.getTopLeft(find.text('协议与许可')).dy, lessThan(tester.getTopLeft(find.text('隐私政策')).dy));

    await tester.tap(find.byKey(const Key('about-action-update')));
    await tester.pumpAndSettle();
    expect(find.text('当前已是最新版本。'), findsOneWidget);

    await tester.tap(find.byKey(const Key('about-action-agreement')));
    expect(requestedItems, <String>['agreement']);
  });

  testWidgets('about opens each available data directory', (WidgetTester tester) async {
    const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, null));
    await _setViewport(tester);
    final directory = Directory.fromUri(Directory.systemTemp.uri.resolve('MgRead 示例/'));
    var runtimeOpens = 0;
    await tester.pumpWidget(
      _host(
        AboutPage(
          appVersion: '9.8.7',
          onBackRequested: _noop,
          onDestinationRequested: (_) {},
          resolveAppDataDirectory: () async => directory,
          onOpenRuntimeDataDirectory: () async {
            runtimeOpens++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('打开应用数据目录'), findsNothing);
    expect(find.text('打开 Runtime 数据目录'), findsNothing);
    await tester.tap(find.byKey(const Key('about-data-directories')));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('打开应用数据目录'));
    await tester.pumpAndSettle();
    expect(calls.single.method, 'launch');
    expect(calls.single.arguments, containsPair('url', directory.uri.toString()));

    await tester.tap(find.text('打开 Runtime 数据目录'));
    await tester.pumpAndSettle();
    expect(runtimeOpens, 1);
    expect(calls, hasLength(1));
  });

  for (final outcome in <String>['success', 'unavailable', 'error']) {
    testWidgets('about repository browser launch: $outcome', (WidgetTester tester) async {
      const launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, (call) async {
        calls.add(call);
        if (outcome == 'error') throw PlatformException(code: 'unavailable');
        return outcome == 'success';
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcherChannel, null));
      await _setViewport(tester);
      await tester.pumpWidget(_host(AboutPage(appVersion: '9.8.7', onBackRequested: _noop, onDestinationRequested: (_) {})));
      await tester.pumpAndSettle();
      final link = find.byKey(const Key('about-github-repository'));
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pumpAndSettle();

      expect(calls, hasLength(1));
      expect(calls.single.method, 'launch');
      final arguments = calls.single.arguments as Map<Object?, Object?>;
      expect(arguments['url'], 'https://github.com/lingy-Mg/mg_read');
      expect(arguments['useWebView'], isFalse);
      expect(arguments['useSafariVC'], isFalse);
      expect(find.text('无法调用系统浏览器打开 GitHub 仓库地址。'), outcome == 'success' ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('agreement and privacy pages expose complete local sections', (WidgetTester tester) async {
    await _setViewport(tester);
    await tester.pumpWidget(_host(const AboutDocumentPage(kind: AboutDocumentKind.agreement, onBackRequested: _noop)));
    await tester.pumpAndSettle();

    expect(find.text('用户协议'), findsOneWidget);
    expect(find.textContaining('服务内容'), findsOneWidget);
    expect(find.text('4. 第三方内容'), findsOneWidget);
    expect(find.text('功能建设中'), findsNothing);

    await tester.pumpWidget(_host(const AboutDocumentPage(kind: AboutDocumentKind.privacy, onBackRequested: _noop)));
    await tester.pumpAndSettle();
    expect(find.text('隐私政策'), findsOneWidget);
    expect(find.textContaining('设备内数据'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('6. 管理与删除'),
      260,
      scrollable: find.descendant(of: find.byKey(const ValueKey<String>('about-document-privacy')), matching: find.byType(Scrollable)),
    );
    expect(find.text('6. 管理与删除'), findsOneWidget);
  });

  testWidgets('contact page opens the GitHub feedback page', (WidgetTester tester) async {
    await _setViewport(tester);
    var feedbackRequested = false;
    await tester.pumpWidget(
      _host(ContactPage(appVersion: '9.8.7', onBackRequested: _noop, onFeedbackRequested: () => feedbackRequested = true)),
    );
    await tester.pumpAndSettle();

    expect(find.text('GitHub Issues 反馈'), findsOneWidget);
    expect(find.text('查看反馈地址和提交方式'), findsOneWidget);
    expect(find.text('统一阅读 · 版本 9.8.7'), findsOneWidget);
    await tester.tap(find.byKey(const Key('contact-open-feedback')));
    expect(feedbackRequested, isTrue);
  });

  testWidgets('license page reads actual LicenseRegistry entries', (WidgetTester tester) async {
    LicenseRegistry.addLicense(
      () => Stream<LicenseEntry>.value(const LicenseEntryWithLineBreaks(<String>['mg_read_test_component'], 'MG Read test license text.')),
    );
    await _setViewport(tester);
    await tester.pumpWidget(_host(const OpenSourceLicensesPage(onBackRequested: _noop)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('open-source-license-list')), findsOneWidget);
    expect(find.text('mg_read_test_component'), findsOneWidget);
    expect(find.text('MG Read test license text.'), findsNothing);
    await tester.tap(find.text('mg_read_test_component'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('license-document')), findsOneWidget);
    expect(find.text('MG Read test license text.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('profile-detail-back')).hitTestable());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('license-document')), findsNothing);
    expect(find.text('mg_read_test_component'), findsOneWidget);
    expect(find.text('功能建设中'), findsNothing);
  });
}

void _noop() {}

Widget _host(Widget child, {bool tv = false}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light(),
    builder: (BuildContext context, Widget? routedChild) {
      final mediaQuery = MediaQuery.of(context);
      return MediaQuery(
        data: mediaQuery.copyWith(padding: const EdgeInsets.only(top: 24), viewPadding: const EdgeInsets.only(top: 24)),
        child: tv ? TvModeScope(enabled: true, onChanged: (_) {}, child: routedChild!) : routedChild!,
      );
    },
    home: child,
  );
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
