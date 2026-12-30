import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/network_proxy/application/flutter_network_proxy_manager.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_status_page.dart';
import 'package:mg_read/features/plugins/presentation/plugin_runtime_source_detail_page.dart';
import 'package:mg_read/features/profile/presentation/profile_page.dart';

import '../../../app/mg_read_app_test_support.dart';
import '../../../core/diagnostics/diagnostics_testkit.dart';

void main() {
  test('system proxy replacement and removal reconfigure the cached Runtime connection', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final routes = StreamController<Map<String, String>>();
    addTearDown(routes.close);
    final gateway = _FakePluginRuntimeGateway(_connected);
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
        systemProxyEnvironmentProvider.overrideWith((ref) => routes.stream),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(pluginRuntimeConnectionProvider, (_, _) {}, fireImmediately: true);
    addTearDown(subscription.close);
    await container.read(pluginRuntimeConnectionProvider.future);
    for (final endpoint in ['http://127.90.34.61:42695', 'http://127.128.122.21:39373', null]) {
      final next = Completer<void>();
      final listener = container.listen(pluginRuntimeConnectionProvider, (_, state) {
        if (!state.isLoading && state.hasValue && !next.isCompleted) next.complete();
      });
      routes.add({'HTTPS_PROXY': ?endpoint});
      await next.future.timeout(const Duration(seconds: 5));
      listener.close();
    }
    expect(gateway.calls, 4);
  });

  test('application port projects success with exactly one span terminal', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _FakePluginRuntimeGateway(_connected);
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);
    final subscription = container.listen(pluginRuntimeConnectionProvider, (_, _) {}, fireImmediately: true);
    addTearDown(subscription.close);

    final result = await container.read(pluginRuntimeConnectionProvider.future);

    expect(result.runtimeVersion, '0.2.0-standard.2');
    expect(result.plugins.single.id, 'org.example.fixture');
    expect(gateway.calls, 1);
    expect(
      diagnostics.sink.events.where((event) => event.eventName.startsWith('runtime.facade.call.')).map((event) => event.eventName),
      <String>['runtime.facade.call.start', 'runtime.facade.call.complete'],
    );
  });

  test('application port normalizes failure and records one error terminal', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(_FailingPluginRuntimeGateway()),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);
    final terminal = Completer<AsyncValue<PluginRuntimeConnection>>();
    final subscription = container.listen(pluginRuntimeConnectionProvider, (_, next) {
      if (next.hasError && !terminal.isCompleted) terminal.complete(next);
    }, fireImmediately: true);
    addTearDown(subscription.close);

    final state = await terminal.future;
    expect(state.error, isA<AppError>().having((error) => error.code, 'code', AppErrorCode.runtimeUnavailable));
    expect(
      diagnostics.sink.events.where((event) => event.eventName.startsWith('runtime.facade.call.')).map((event) => event.eventName),
      <String>['runtime.facade.call.start', 'runtime.facade.call.error'],
    );
  });

  test('Runtime startup detail is retained with its stable code', () {
    const detail = 'Bearer RUNTIME-SECRET-CANARY';
    final error = normalizePluginRuntimeError(const PluginRuntimeException('runtime_node_executable_missing', detail));

    expect(error.code, AppErrorCode.runtimeStartFailed);
    expect(error.detail, detail);
  });

  test('invalid Runtime launch options map to a safe actionable startup detail', () {
    final error = normalizePluginRuntimeError(const PluginRuntimeException('runtime_invalid_launch_options', 'Runtime 启动参数无效或与当前应用版本不兼容。'));

    expect(error.code, AppErrorCode.runtimeStartFailed);
    expect(error.detail, 'Runtime 启动参数无效或与当前应用版本不兼容。');
    expect(error.toString(), isNot(contains('RUNTIME-SECRET')));
  });

  test('plugin response failures retain reviewed validation detail and location', () {
    const detail = 'The plugin returned an invalid response. Response validation failed at the inline payload budget.';
    final error = normalizePluginRuntimeError(
      const PluginRuntimeException('plugin_invalid_response', detail),
      location: 'source.discover.v1 / runtime.response.validation',
    );

    expect(error.code, AppErrorCode.invalidFormat);
    expect(error.detail, detail);
    expect(error.location, 'source.discover.v1 / runtime.response.validation');
    expect(error.toString(), contains(detail));
  });

  test('existing development package output uses the stable conflict UI code', () {
    final error = normalizePluginRuntimeError(const PluginRuntimeException('file_already_exists', 'The selected path must not escape.'));

    expect(error.code, AppErrorCode.conflict);
    expect(error.toString(), contains('selected path'));
  });

  test('plugin execution failures remain non-fatal and safely classified', () {
    final error = normalizePluginRuntimeError(
      const PluginRuntimeException('plugin_execution_failed', 'Plugin source exception details must not escape.'),
    );

    expect(error.code, AppErrorCode.pluginExecutionFailed);
    expect(error.retryable, isFalse);
    expect(error.category, AppErrorCategory.unknownSafe);
    expect(error.toString(), contains('exception details'));
  });

  test('source enable action persists then refreshes the Runtime projection', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _MutablePluginRuntimeGateway();
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);

    await container.read(pluginRuntimeConnectionProvider.future);
    await container.read(pluginRuntimeSourceActionProvider.notifier).setEnabled(pluginId: 'org.example.mutable', enabled: false);

    final result = await container.read(pluginRuntimeConnectionProvider.future);
    expect(gateway.setEnabledCalls, 1);
    expect(result.plugins.single.enabled, isFalse);
    expect(container.read(pluginRuntimeCatalogChangeProvider).pluginIds, <String>{'org.example.mutable'});
    expect(
      diagnostics.sink.events.where((event) => event.eventName.startsWith('runtime.facade.call.')).map((event) => event.eventName),
      containsAllInOrder(<String>['runtime.facade.call.start', 'runtime.facade.call.complete']),
    );
  });

  test('local import publishes the shared catalog refresh generation', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _MutablePluginRuntimeGateway();
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(pluginRuntimeCatalogChangeProvider).revision, 0);
    expect(await container.read(pluginRuntimeSourceImportProvider.notifier).importLocalPlugin(), isTrue);

    final change = container.read(pluginRuntimeCatalogChangeProvider);
    expect(change.revision, 1);
    expect(change.pluginIds, isNull);
  });

  test('source removal is immediate through the Runtime application port', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _MutablePluginRuntimeGateway();
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);

    await container.read(pluginRuntimeSourceActionProvider.notifier).uninstall(pluginId: 'org.example.mutable');

    expect(gateway.uninstalledPluginIds, <String>['org.example.mutable']);
    expect(gateway.inspectCalls, 1);
    final change = container.read(pluginRuntimeCatalogChangeProvider);
    expect(change.revision, 1);
    expect(change.pluginIds, isNull);
    expect(
      diagnostics.sink.events.where((event) => event.eventName.startsWith('runtime.facade.call.')).map((event) => event.eventName),
      contains('runtime.facade.call.complete'),
    );
  });

  test('all local source removal uses one Runtime action and refreshes the projection', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _MutablePluginRuntimeGateway();
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);

    await container.read(pluginRuntimeSourceActionProvider.notifier).uninstallAll();

    expect(gateway.uninstallAllCalls, 1);
    final change = container.read(pluginRuntimeCatalogChangeProvider);
    expect(change.revision, 1);
    expect(change.pluginIds, isNull);
    expect(
      diagnostics.sink.events.where((event) => event.eventName.startsWith('runtime.facade.call.')).map((event) => event.eventName),
      contains('runtime.facade.call.complete'),
    );
  });

  test('all local source removal projects the current Runtime deletion progress', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _MutablePluginRuntimeGateway();
    final completion = Completer<void>();
    gateway.uninstallAllCompletion = completion.future;
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);
    container.read(pluginRuntimeSourceRemovalProgressProvider);

    final removal = container.read(pluginRuntimeSourceActionProvider.notifier).uninstallAll(totalItems: 3);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(pluginRuntimeSourceActionProvider), contains('__all_installed_sources__'));
    expect(gateway.uninstallAllCalls, 0);
    expect(
      container.read(pluginRuntimeSourceRemovalProgressProvider),
      isA<PluginSourceRemovalProgress>()
          .having((state) => state.message, 'message', '正在准备清理本地数据源')
          .having((state) => state.totalItems, 'totalItems', 3),
    );

    gateway.emitInitializationProgress(
      RuntimeInitializationProgress.fromPlatform(
        completedBytes: 1,
        detail: '正在删除 测试数据源（1/3）',
        stage: 'plugin_uninstalling',
        totalBytes: 3,
      )!,
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(pluginRuntimeSourceRemovalProgressProvider),
      isA<PluginSourceRemovalProgress>()
          .having((state) => state.message, 'message', '正在删除 测试数据源（1/3）')
          .having((state) => state.completedItems, 'completedItems', 1)
          .having((state) => state.totalItems, 'totalItems', 3),
    );

    completion.complete();
    await removal;
    expect(container.read(pluginRuntimeSourceRemovalProgressProvider).isRemoving, isFalse);
  });

  test('development package action returns only a file name and records one terminal', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final gateway = _MutablePluginRuntimeGateway();
    final container = ProviderContainer(
      overrides: [
        diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
        pluginRuntimeGatewayProvider.overrideWithValue(gateway),
        configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
      ],
    );
    addTearDown(container.dispose);

    final result = await container.read(pluginRuntimeDevelopmentPackageProvider.notifier).package(pluginId: 'org.example.mutable');

    expect(result, 'org.example.mutable-1.0.0.mgplugin.js');
    expect(gateway.packagedPluginIds, <String>['org.example.mutable']);
    expect(
      diagnostics.sink.events.where((event) => event.eventName.startsWith('runtime.facade.call.')).map((event) => event.eventName),
      <String>['runtime.facade.call.start', 'runtime.facade.call.complete'],
    );
  });

  testWidgets('data-source page renders the Runtime source projection', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginRuntimeConnectionProvider.overrideWith((ref) async => _connected),
          pluginRuntimeGatewayProvider.overrideWithValue(_FakePluginRuntimeGateway(_connected)),
          configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeStatusPage(onBackRequested: () {}, onDestinationRequested: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('数据源管理'), findsOneWidget);
    expect(find.text('全部 1', findRichText: true), findsOneWidget);
    expect(find.text('已启用 1', findRichText: true), findsOneWidget);
    expect(find.text('示例插件'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('data-source-org.example.fixture')), findsOneWidget);
    expect(find.byKey(const Key('data-source-add')), findsOneWidget);
  });

  testWidgets('add data source imports through the Runtime application port', (WidgetTester tester) async {
    final gateway = _MutablePluginRuntimeGateway();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginRuntimeConnectionProvider.overrideWith((ref) async => _connected),
          pluginRuntimeGatewayProvider.overrideWithValue(gateway),
          configuredFlutterNetworkProxyManagerProvider.overrideWithValue(_testProxyManager()),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: PluginRuntimeStatusPage(onBackRequested: () {}, onDestinationRequested: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('data-source-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('data-source-add-node')));
    await tester.pumpAndSettle();

    expect(gateway.importLocalPluginCalls, 1);
    expect(find.text('数据源已添加。'), findsOneWidget);
  });

  testWidgets('source management opens the typed Runtime status route', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    await tester.pumpWidget(testMgReadApp(settings, runtimeGateway: _FakePluginRuntimeGateway(_connected), runtimeConnection: _connected));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-nav-profile')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
    final profileContent = find.byKey(const Key('profile-page-content'));
    await tester.scrollUntilVisible(
      find.byKey(const Key('profile-setting-data-storage')),
      220,
      scrollable: find.descendant(of: profileContent, matching: find.byType(Scrollable)),
    );
    await tester.tap(find.byKey(const Key('profile-setting-data-storage')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据源管理'));
    await tester.pumpAndSettle();

    expect(find.byType(PluginRuntimeStatusPage), findsOneWidget);
    expect(find.text('数据源管理'), findsOneWidget);
    expect(find.text('示例插件'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('data-source-org.example.fixture')));
    await tester.pumpAndSettle();
    expect(find.byType(PluginRuntimeSourceDetailPage), findsOneWidget);
    expect(find.text('数据源详情'), findsOneWidget);

    await tester.tap(find.byKey(const Key('data-source-detail-back')));
    await tester.pumpAndSettle();
    expect(find.byType(PluginRuntimeStatusPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('profile-detail-back')));
    await tester.pumpAndSettle();
    expect(find.text('数据与存储'), findsOneWidget);
    await tester.tap(find.byKey(const Key('secondary-placeholder-back')));
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);
  });

  testWidgets('app warms the shared plugin Runtime after its first frame', (WidgetTester tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final gateway = _FakePluginRuntimeGateway(_connected);
    final startup = AppStartupController(
      diagnostics: DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      ),
      openResources: () async => const AppStartupResources(),
    );
    await startup.start();
    addTearDown(startup.close);

    await tester.pumpWidget(
      testMgReadApp(
        settings,
        runtimeGateway: gateway,
        startupController: startup,
        runtimeConnectionLoader: (ref) async {
          ref.watch(pluginRuntimeCatalogChangeProvider);
          return ref.read(pluginRuntimeGatewayProvider).inspect();
        },
      ),
    );
    expect(startup.hasLibraryTerminalFrame, isFalse);
    expect(gateway.calls, 0);
    await tester.pumpAndSettle();

    expect(startup.hasLibraryTerminalFrame, isTrue);
    expect(gateway.calls, 1);
  });
}

