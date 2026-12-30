import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/plugins/application/plugin_cache_manager.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/presentation/plugin_cache_management_page.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';

import '../../../support/visual_evidence.dart';

void main() {
  testWidgets('lists larger sources first, collapses empty rows and avoids showing a failed scan as zero', (tester) async {
    await loadVisualEvidenceFonts();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginCacheGatewayProvider.overrideWithValue(_PreviewGateway()),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => _connection([
              _plugin('source.manga', '漫游书库'),
              _plugin('source.book', '山海书屋'),
              _plugin('source.audio', '听书电台'),
              _plugin('source.empty', '空缓存书源'),
            ]),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: PluginCacheManagementPage(onBackRequested: () {}, onDestinationRequested: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('漫游书库')).dy, lessThan(tester.getTopLeft(find.text('山海书屋')).dy));
    expect(find.text('空缓存书源'), findsNothing);
    expect(find.text('14.0 MB'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_cache_phone.png'));
    await tester.tap(find.byKey(const Key('plugin-cache-clear-source.manga')));
    await tester.pumpAndSettle();
    expect(find.textContaining('约 8.0 MB'), findsOneWidget);
    await tester.tap(find.byKey(const Key('plugin-cache-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('已统计部分用量，1 个读取失败'), findsOneWidget);
    expect(find.text('暂时无法读取缓存用量'), findsOneWidget);
    expect(find.text('数据源缓存已清理 8.0 MB。'), findsOneWidget);
  });

  test('a superseded cache listing cannot start another usage scan', () async {
    final gateway = _CacheGateway();
    final connection = Completer<PluginRuntimeConnection>();
    final container = ProviderContainer(
      overrides: [
        pluginCacheGatewayProvider.overrideWithValue(gateway),
        pluginRuntimeConnectionProvider.overrideWith((ref) => connection.future),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen(pluginCacheManagementProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);
    container.invalidate(pluginCacheManagementProvider);
    final current = container.read(pluginCacheManagementProvider.future);
    connection.complete(_connection([_plugin('source.first', '读物')]));
    await current;
    expect(gateway.usageRequests, 1);
    gateway.completeNext(const PluginCacheUsage(pluginId: 'source.first', bytes: 512));
    await container.pump();
    expect(container.read(pluginCacheManagementProvider).requireValue.entries.single.bytes, 512);
  });

  test('catalog change rebuilds the cache-management source list', () async {
    var connection = _connection(<PluginRuntimePlugin>[_plugin('source.first', '第一个数据源')]);
    final container = ProviderContainer(
      overrides: [
        pluginCacheGatewayProvider.overrideWithValue(_ImmediateCacheGateway()),
        pluginRuntimeConnectionProvider.overrideWith((ref) async {
          ref.watch(pluginRuntimeCatalogChangeProvider);
          return connection;
        }),
      ],
    );
    addTearDown(container.dispose);
    final listener = container.listen(pluginCacheManagementProvider, (_, _) {}, fireImmediately: true);
    addTearDown(listener.close);

    final first = await container.read(pluginCacheManagementProvider.future);
    expect(first.entries.map((entry) => entry.pluginId), <String>['source.first']);

    connection = _connection(<PluginRuntimePlugin>[_plugin('source.second', '第二个数据源')]);
    container.read(pluginRuntimeCatalogChangeProvider.notifier).publish(pluginIds: const <String>{'source.first', 'source.second'});
    await Future<void>.value();
    final refreshed = await container.read(pluginCacheManagementProvider.future);

    expect(refreshed.entries.map((entry) => entry.pluginId), <String>['source.second']);
  });

  testWidgets('renders path-free data-source cache usage', (tester) async {
    final cacheGateway = _CacheGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginCacheGatewayProvider.overrideWithValue(cacheGateway),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => const PluginRuntimeConnection(
              isHealthy: true,
              nodeVersion: '26.10.0',
              runtimeVersion: '0.2.0-standard.2',
              plugins: <PluginRuntimePlugin>[
                PluginRuntimePlugin(
                  activeVersion: '1.0.0',
                  contentKinds: <String>['novel'],
                  displayName: '测试数据源',
                  enabled: true,
                  id: 'org.mgread.fixture',
                  name: 'fixture',
                  pendingVersion: null,
                  status: 'active',
                ),
                PluginRuntimePlugin(
                  activeVersion: '1.0.0',
                  contentKinds: <String>['novel'],
                  displayName: '第二数据源',
                  enabled: true,
                  id: 'org.mgread.fixture.second',
                  name: 'fixture-second',
                  pendingVersion: null,
                  status: 'active',
                ),
              ],
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginCacheManagementPage(onBackRequested: () {}, onDestinationRequested: (AppNavigationDestination _) {}),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('plugin-cache-content')), findsOneWidget);
    expect(find.text('测试数据源'), findsOneWidget);
    expect(find.text('第二数据源'), findsOneWidget);
    expect(find.text('正在读取缓存用量…'), findsNWidgets(2));
    expect(cacheGateway.usageRequests, 1);

    cacheGateway.completeNext(const PluginCacheUsage(pluginId: 'org.mgread.fixture', bytes: 1536));
    await tester.pump();
    await tester.pump();
    expect(cacheGateway.usageRequests, 2);
    expect(find.descendant(of: find.byKey(const Key('plugin-cache-org.mgread.fixture')), matching: find.text('1.5 KB')), findsOneWidget);
    expect(find.text('已统计 1 / 2 个数据源'), findsOneWidget);

    cacheGateway.completeNext(const PluginCacheUsage(pluginId: 'org.mgread.fixture.second', bytes: 2048));
    await tester.pump();
    await tester.pump();
    expect(find.text('2.0 KB'), findsOneWidget);
    expect(find.textContaining('plugin-cache'), findsNothing);

    await tester.tap(find.byKey(const Key('plugin-cache-clear-all')));
    await tester.pumpAndSettle();
    expect(find.text('清理全部数据源缓存？'), findsOneWidget);
    expect(find.byKey(const Key('plugin-cache-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('plugin-cache-confirm')));
    await tester.pump();
    await tester.pump();
    expect(find.text('数据源缓存已清理 3.5 KB。'), findsOneWidget);

    cacheGateway.completeNext(const PluginCacheUsage(pluginId: 'org.mgread.fixture', bytes: 0));
    await tester.pump();
    cacheGateway.completeNext(const PluginCacheUsage(pluginId: 'org.mgread.fixture.second', bytes: 0));
    await tester.pump();

    await tester.pump(const Duration(seconds: 2));
    expect(cacheGateway.usageRequests, 4);
    expect(find.text('2 个数据源暂无缓存'), findsOneWidget);
    expect(find.text('测试数据源'), findsNothing);
    await tester.tap(find.byKey(const Key('plugin-cache-show-empty')));
    await tester.pumpAndSettle();
    expect(find.text('测试数据源'), findsOneWidget);
  });
}

PluginRuntimeConnection _connection(List<PluginRuntimePlugin> plugins) =>
    PluginRuntimeConnection(isHealthy: true, nodeVersion: '26.10.0', runtimeVersion: 'test-runtime', plugins: plugins);

PluginRuntimePlugin _plugin(String id, String displayName) => PluginRuntimePlugin(
  activeVersion: '1.0.0',
  contentKinds: const <String>['novel'],
  displayName: displayName,
  enabled: true,
  id: id,
  name: id,
  pendingVersion: null,
  status: 'active',
);

final class _PreviewGateway extends _ImmediateCacheGateway {
  bool cleared = false;
  @override
  Future<PluginCacheUsage> usageForPlugin(String pluginId) async {
    if (cleared && pluginId == 'source.book') throw StateError('unavailable');
    final mb = switch (pluginId) {
      'source.manga' => cleared ? 0 : 8,
      'source.book' => 4,
      'source.audio' => 2,
      _ => 0,
    };
    return PluginCacheUsage(pluginId: pluginId, bytes: mb * 1024 * 1024);
  }

  @override
  Future<PluginCacheClearResult> clearPlugin(String pluginId) async {
    cleared = true;
    return PluginCacheClearResult(
      items: [
        PluginCacheClearItem(pluginId: pluginId, bytesBefore: 8 * 1024 * 1024, bytesRemaining: 0, status: PluginCacheClearStatus.cleared),
      ],
    );
  }
}

final class _ImmediateCacheGateway implements PluginCacheGateway {
  @override
  Future<PluginCacheClearResult> clearAll() => throw UnimplementedError();

  @override
  Future<PluginCacheClearResult> clearPlugin(String pluginId) => throw UnimplementedError();

  @override
  Future<List<PluginCacheUsage>> listUsage() async => const <PluginCacheUsage>[];

  @override
  Future<PluginCacheUsage> usageForPlugin(String pluginId) async => PluginCacheUsage(pluginId: pluginId, bytes: 0);
}

final class _CacheGateway implements PluginCacheGateway {
  final List<Completer<PluginCacheUsage>> _pending = <Completer<PluginCacheUsage>>[];
  int usageRequests = 0;

  @override
  Future<PluginCacheClearResult> clearAll() => Future.value(
    const PluginCacheClearResult(
      items: <PluginCacheClearItem>[
        PluginCacheClearItem(pluginId: 'org.mgread.fixture', bytesBefore: 1536, bytesRemaining: 0, status: PluginCacheClearStatus.cleared),
        PluginCacheClearItem(
          pluginId: 'org.mgread.fixture.second',
          bytesBefore: 2048,
          bytesRemaining: 0,
          status: PluginCacheClearStatus.cleared,
        ),
      ],
    ),
  );

  @override
  Future<PluginCacheClearResult> clearPlugin(String pluginId) => throw UnimplementedError();

  @override
  Future<List<PluginCacheUsage>> listUsage() async {
    return const <PluginCacheUsage>[];
  }

  @override
  Future<PluginCacheUsage> usageForPlugin(String pluginId) {
    usageRequests++;
    final completer = Completer<PluginCacheUsage>();
    _pending.add(completer);
    return completer.future;
  }

  void completeNext(PluginCacheUsage usage) {
    _pending.removeAt(0).complete(usage);
  }
}
