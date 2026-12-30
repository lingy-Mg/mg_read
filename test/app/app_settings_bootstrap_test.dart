/// 应用启动组合测试。
///
/// 职责：
/// - 验证共享持久化、设置和诊断注入边界。
/// - 验证慢速首次初始化不会阻止启动界面先挂载。
///
/// 注意：
/// - 测试只替换组合依赖，不启动真实 Runtime 或平台窗口。
///
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/app/app_settings_lifecycle.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/app/bootstrap.dart';
import 'package:mg_read/app/mg_read_app.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/persistence/persistence.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_gateway.dart';
import 'package:mg_read/features/lan_sync/data/deferred_lan_sync_gateway.dart';
import 'package:mg_read/features/diagnostics/application/diagnostics_activation.dart';
import 'package:mg_read/features/diagnostics/application/diagnostics_viewer_gateway.dart';

import '../core/diagnostics/diagnostics_testkit.dart';
import '../core/settings/settings_testkit.dart';
import 'mg_read_app_test_support.dart';

void main() {
  test('default composition opens one shared app persistence', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-bootstrap-shared-persistence-');
    addTearDown(() => root.delete(recursive: true));
    var openCalls = 0;
    Widget? mounted;

    await bootstrapMgReadApp(
      diagnosticsServiceFactory: null,
      dataRootResolver: () async => root,
      appPersistenceFactory: (dataRoot, diagnostics) {
        openCalls += 1;
        return AppPersistence.open(
          dataRoot: dataRoot,
          registry: RecordDocumentRegistry(<RecordDocumentCodec>[
            ...contentLibraryRecordDocumentCodecs,
            ...settingsRecordDocumentCodecs(AppSettingKeys.registry, scopeKind: 'app'),
          ]),
          diagnostics: diagnostics,
        );
      },
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const SizedBox.shrink(),
    );

    expect(openCalls, 1);
    final scope = mounted! as ProviderScope;
    final host = scope.child as AppSettingsLifecycleHost;
    final container = ProviderContainer(overrides: scope.overrides);
    addTearDown(container.dispose);
    expect(container.read(lanSyncGatewayProvider), isA<DeferredLanSyncGateway>());
    expect(host.manager.state, SettingsState.ready);

    await host.manager.close();
    await host.closeContentLibrary?.call();
    host.disposeDiagnosticsBoundary?.call();
    host.disposeFatalErrorReporter?.call();
    await host.closeDiagnostics?.call();
  });

  test('TV device default is applied once and explicit ordinary mode is preserved', () async {
    final store = FakeSettingsStore();
    Widget? mounted;
    Future<void> closeMounted() async {
      final host = (mounted! as ProviderScope).child as AppSettingsLifecycleHost;
      await host.manager.close();
      host.disposeDiagnosticsBoundary?.call();
      host.disposeFatalErrorReporter?.call();
      await host.closeContentLibrary?.call();
    }

    final first = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    await bootstrapMgReadApp(
      settingsManager: first,
      diagnosticsServiceFactory: null,
      contentLibraryFactory: null,
      televisionDetector: () async => true,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const SizedBox.shrink(),
    );
    expect(first.get(AppSettingKeys.tvMode), isTrue);
    expect(first.isExplicitlySet(AppSettingKeys.tvMode), isTrue);
    await first.set(AppSettingKeys.tvMode, false);
    await first.flush();
    final saved = Map<String, SettingsDocument>.of(store.documents);
    await closeMounted();
    final second = AppSettingsManager(store: FakeSettingsStore()..documents.addAll(saved), registry: AppSettingKeys.registry);
    await bootstrapMgReadApp(
      settingsManager: second,
      diagnosticsServiceFactory: null,
      contentLibraryFactory: null,
      televisionDetector: () async => true,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const SizedBox.shrink(),
    );
    expect(second.get(AppSettingKeys.tvMode), isFalse);
    await closeMounted();
  });

  test('default diagnostics stays absent until explicit current-run activation', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-bootstrap-default-diagnostics-');
    addTearDown(() => root.delete(recursive: true));
    final manager = AppSettingsManager(store: FakeSettingsStore(), registry: AppSettingKeys.registry);
    Widget? mounted;

    await bootstrapMgReadApp(
      settingsManager: manager,
      contentLibraryFactory: null,
      appPersistenceFactory: null,
      dataRootResolver: () async => root,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const SizedBox.shrink(),
    );

    final scope = mounted! as ProviderScope;
    final container = ProviderContainer(overrides: scope.overrides);
    addTearDown(container.dispose);
    final startup = container.read(appStartupControllerProvider);
    expect(startup.state.status, AppStartupStatus.ready);
    final diagnosticsRoot = Directory('${root.path}${Platform.pathSeparator}diagnostics');
    expect(await diagnosticsRoot.exists(), isFalse);

    final live = container.read(diagnosticsLiveBufferProvider)!;
    final appDiagnostics = container.read(diagnosticsManagerProvider);
    final viewer = container.read(diagnosticsViewerGatewayProvider);
    final capture = await viewer.startCapture(mode: DiagnosticsDetailMode.memoryOnly, source: DiagnosticsViewerSource.app);
    appDiagnostics.emit(
      AppDiagnosticEvents.routeChanged,
      attributes: () => DiagnosticObjectValue({
        'fromRoute': DiagnosticValue.nullValue,
        'toRoute': DiagnosticValue.string('profile'),
        'navigationType': DiagnosticValue.string('test'),
      }),
    );
    appDiagnostics.emit(
      AppDiagnosticEvents.unhandledError,
      attributes: () =>
          DiagnosticObjectValue({'boundary': DiagnosticValue.string('test'), 'errorCode': DiagnosticValue.string('memory_only')}),
    );
    await appDiagnostics.flush();
    expect(live.eventCount, greaterThanOrEqualTo(2));
    expect(await diagnosticsRoot.exists(), isFalse);
    await viewer.stopCapture(capture);
    expect(live.snapshot().every((event) => event.severity.index >= DiagnosticSeverity.warn.index), isTrue);

    final activation = container.read(diagnosticsActivationProvider)!;
    expect(activation.enabledForCurrentRun, isFalse);
    expect(await activation.enableForCurrentRun(), isTrue);
    expect(activation.enabledForCurrentRun, isTrue);
    expect(manager.get(AppSettingKeys.diagnosticsEnabled), isTrue);
    expect(await diagnosticsRoot.exists(), isTrue);
    expect(await startup.ensureDiagnosticsReady(), isNotNull);
    await activation.disableForCurrentRun();
    expect(manager.get(AppSettingKeys.diagnosticsEnabled), isFalse);
    expect(activation.enabledForCurrentRun, isFalse);
    final diagnostics = container.read(diagnosticsManagerProvider);
    final archive = container.read(diagnosticsLogArchiveProvider)!;
    final files = await archive.listLogFiles();
    final before = (await archive.listLogEvents(files.single.fileId)).items.length;
    diagnostics.emit(
      AppDiagnosticEvents.unhandledError,
      attributes: () =>
          DiagnosticObjectValue({'boundary': DiagnosticValue.string('test'), 'errorCode': DiagnosticValue.string('after_stop')}),
    );
    await diagnostics.flush();
    expect((await archive.listLogEvents(files.single.fileId)).items.length, before);
    expect(container.read(diagnosticsLiveBufferProvider)!.snapshot().last.severity, DiagnosticSeverity.error);
    expect(await activation.enableForCurrentRun(), isTrue);
    diagnostics.emit(
      AppDiagnosticEvents.unhandledError,
      attributes: () =>
          DiagnosticObjectValue({'boundary': DiagnosticValue.string('test'), 'errorCode': DiagnosticValue.string('after_resume')}),
    );
    await diagnostics.flush();
    expect((await archive.listLogEvents(files.single.fileId)).items.length, before + 1);

    final host = scope.child as AppSettingsLifecycleHost;
    await host.manager.close();
    await host.closeContentLibrary?.call();
    host.disposeDiagnosticsBoundary?.call();
    host.disposeFatalErrorReporter?.call();
  });

  test('persisted diagnostics opt-in starts exactly one current-run log', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-bootstrap-persisted-diagnostics-');
    addTearDown(() => root.delete(recursive: true));
    final store = FakeSettingsStore();
    store.documents[AppSettingKeys.diagnosticsDocument.kind] = SettingsDocument(
      id: AppSettingKeys.diagnosticsDocument.id,
      kind: AppSettingKeys.diagnosticsDocument.kind,
      values: <String, Object?>{AppSettingKeys.diagnosticsEnabled.id: true},
    );
    final manager = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    Widget? mounted;

    await bootstrapMgReadApp(
      settingsManager: manager,
      contentLibraryFactory: null,
      appPersistenceFactory: null,
      dataRootResolver: () async => root,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const SizedBox.shrink(),
    );

    final scope = mounted! as ProviderScope;
    final container = ProviderContainer(overrides: scope.overrides);
    addTearDown(container.dispose);
    final activation = container.read(diagnosticsActivationProvider)!;
    expect(activation.enabledForCurrentRun, isTrue);
    final events = Directory('${root.path}${Platform.pathSeparator}diagnostics${Platform.pathSeparator}events');
    expect(await events.list().where((entity) => entity is File).length, 1);

    final host = scope.child as AppSettingsLifecycleHost;
    await host.manager.close();
    await host.closeContentLibrary?.call();
    host.disposeDiagnosticsBoundary?.call();
    host.disposeFatalErrorReporter?.call();
  });

  testWidgets('bootstrap mounts a startup surface before settings initialization completes', (WidgetTester tester) async {
    final store = FakeSettingsStore()..loadGate = Completer<void>();
    final manager = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    Widget? mounted;
    final boot = bootstrapMgReadApp(
      settingsManager: manager,
      diagnosticsServiceFactory: null,
      contentLibraryFactory: null,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const MgReadApp(),
    );

    await tester.pump();
    expect(manager.state, SettingsState.loading);
    expect(mounted, isNotNull);
    await tester.pumpWidget(mounted!);
    expect(find.byKey(const Key('app-startup-mask')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    store.loadGate!.complete();
    await boot;
    expect(manager.state, SettingsState.ready);
    expect(mounted, isNotNull);

    await tester.pumpWidget(mounted!);
    expect(find.text('启动失败'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await manager.close();
  });

  testWidgets('bootstrap still exposes an explicit failed state', (WidgetTester tester) async {
    final store = FakeSettingsStore()..failLoads = true;
    final manager = AppSettingsManager(store: store, registry: AppSettingKeys.registry);
    Widget? mounted;

    await bootstrapMgReadApp(
      settingsManager: manager,
      diagnosticsServiceFactory: null,
      contentLibraryFactory: null,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: const MgReadApp(),
    );

    expect(manager.state, SettingsState.failed);
    await tester.pumpWidget(mounted!);
    expect(find.text('启动失败'), findsOneWidget);
    expect(find.text('暂时无法读取应用设置'), findsOneWidget);
    expect(find.textContaining('诊断代码：'), findsOneWidget);
    expect(find.byKey(const Key('startup-retry')), findsOneWidget);
    expect(find.byKey(const Key('startup-diagnostics')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await manager.close();
  });

  testWidgets('paused lifecycle forces pending settings to flush', (WidgetTester tester) async {
    final store = FakeSettingsStore();
    final manager = AppSettingsManager(
      store: store,
      registry: settingsTestRegistry,
      policy: const SettingsPersistencePolicy(debounce: Duration(hours: 1)),
    );
    await manager.initialize();
    await manager.set(themeKey, 'dark');

    await tester.pumpWidget(AppSettingsLifecycleHost(manager: manager, child: const SizedBox.shrink()));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await waitUntil(() => store.writeCalls == 1);

    expect(manager.status.isPersisted, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await manager.close();
  });

  test('bootstrap emits its span and injects diagnostics manager', () async {
    final diagnostics = DiagnosticsTestkit();
    final manager = AppSettingsManager(store: FakeSettingsStore(), registry: settingsTestRegistry);
    Widget? mounted;

    await bootstrapMgReadApp(
      settingsManager: manager,
      diagnosticsManager: diagnostics.manager,
      diagnosticsServiceFactory: (_) async => throw StateError('factory must not run for an injected manager'),
      contentLibraryFactory: null,
      appRunner: (app) => mounted = isolateTestAppRuntime(app),
      child: Consumer(
        builder: (context, ref, child) {
          return Text('${identical(ref.watch(diagnosticsManagerProvider), diagnostics.manager)}', textDirection: TextDirection.ltr);
        },
      ),
    );

    final scope = mounted! as ProviderScope;
    final host = scope.child as AppSettingsLifecycleHost;
    final container = ProviderContainer(overrides: scope.overrides);
    expect(identical(container.read(diagnosticsManagerProvider), diagnostics.manager), isTrue);
    final bootstrapEvents = diagnostics.sink.events.where((event) => event.eventName.startsWith('app.bootstrap.'));
    expect(bootstrapEvents, hasLength(2));
    expect(bootstrapEvents.last.outcome, DiagnosticOutcome.success);

    container.dispose();
    host.disposeDiagnosticsBoundary?.call();
    host.disposeFatalErrorReporter?.call();
    await manager.close();
    await diagnostics.manager.close();
  });
}