FlutterNetworkProxyManager _testProxyManager() =>
    FlutterNetworkProxyManager(systemProxyEnvironmentLoader: () async => const <String, String>{});

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}

const _connected = PluginRuntimeConnection(
  isHealthy: true,
  nodeVersion: '26.10.0',
  runtimeVersion: '0.2.0-standard.2',
  plugins: <PluginRuntimePlugin>[
    PluginRuntimePlugin(
      activeVersion: '1.0.0',
      contentKinds: <String>['novel'],
      displayName: '示例插件',
      enabled: true,
      id: 'org.example.fixture',
      name: '示例插件',
      sourceUrl: 'https://example.org/',
      pendingVersion: null,
      status: 'active',
    ),
  ],
);

final class _FakePluginRuntimeGateway implements PluginRuntimeGateway {
  _FakePluginRuntimeGateway(this.result);

  final PluginRuntimeConnection result;
  int calls = 0;

  @override
  Stream<RuntimeInitializationProgress> get initialization => const Stream<RuntimeInitializationProgress>.empty();

  @override
  Future<PluginInstallationSize> inspectInstallationSize({required String pluginId, required PluginInstallationSizeScope scope}) async =>
      PluginInstallationSize(bytes: 0, fileCount: 0, pluginId: pluginId, scope: scope, version: 'test');

