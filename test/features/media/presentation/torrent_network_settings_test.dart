/// Shared BT network preferences are applied only after all fields validate.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/media/application/torrent_tracker_service.dart';
import 'package:mg_read/features/media/presentation/torrent_network_settings.dart';

import '../../../core/settings/settings_testkit.dart';

void main() {
  late FakeSettingsStore store;
  late AppSettingsManager settings;

  Future<void> open(WidgetTester tester, {_TrackerService? trackers}) async {
    store = FakeSettingsStore();
    settings = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await settings.initialize();
    addTearDown(settings.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(settings),
          if (trackers != null) torrentTrackerServiceProvider.overrideWithValue(trackers),
        ],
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

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label).last;
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> subscriptions(WidgetTester tester, String value) async {
    final field = find.byType(EditableText).last;
    await tester.ensureVisible(field);
    await tester.enterText(field, value);
    await tester.pumpAndSettle();
  }

  testWidgets('narrow Tracker dialog shows live tests, time and latency without disclosing announce credentials', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final service = _TrackerService()..pending = Completer<void>();
    await open(tester, trackers: service);
    await enter(tester, 0, '765');
    await tap(tester, '公共 Tracker 管理');
    expect(find.text('当前使用内置备用列表'), findsOneWidget);
    expect(find.textContaining('HTTP、UDP'), findsOneWidget);
    expect(find.textContaining('XIU2'), findsOneWidget);
    expect(find.text('尚未成功更新'), findsOneWidget);
    await tap(tester, '手动更新并测速');
    expect(service.refreshes, 1);
    await tap(tester, '正在更新并测速…');
    expect(service.refreshes, 1);
    service.pending!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('2026-03-09 06:08'), findsOneWidget);
    expect(find.text('已选节点（2）'), findsOneWidget);
    expect(find.textContaining('tracker.example.org:6969'), findsOneWidget);
    expect(find.textContaining('[2001:db8::2]:8443'), findsOneWidget);
    expect(find.text('18 ms'), findsOneWidget);
    expect(find.text('87 ms'), findsOneWidget);
    expect(find.textContaining('private-key'), findsNothing);
    expect(find.text('当前使用内置备用列表'), findsNothing);
    await tap(tester, '关闭');
    expect(find.text('每日自动更新'), findsNothing);
    expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, '765');
    expect(settings.get(AppSettingKeys.torrentDownKiB), 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending edits cannot refresh the wrong subscription and blank restores XIU2', (tester) async {
    final service = _TrackerService();
    await open(tester, trackers: service);
    await tap(tester, '公共 Tracker 管理');
    await tap(tester, '每日自动更新');
    for (final value in ['http://example.org/list.txt', List.generate(6, (i) => 'https://example.org/list$i.txt').join('\n')]) {
      await subscriptions(tester, value);
      await tap(tester, '保存设置');
      expect(service.configurations, 0);
      expect(service.autoUpdate, isTrue);
      expect(find.text('请先保存修改，再手动更新。'), findsOneWidget);
    }
    const urls = 'https://example.org/first.txt\nhttps://example.net/second.txt';
    await subscriptions(tester, urls);
    await tap(tester, '手动更新并测速');
    expect(service.refreshes, 0);
    await tap(tester, '保存设置');
    expect(service.autoUpdate, isFalse);
    expect(service.subscriptions, urls);
    expect(service.refreshes, 0);
    expect(find.textContaining('自动更新已关闭'), findsOneWidget);
    await tap(tester, '手动更新并测速');
    expect(service.refreshes, 1);
    expect(find.text('已选节点（2）'), findsOneWidget);
    await tap(tester, '恢复默认订阅');
    expect(service.subscriptions, urls);
    await tap(tester, '保存设置');
    expect(service.subscriptions, isEmpty);
    expect(service.refreshes, 1);
    expect(find.text('当前使用内置备用列表'), findsOneWidget);
    await tap(tester, '每日自动更新');
    await tap(tester, '保存设置');
    expect(service.autoUpdate, isTrue);
    expect(service.refreshes, 2);
    expect(service.configurations, 3);
  });

  testWidgets('closing a Tracker draft discards its edits and an active refresh can finish after closing', (tester) async {
    final service = _TrackerService()..pending = Completer<void>();
    await open(tester, trackers: service);
    await tap(tester, '公共 Tracker 管理');
    await subscriptions(tester, 'https://example.org/custom.txt');
    await tap(tester, '取消');
    expect(service.subscriptions, isEmpty);
    expect(service.configurations, 0);
    await tap(tester, '公共 Tracker 管理');
    await tap(tester, '手动更新并测速');
    await tap(tester, '关闭');
    service.pending!.complete();
    await tester.pumpAndSettle();
    expect(service.refreshes, 1);
    expect(tester.takeException(), isNull);
    await tap(tester, '公共 Tracker 管理');
    expect(find.text('已选节点（2）'), findsOneWidget);
  });

  testWidgets('Tracker errors never show network exception or subscription details', (tester) async {
    final service = _TrackerService()
      ..fail = true
      ..message = '更新失败 https://example.org/path?token=private-key';
    await open(tester, trackers: service);
    await tap(tester, '公共 Tracker 管理');
    expect(find.textContaining('private-key'), findsNothing);
    await tap(tester, '手动更新并测速');
    expect(find.text('更新或测速失败，请检查网络后重试。'), findsOneWidget);
    await tap(tester, '每日自动更新');
    await tap(tester, '保存设置');
    expect(find.text('无法保存 Tracker 设置，请重试。'), findsOneWidget);
    expect(find.textContaining('private-key'), findsNothing);
    expect(service.autoUpdate, isTrue);
  });

  testWidgets('invalid limits cannot partially update the session, valid values survive restart on a narrow screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await open(tester);
    final writes = store.writeCalls;
    expect(find.text('BT 网络设置'), findsOneWidget);
    expect(tester.getSemantics(find.text('2')), isSemantics(isSelected: true));
    await enter(tester, 0, '1048577');
    await enter(tester, 1, '512');
    await enter(tester, 2, '15');
    await save(tester);
    expect(find.textContaining('1048576'), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText).first).focusNode.hasFocus, isTrue);
    await enter(tester, 0, '1048576');
    await save(tester);
    expect(find.text('请输入 0 或 16 至 256 的整数'), findsOneWidget);
    expect(tester.widget<EditableText>(find.byType(EditableText).last).focusNode.hasFocus, isTrue);
    expect(settings.get(AppSettingKeys.torrentUpKiB), 0);
    expect(store.writeCalls, writes);
    await enter(tester, 2, '128');
    final four = find.text('4');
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
    final one = find.text('1');
    await tester.ensureVisible(one);
    await tester.tap(one);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(settings.get(AppSettingKeys.torrentUpKiB), 0);
    expect(settings.get(AppSettingKeys.torrentParallel), 2);
  });
}

