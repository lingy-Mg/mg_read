import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/app/bootstrap.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';
import 'package:mg_read/features/library/presentation/widgets/tv_library_shell.dart';
import 'package:mg_read/app/mg_read_app.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/persistence/persistence.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';

import '../core/diagnostics/diagnostics_testkit.dart';
import 'mg_read_app_test_support.dart';
import '../core/settings/settings_testkit.dart';

void main() {
  test('bootstrap calls runApp exactly once', () async {
    final settings = AppSettingsManager(store: FakeSettingsStore(), registry: settingsTestRegistry);
    addTearDown(settings.close);
    var calls = 0;
    await bootstrapMgReadApp(
      settingsManager: settings,
      diagnosticsServiceFactory: null,
      contentLibraryFactory: null,
      appRunner: (_) => calls += 1,
      child: const SizedBox.shrink(),
    );
    expect(calls, 1);
  });

  test('late callbacks cannot reopen resources or park a frame waiter after close', () async {
    var opens = 0;
    final startup = AppStartupController(
      diagnostics: DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      ),
      openResources: () async {
        opens++;
        return const AppStartupResources();
      },
      diagnosticsServiceLoader: () async {
        opens++;
        return null;
      },
    );
    await startup.close();
    await startup.start();
    await startup.ensureDiagnosticsReady();
    expect(opens, 0);
    await startup.retry();
    startup.signalLibraryTerminalFrame();
    expect(startup.hasLibraryTerminalFrame, isFalse);
    await startup.waitForLibraryTerminalFrame().timeout(const Duration(seconds: 1));
    await expectLater(startup.contentLibrary, throwsStateError);
    expect(opens, 0);
  });

  test('late warmup does not run retention on the closed diagnostics store', () async {
    final root = await Directory.systemTemp.createTemp('mgread-late-maintenance-');
    addTearDown(() => root.delete(recursive: true));
    final service = await AppDiagnosticsService.open(dataRoot: root, deferStartupMaintenance: true);
    final startup = AppStartupController(
      diagnostics: service.manager,
      openResources: () async => const AppStartupResources(),
      diagnosticsServiceLoader: () async => service,
    );
    expect(await startup.ensureDiagnosticsReady(), same(service));
    await startup.close();
    expect(await startup.runDeferredDiagnosticsMaintenance(), 'skipped');
  });

  test('startup retries are coalesced and failure is safe', () async {
    var calls = 0;
    final controller = AppStartupController(
      diagnostics: DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      ),
      openResources: () async {
        calls += 1;
        if (calls == 1) {
          throw StateError('private path must not escape');
        }
        return const AppStartupResources();
      },
    );
    addTearDown(controller.close);

    await Future.wait(<Future<void>>[controller.start(), controller.start()]);
    expect(calls, 1);
    expect(controller.state.status, AppStartupStatus.retryableFailure);
    expect(controller.state.errorCode, isNot(contains('private')));

    await Future.wait(<Future<void>>[controller.retry(), controller.retry()]);
    expect(calls, 2);
    expect(controller.state.status, AppStartupStatus.ready);
    controller.signalLibraryTerminalFrame();
    await controller.retry();
    await controller.waitForLibraryTerminalFrame().timeout(const Duration(seconds: 1));
    expect(calls, 2, reason: 'A stale retry must not replace live resources.');
  });

  testWidgets('delayed startup exposes one loading animation', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final gate = Completer<void>();
    late AppStartupController startup;
    startup = AppStartupController(
      ownsLoadingAnimation: true,
      diagnostics: DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      ),
      openResources: () async {
        await gate.future;
        return const AppStartupResources();
      },
    );
    addTearDown(() async {
      if (!gate.isCompleted) gate.complete();
      await startup.close();
    });
    final boot = startup.start();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginRuntimeFacadeProvider.overrideWith(testPluginRuntimeFacade),
          appSettingsProvider.overrideWithValue(settings),
          appStartupControllerProvider.overrideWithValue(startup),
          pluginRuntimeGatewayProvider.overrideWithValue(const TestReadyPluginRuntimeGateway()),
        ],
        child: const MgReadApp(),
      ),
    );
    // The first shell frame is static. The gate can arm its one animation
    // only after that frame if startup is still blocked.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    gate.complete();
    await boot;
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('ready before first pump does not render startup animation', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final startup = AppStartupController(
      ownsLoadingAnimation: true,
      diagnostics: DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      ),
      openResources: () async => const AppStartupResources(),
    );
    addTearDown(startup.close);
    await startup.start();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginRuntimeFacadeProvider.overrideWith(testPluginRuntimeFacade),
          appSettingsProvider.overrideWithValue(settings),
          appStartupControllerProvider.overrideWithValue(startup),
          pluginRuntimeGatewayProvider.overrideWithValue(const TestReadyPluginRuntimeGateway()),
        ],
        child: const MgReadApp(),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  test('a real library keeps the gate locked until its terminal frame', () async {
    final root = await Directory.systemTemp.createTemp('mg-read-startup-library-');
    addTearDown(() => root.delete(recursive: true));
    final persistence = await AppPersistence.open(dataRoot: root, registry: RecordDocumentRegistry(contentLibraryRecordDocumentCodecs));
    final library = ContentLibrary.fromPersistence(persistence);
    final startup = AppStartupController(
      ownsLoadingAnimation: true,
      diagnostics: DiagnosticsManager(
        sink: const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      ),
      openResources: () async => AppStartupResources(contentLibrary: library, persistence: persistence),
    );
    addTearDown(startup.close);

    await startup.start();
    expect(startup.requiresLibraryFrame, isTrue);
    expect(startup.isInteractive, isFalse);
    startup.signalLibraryTerminalFrame(resultState: 'empty');
    expect(startup.hasLibraryTerminalFrame, isTrue);
    expect(startup.isInteractive, isTrue);
  });

  group('real SQLite TV startup', () {
    late Directory root;
    late AppPersistence persistence;
    late AppSettingsManager settings;
    late AppStartupController startup;

    // Open and close background SQLite outside the widget test's FakeAsync
    // zone; native I/O and stream cleanup must continue in real time.
    setUp(() async {
      settings = await createTestAppSettings();
      await settings.set(AppSettingKeys.tvMode, true);
      root = await Directory.systemTemp.createTemp('mgread-tv-cold-start-');
      persistence = await AppPersistence.open(dataRoot: root, registry: RecordDocumentRegistry(contentLibraryRecordDocumentCodecs));
      final library = ContentLibrary.fromPersistence(persistence);
      startup = AppStartupController(
        ownsLoadingAnimation: true,
        diagnostics: DiagnosticsManager(
          sink: const NoopDiagnosticEventSink(),
          registry: AppDiagnosticEvents.registry,
          source: DiagnosticSource.app,
        ),
        openResources: () async => AppStartupResources(contentLibrary: library, persistence: persistence),
      );
      await startup.start();
    });
    tearDown(() async {
      await startup.close().timeout(const Duration(seconds: 10));
      await settings.close();
      await root.delete(recursive: true);
    });

    testWidgets('opens the empty shelf and removes the mask', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = testMgReadApp(settings, startupController: startup) as ProviderScope;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [...app.overrides, libraryOverviewLoaderProvider.overrideWithValue(DeferredLibraryOverviewLoader(startup))],
          child: app.child,
        ),
      );
      for (var turn = 0; turn < 100 && !startup.isInteractive; turn++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // A terminal post-frame callback schedules the gate's next rebuild.
      await tester.pump();
      expect(startup.isInteractive, isTrue);
      expect(find.byKey(const Key('app-startup-mask')), findsNothing);
      expect(find.byType(TvLibraryShell), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, timeout: const Timeout(Duration(minutes: 1)));
  });

  test('Runtime startup phases retain count, duration and catalog state', () async {
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final startup = AppStartupController(diagnostics: diagnostics.manager, openResources: () async => const AppStartupResources());
    addTearDown(startup.close);

    startup.recordStage(
      'runtimeInstalledSnapshot',
      resultState: 'complete',
      phaseDurationMicros: 12345,
      itemCount: 66,
      catalogState: 'hit',
    );

    final event = diagnostics.sink.events.single;
    expect((event.attributes.values['phaseDurationMicros'] as DiagnosticInt64Value).decimal, '12345');
    expect((event.attributes.values['itemCount'] as DiagnosticInt64Value).decimal, '66');
    expect((event.attributes.values['catalogState'] as DiagnosticStringValue).value, 'hit');
  });

  testWidgets('Runtime warmup completes before deferred maintenance', (tester) async {
    final settings = await createTestAppSettings();
    addTearDown(settings.close);
    final diagnostics = DiagnosticsTestkit();
    addTearDown(diagnostics.dispose);
    final startup = AppStartupController(diagnostics: diagnostics.manager, openResources: () async => const AppStartupResources());
    addTearDown(startup.close);
    await startup.start();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pluginRuntimeFacadeProvider.overrideWith(testPluginRuntimeFacade),
          appSettingsProvider.overrideWithValue(settings),
          appStartupControllerProvider.overrideWithValue(startup),
          diagnosticsManagerProvider.overrideWithValue(diagnostics.manager),
          pluginRuntimeGatewayProvider.overrideWithValue(const TestReadyPluginRuntimeGateway()),
          pluginRuntimeConnectionProvider.overrideWith(
            (ref) async => PluginRuntimeConnection(isHealthy: true, nodeVersion: 'test', runtimeVersion: 'test', plugins: const []),
          ),
        ],
        child: const MgReadApp(),
      ),
    );
    // Background warmup starts only after the now-uncovered route is painted.
    await tester.pumpAndSettle();

    final stages = diagnostics.sink.events
        .where((event) => event.eventName == 'app.startup.stage')
        .map((event) => event.attributes.values['stage'])
        .whereType<DiagnosticStringValue>()
        .map((value) => value.value)
        .toList(growable: false);
    expect(stages, containsAllInOrder(<String>['libraryFirstUsableFrame', 'runtimeReady', 'maintenanceComplete']));
  });
}