  @override
  Future<bool> importLocalPlugin() async => false;

  @override
  Future<String?> packageDevelopmentPlugin({required String pluginId}) async => null;

  @override
  Future<bool> selectDevelopmentDirectory() async => false;

  @override
  Future<PluginCodeDirectoryKind> openCodeDirectory({required String pluginId}) async => PluginCodeDirectoryKind.installed;

  @override
  Future<void> openRuntimePrivateDirectory() async {}

  @override
  Future<PluginRuntimeDebugHttp> setDebugHttpEnabled(bool enabled) async => const PluginRuntimeDebugHttp.disabled();

  @override
  Future<PluginRuntimeDebugHttp> inspectDebugHttp() async => const PluginRuntimeDebugHttp.disabled();

  @override
  Future<PluginRuntimeConnection> inspect() async {
    calls += 1;
    return result;
  }

  @override
  Future<void> setEnabled({required String pluginId, required bool enabled}) async {}

  @override
  Future<void> uninstall({required String pluginId}) async {}

  @override
  Future<void> uninstallAll() async {}

  @override
  Future<void> controlSourceWebView({
    required String pluginId,
    required String pluginName,
    required PluginWebViewDebugAction action,
  }) async {}
}

final class _FailingPluginRuntimeGateway implements PluginRuntimeGateway {
  @override
  Stream<RuntimeInitializationProgress> get initialization => const Stream<RuntimeInitializationProgress>.empty();