class _TrackerService extends Fake with ChangeNotifier implements TorrentTrackerService {
  @override
  final ready = Future<void>.value();
  @override
  bool autoUpdate = true;
  @override
  String subscriptions = '';
  @override
  bool updating = false;
  @override
  DateTime? lastSuccess;
  @override
  String? message;
  @override
  List<({String url, int milliseconds})> selected = [];

  bool fail = false;
  int refreshes = 0;
  int configurations = 0;
  Completer<void>? pending;

  @override
  Future<void> configure({required bool autoUpdate, required String subscriptions}) async {
    if (fail) throw StateError('https://example.org/path?token=private-key');
    configurations++;
    final changed = subscriptions != this.subscriptions;
    final refreshNeeded = autoUpdate && (changed || !this.autoUpdate);
    if (changed) {
      selected = [];
      lastSuccess = null;
      message = null;
    }
    this.autoUpdate = autoUpdate;
    this.subscriptions = subscriptions;
    notifyListeners();
    if (refreshNeeded) unawaited(refresh());
  }

  @override
  Future<void> refresh() async {
    refreshes++;
    if (fail) throw StateError('https://example.org/path?token=private-key');
    updating = true;
    notifyListeners();
    await pending?.future;
    selected = [
      (url: 'udp://user:private-key@tracker.example.org:6969/private-key?token=private-key', milliseconds: 18),
      (url: 'https://[2001:db8::2]:8443/announce?token=private-key', milliseconds: 87),
    ];
    lastSuccess = DateTime(2026, 3, 9, 6, 8);
    updating = false;
    message = '更新完成';
    notifyListeners();
  }
}
