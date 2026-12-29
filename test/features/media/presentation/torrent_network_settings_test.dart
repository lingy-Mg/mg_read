/// Shared BT network preferences are applied only after all fields validate.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/media/presentation/torrent_network_settings.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  late FakeSettingsStore store;
  late AppSettingsManager settings;

  Future<void> open(WidgetTester tester) async {
    store = FakeSettingsStore();
    settings = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appSettingsProvider.overrideWithValue(settings)],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(onPressed: () => showTorrentNetworkSettings(context), child: const Text('打开设置')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, int index, String number) async {
    final field = find.byType(EditableText).at(index);
    await tester.ensureVisible(field);
    await tester.enterText(field, number);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
  }

  testWidgets('invalid limits cannot partially update the session, valid values survive restart on a narrow screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await open(tester);
    final writes = store.writeCalls;
    expect(find.text('BT 网络设置'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '2')).selected, isTrue);
    await enter(tester, 0, '1048577');
    await enter(tester, 1, '512');
    await enter(tester, 2, '15');
    await save(tester);
    expect(find.textContaining('1048576'), findsOneWidget);
    await enter(tester, 0, '1048576');
    await save(tester);
    expect(find.text('请输入 0 或 16 至 256 的整数'), findsOneWidget);
    expect(settings.get(AppSettingKeys.torrentUpKiB), 0);
    expect(store.writeCalls, writes);
    await enter(tester, 2, '128');
    final four = find.widgetWithText(ChoiceChip, '4');
    await tester.ensureVisible(four);
    await tester.tap(four);
    await tester.pumpAndSettle();
    await save(tester);
    expect(find.text('BT 网络设置'), findsNothing);
    expect(store.writeCalls, writes + 1);
    final reopened = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await reopened.initialize();
    addTearDown(reopened.close);
    expect(reopened.get(AppSettingKeys.torrentDownKiB), 1048576);
    expect(reopened.get(AppSettingKeys.torrentUpKiB), 512);
    expect(reopened.get(AppSettingKeys.torrentPeers), 128);
    expect(reopened.get(AppSettingKeys.torrentParallel), 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling discards changed rates and concurrency', (tester) async {
    await open(tester);
    await enter(tester, 1, '400');
    final one = find.widgetWithText(ChoiceChip, '1');
    await tester.ensureVisible(one);
    await tester.tap(one);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.torrentUpKiB), 0);
    expect(settings.get(AppSettingKeys.torrentParallel), 2);
  });
}