  @override
  Future<PluginInstallationSize> inspectInstallationSize({required String pluginId, required PluginInstallationSizeScope scope}) async =>
      PluginInstallationSize(bytes: 0, fileCount: 0, pluginId: pluginId, scope: scope, version: 'test');

  @override
  Future<bool> importLocalPlugin() {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<String?> packageDevelopmentPlugin({required String pluginId}) {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<bool> selectDevelopmentDirectory() {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<PluginCodeDirectoryKind> openCodeDirectory({required String pluginId}) {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<void> openRuntimePrivateDirectory() {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<PluginRuntimeDebugHttp> setDebugHttpEnabled(bool enabled) {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<PluginRuntimeDebugHttp> inspectDebugHttp() {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<PluginRuntimeConnection> inspect() async {
    await Future<void>.delayed(Duration.zero);
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<void> setEnabled({required String pluginId, required bool enabled}) {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<void> uninstall({required String pluginId}) {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<void> uninstallAll() {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }

  @override
  Future<void> controlSourceWebView({required String pluginId, required String pluginName, required PluginWebViewDebugAction action}) {
    throw AppError.fromCode(AppErrorCode.runtimeUnavailable);
  }
}

final class _MutablePluginRuntimeGateway implements PluginRuntimeGateway {
  PluginRuntimeConnection _connection = const PluginRuntimeConnection(
    isHealthy: true,
    nodeVersion: '26.10.0',
    runtimeVersion: 'test-runtime',
    plugins: <PluginRuntimePlugin>[
      PluginRuntimePlugin(
        activeVersion: '1.0.0',
        contentKinds: <String>['novel'],
        displayName: '可切换数据源',
        enabled: true,
        id: 'org.example.mutable',
        name: 'mutable',
        pendingVersion: null,
        status: 'active',
      ),
    ],
  );

  int setEnabledCalls = 0;
  int inspectCalls = 0;
  int importLocalPluginCalls = 0;
  final List<String> packagedPluginIds = <String>[];
  final List<String> uninstalledPluginIds = <String>[];
  int uninstallAllCalls = 0;
  Future<void>? uninstallAllCompletion;
  final StreamController<RuntimeInitializationProgress> _initializationController =
      StreamController<RuntimeInitializationProgress>.broadcast();

  @override
  Stream<RuntimeInitializationProgress> get initialization => _initializationController.stream;

  void emitInitializationProgress(RuntimeInitializationProgress progress) => _initializationController.add(progress);

  @override
  Future<PluginInstallationSize> inspectInstallationSize({required String pluginId, required PluginInstallationSizeScope scope}) async =>
      PluginInstallationSize(bytes: 0, fileCount: 0, pluginId: pluginId, scope: scope, version: 'test');

  @override
  Future<bool> importLocalPlugin() async {
    importLocalPluginCalls += 1;
    return true;
  }

  @override
  Future<String?> packageDevelopmentPlugin({required String pluginId}) async {
    packagedPluginIds.add(pluginId);
    return '$pluginId-1.0.0.mgplugin.js';
  }

  @override
  Future<bool> selectDevelopmentDirectory() async => false;

  @override
  Future<PluginCodeDirectoryKind> openCodeDirectory({required String pluginId}) async => PluginCodeDirectoryKind.installed;

  @override
  Future<void> openRuntimePrivateDirectory() async {}

  @override
  Future<PluginRuntimeDebugHttp> setDebugHttpEnabled(bool enabled) async => const PluginRuntimeDebugHttp.disabled();

  @override
  Future<PluginRuntimeDebugHttp> inspectDebugHttp() async => const PluginRuntimeDebugHttp.disabled();

  @override
  Future<PluginRuntimeConnection> inspect() async {
    inspectCalls += 1;
    return _connection;
  }

  @override
  Future<void> setEnabled({required String pluginId, required bool enabled}) async {
    setEnabledCalls += 1;
    final PluginRuntimePlugin plugin = _connection.plugins.single;
    _connection = PluginRuntimeConnection(
      isHealthy: _connection.isHealthy,
      nodeVersion: _connection.nodeVersion,
      runtimeVersion: _connection.runtimeVersion,
      plugins: <PluginRuntimePlugin>[
        PluginRuntimePlugin(
          activeVersion: plugin.activeVersion,
          contentKinds: plugin.contentKinds,
          displayName: plugin.displayName,
          enabled: enabled,
          id: plugin.id,
          name: plugin.name,
          pendingVersion: plugin.pendingVersion,
          status: enabled ? 'active' : 'disabled',
        ),
      ],
    );
  }

  @override
  Future<void> uninstall({required String pluginId}) async {
    uninstalledPluginIds.add(pluginId);
  }

  @override
  Future<void> uninstallAll() async {
    uninstallAllCalls += 1;
    await uninstallAllCompletion;
  }

  @override
  Future<void> controlSourceWebView({
    required String pluginId,
    required String pluginName,
    required PluginWebViewDebugAction action,
  }) async {}
}
