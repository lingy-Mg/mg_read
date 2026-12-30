/// Real host window and production routes, with in-memory settings and local
/// source results. Input events come from Flutter's integration test binding.
/// Android must use an isolated tvqa APK. Windows resizes the test window only.
library;

import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mg_read/app/app_router.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/library/presentation/widgets/tv_library_shell.dart';
import 'package:window_manager/window_manager.dart' show SizeToNative, WindowManager;

import '../test/app/mg_read_app_test_support.dart';
import '../test/support/tv_discovery_test_fixture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('TV switches between pointer, touch, trackpad and remote on the same route stack', (tester) async {
    if (Platform.isAndroid) expect(const String.fromEnvironment('MGREAD_APPLICATION_ID_SUFFIX'), 'tvqa');
    if (Platform.isWindows) {
      WindowManager.instance.getCurrent()!.setSize(const Size(720, 520).toNative(), false);
    }
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
    await settings.set(AppSettingKeys.tvMode, true);
    await settings.set(AppSettingKeys.sourceAutoUpdateCheckEnabled, false);
    final gateway = TvDiscoveryTestGateway()
      ..autoComplete = true
      // Keep header drag coverage when all the original short labels fit.
      ..extraCategories = const {'theater': '剧场版', 'classics': '经典动漫', 'comedy': '喜剧'}
      ..includeLibrary = true;
    await tester.pumpWidget(testMgReadApp(settings, sourceGateway: gateway));
    await _settle(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(TvLibraryShell)));
    final router = container.read(appRouterProvider);
    final controller = container.read(discoveryPageControllerProvider.notifier);
    final outer = find.byKey(const Key('tv-outer-navigation'));
    final scroll = tester.widget<SingleChildScrollView>(outer).controller!;
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    final report = binding.reportData ??= {};
    report['inputWindow'] = {'width': size.width, 'height': size.height, 'devicePixelRatio': tester.view.devicePixelRatio};
    final center = tester.getCenter(outer);
    final content = Offset(size.width * .7, size.height * .72);
    final focus = FocusManager.instance.primaryFocus;
    if (size.width <= 720) expect(scroll.position.maxScrollExtent, greaterThan(0));
    if (scroll.position.maxScrollExtent > 0) {
      await tester.dragFrom(center, const Offset(-220, 0), kind: PointerDeviceKind.mouse);
      await _settle(tester);
      expect(scroll.offset, greaterThan(0));
      await tester.sendEventToBinding(PointerScrollEvent(position: center, scrollDelta: const Offset(0, -1200)));
      await _settle(tester);
      expect(scroll.offset, 0);
      expect(FocusManager.instance.primaryFocus, same(focus));
      report['headerDragAndWheel'] = true;
    }
    await _pan(tester, center);
    expect(router.routeInformationProvider.value.uri.path, '/', reason: 'Browsing the header must not change pages.');
    await _pan(tester, content);
    expect(router.routeInformationProvider.value.uri.toString(), '/discover?tv=content');
    expect(find.text('首页全部推荐'), findsOneWidget);
    await tester.dragFrom(content, const Offset(-170, 0));
    await _settle(tester);
    expect(controller.tvPrimaryTarget, 'library');
    final filters = find.byKey(const Key('tv-open-filters'));
    await tester.tap(filters.hitTestable(), kind: PointerDeviceKind.mouse);
    await _settle(tester);
    expect(find.byKey(const Key('tv-filter-dialog')), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('tv-filter-dialog')), findsNothing);
    expect(
      FocusManager.instance.primaryFocus,
      tester.widget<Focus>(find.descendant(of: filters, matching: find.byType(Focus)).first).focusNode,
    );
    await _press(tester, LogicalKeyboardKey.select);
    expect(find.byKey(const Key('tv-filter-dialog')), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byKey(const Key('tv-filter-dialog')), findsNothing);
    final restored = tester.widget<Focus>(find.descendant(of: filters, matching: find.byType(Focus)).first).focusNode!;
    expect(restored.hasFocus, isTrue, reason: 'Platform back must restore the filter opener.');
    report['pointerDialogRemoteReturn'] = true;

    if (Platform.isWindows) {
      WindowManager.instance.getCurrent()!.setSize(const Size(1260, 740).toNative(), false);
      await _settle(tester);
      final resized = tester.view.physicalSize / tester.view.devicePixelRatio;
      report['resizedWindow'] = {'width': resized.width, 'height': resized.height};
      expect(resized.width, greaterThan(size.width));
      await _pan(tester, tester.getCenter(outer));
      expect(controller.tvPrimaryTarget, 'library', reason: 'A header that fits still owns its gestures.');
      expect(restored.hasFocus, isTrue, reason: 'Resizing must leave the current control focused.');
    }
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft, physicalKey: PhysicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab, physicalKey: PhysicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft, physicalKey: PhysicalKeyboardKey.controlLeft);
    await _settle(tester);
    expect(controller.tvPrimaryTarget, 'today');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(controller.tvPrimaryTarget, 'library');
    expect(tester.takeException(), isNull);
    report['keyboardAndRemoteReturn'] = true;
  }, timeout: const Timeout(Duration(minutes: 2)));
}

Future<void> _pan(WidgetTester tester, Offset position) async {
  final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
  await pad.panZoomStart(position);
  await pad.panZoomUpdate(position, pan: const Offset(-45, 0), timeStamp: const Duration(milliseconds: 30));
  await pad.panZoomUpdate(position, pan: const Offset(-155, 0), timeStamp: const Duration(milliseconds: 150));
  await pad.up(timeStamp: const Duration(milliseconds: 190));
  await _settle(tester);
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(
    key,
    physicalKey: {
      LogicalKeyboardKey.select: PhysicalKeyboardKey.enter,
      LogicalKeyboardKey.escape: PhysicalKeyboardKey.escape,
      LogicalKeyboardKey.arrowLeft: PhysicalKeyboardKey.arrowLeft,
    }[key],
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) =>
    tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 18));
