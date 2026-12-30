import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/profile/presentation/network_proxy_settings_page.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  testWidgets('large type keeps each protocol reachable and changes only the editable proxy preview', (tester) async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!,
          ),
          home: NetworkProxySettingsPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final protocol in ['socks5', 'https', 'http']) {
      final option = find.byKey(Key('network-proxy-protocol-$protocol'));
      await Scrollable.ensureVisible(tester.element(option), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      final position = Scrollable.of(tester.element(option)).position;
      position.jumpTo(position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('${protocol.toUpperCase()}://127.0.0.1:9000'), findsOneWidget);
      expect(find.text('使用系统'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('enables forced Runtime routing after a Windows media route is selected', (tester) async {
    if (!Platform.isWindows) return;
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: NetworkProxySettingsPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('network-proxy-system-card')), findsOneWidget);
    expect(find.text('自动使用系统代理'), findsOneWidget);
    expect(find.byKey(const Key('network-proxy-use-environment')), findsNothing);

    final scrollable = find.descendant(of: find.byKey(const Key('network-proxy-content')), matching: find.byType(Scrollable)).first;
    final videoRow = find.byKey(const Key('network-proxy-video'));
    await tester.scrollUntilVisible(videoRow, 220, scrollable: scrollable);
    final videoSwitch = find.descendant(of: videoRow, matching: find.byType(Switch));
    await Scrollable.ensureVisible(tester.element(videoSwitch), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(videoSwitch);
    await tester.pump();

    final forceSwitch = find.byKey(const Key('network-proxy-force-player-local'));
    await tester.scrollUntilVisible(forceSwitch, 220, scrollable: scrollable);
    await Scrollable.ensureVisible(tester.element(forceSwitch), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(forceSwitch).onChanged, isNotNull);
    await tester.tap(forceSwitch);
    await tester.pump();
    expect(tester.widget<Switch>(forceSwitch).value, isTrue);
  });
}
