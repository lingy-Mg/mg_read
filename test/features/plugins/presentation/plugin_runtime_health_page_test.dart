import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_health_page.dart';

void main() {
  testWidgets('phone shows source status and actionable guidance before engine details', (tester) async {
    await (FontLoader(
      'packages/novel_reader_ui/MiSans',
    )..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'))).load();
    await (FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pluginRuntimeStatusProvider.overrideWith((ref) async => _statusFixture)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(),
          home: PluginRuntimeHealthPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试数据源').hitTestable(), findsOneWidget);
    expect(find.text('进程占用 RSS'), findsNothing);
    expect(find.textContaining('自检'), findsNothing);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/runtime_health_dark.png'));
  });

  testWidgets('Bun health reports the real engine version rather than the Node compatibility version', (tester) async {
    final base = _statusFixture;
    final bun = PluginRuntimeStatus(
      arch: base.arch,
      isHealthy: true,
      memory: base.memory,
      nodeVersion: '26.3.0',
      platform: base.platform,
      plugins: base.plugins,
      runtimeVersion: base.runtimeVersion,
      runtimeKind: 'desktop-bun',
      bunVersion: '1.4.4',
      uptime: base.uptime,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pluginRuntimeStatusProvider.overrideWith((ref) async => bun)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeHealthPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openTechnicalDetails(tester);
    expect(find.text('Bun Runtime'), findsOneWidget);
    expect(find.text('1.4.4'), findsOneWidget);
    expect(find.text('26.3.0'), findsNothing);
    expect(find.text('JS 堆已用 / 总量'), findsOneWidget);
    expect(find.text('V8 堆已用 / 总量'), findsNothing);
  });

  testWidgets('TV can traverse diagnostics down to the final source on a short screen', (tester) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pluginRuntimeStatusProvider.overrideWith((ref) async => _statusFixture)],
        child: MaterialApp(
          theme: appTvTheme(AppTheme.light()),
          builder: (_, child) => TvModeScope(enabled: true, onChanged: (_) {}, child: child!),
          home: PluginRuntimeHealthPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv-source-section-plugins')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(find.text('测试数据源').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('renders Node health, memory and plugin sections', (WidgetTester tester) async {
    var checks = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pluginRuntimeStatusProvider.overrideWith((Ref ref) async => _statusFixture)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeHealthPage(onBackRequested: () {}, onSourceVerificationRequested: () => checks++),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('运行状态'), findsOneWidget);
    expect(find.text('数据源引擎运行正常'), findsOneWidget);
    if (Platform.isWindows || Platform.isMacOS) {
      await tester.tap(find.text('数据源自检'));
      expect(checks, 1);
    } else {
      expect(find.textContaining('自检'), findsNothing);
    }
    await _openTechnicalDetails(tester);
    expect(find.text('运行正常'), findsOneWidget);
    expect(find.text('Node.js'), findsOneWidget);
    expect(find.text('26.10.0'), findsOneWidget);
    expect(find.byKey(const Key('runtime-health-memory-card')), findsOneWidget);
    expect(find.text('进程占用 RSS'), findsOneWidget);
    expect(find.text('数据源状态'), findsOneWidget);
    expect(find.text('2/2 已启用'), findsOneWidget);
    expect(find.text('演示数据源'), findsOneWidget);
    expect(find.text('测试数据源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('can refresh the Runtime snapshot', (WidgetTester tester) async {
    var calls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginRuntimeStatusProvider.overrideWith((Ref ref) async {
            calls += 1;
            return _statusFixture;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeHealthPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);

    await tester.tap(find.byKey(const Key('runtime-health-refresh')));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('renders both engine health cards in a hybrid App', (WidgetTester tester) async {
    final hybrid = PluginRuntimeStatus(
      arch: _statusFixture.arch,
      isHealthy: _statusFixture.isHealthy,
      memory: _statusFixture.memory,
      nodeVersion: _statusFixture.nodeVersion,
      platform: _statusFixture.platform,
      plugins: _statusFixture.plugins,
      runtimeVersion: _statusFixture.runtimeVersion,
      runtimeKind: _statusFixture.runtimeKind,
      uptime: _statusFixture.uptime,
      nativeStatus: const PluginRuntimeStatus(
        arch: 'x64',
        isHealthy: true,
        memory: PluginRuntimeMemory(arrayBuffers: 0, external: 0, heapTotal: 0, heapUsed: 0, rss: 8 * 1024 * 1024),
        nodeVersion: '',
        platform: 'windows',
        plugins: <PluginRuntimePlugin>[],
        runtimeVersion: '0.1.0',
        runtimeKind: 'native-rust',
        uptime: Duration(seconds: 12),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [pluginRuntimeStatusProvider.overrideWith((Ref ref) async => hybrid)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeHealthPage(onBackRequested: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _openTechnicalDetails(tester);
    expect(find.byKey(const Key('runtime-health-summary-card')), findsOneWidget);
    expect(find.byKey(const Key('runtime-health-native-summary-card')), findsOneWidget);
    expect(find.byKey(const Key('runtime-health-memory-card')), findsOneWidget);
    expect(find.text('Rust 原生数据源引擎'), findsOneWidget);
    await tester.drag(find.byKey(const Key('runtime-health-content')), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('runtime-health-native-memory-card')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _openTechnicalDetails(WidgetTester tester) async {
  final details = find.text('技术信息');
  await tester.ensureVisible(details);
  await tester.pumpAndSettle();
  await tester.tap(details);
  await tester.pumpAndSettle();
}

const PluginRuntimeStatus _statusFixture = PluginRuntimeStatus(
  arch: 'x64',
  isHealthy: true,
  memory: PluginRuntimeMemory(
    arrayBuffers: 1024,
    external: 2 * 1024 * 1024,
    heapTotal: 16 * 1024 * 1024,
    heapUsed: 8 * 1024 * 1024,
    rss: 64 * 1024 * 1024,
  ),
  nodeVersion: '26.10.0',
  platform: 'win32',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: <String>['novel'],
      displayName: '演示数据源',
      enabled: true,
      id: 'org.example.demo',
      name: 'demo',
      pendingVersion: null,
      status: 'active',
    ),
    PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: <String>['novel'],
      displayName: '测试数据源',
      enabled: true,
      id: 'org.example.test',
      name: 'test',
      pendingVersion: null,
      status: 'active',
    ),
  ],
  runtimeVersion: '0.2.0-standard.2',
  runtimeKind: 'desktop-node',
  uptime: Duration(minutes: 3, seconds: 12),
);
