/// MgRead Flutter 启动组合根。
///
/// 职责：
/// - 在业务持久化或 Runtime 启动前挂载稳定的 ProviderScope 与真实应用壳。
/// - 在后台完成应用持久化、设置和诊断组合，并通过启动状态原地解锁。
///
/// 注意：
/// - Node Runtime 仍由根应用首帧后的独立预热流程启动。
/// - Android 在挂载应用前读取 Runtime 宿主选择；这里只读启动偏好，不启动 VM。
/// - 启动期资源失败必须关闭已打开的资源，不能让启动界面持有业务状态。
///
/// - 默认仅缓存近期警告和错误；文件写入须显式开启，关闭即时切断事件接收。
library;

import 'dart:async';

import 'package:mg_read/features/local_import/application/local_import_controller.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app.dart';
import 'package:mg_read/app/app_content_library_source_prefetcher_coordinator.dart';
import 'package:mg_read/app/app_diagnostics_boundary.dart';
import 'package:mg_read/app/app_fatal_error_reporter.dart';
import 'package:mg_read/app/app_failure_environment.dart';
import 'package:mg_read/app/app_settings_lifecycle.dart';
import 'package:mg_read/app/app_startup.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/persistence/persistence.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';
import 'package:mg_read/features/library/application/library_book_remover.dart';
import 'package:mg_read/features/library/application/library_book_removal_operation.dart';
import 'package:mg_read/features/library/application/library_book_visibility_changer.dart';
import 'package:mg_read/features/library/application/library_book_detail_launcher.dart';
import 'package:mg_read/features/library/application/library_book_refresher.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_gateway.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_network_environment.dart';
import 'package:mg_read/features/lan_sync/application/lan_sync_preference.dart';
import 'package:mg_read/features/lan_sync/application/device_identity_store.dart';
import 'package:mg_read/features/lan_sync/application/paired_device_repository.dart';
import 'package:mg_read/features/lan_sync/data/deferred_lan_sync_gateway.dart';
import 'package:mg_read/features/lan_sync/data/mg_read_lan_sync_gateway.dart';
import 'package:mg_read/features/lan_sync/data/platform_lan_sync_network_environment.dart';
import 'package:mg_read/features/lan_sync/data/persistent_device_identity_store.dart';
import 'package:mg_read/features/lan_sync/data/persistent_paired_device_repository.dart';
import 'package:mg_read/features/network_proxy/application/flutter_network_proxy_manager.dart';
import 'package:mg_read/features/network_proxy/application/network_proxy_settings.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';
import 'package:mg_read/features/profile/application/profile_reading_stats_loader.dart';
import 'package:mg_read/features/discovery/application/bookshelf_membership.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/chapter_cache_task_controller.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/cache/application/cover_cache_manager.dart';
import 'package:mg_read/features/cache/application/database_cache_manager.dart';
import 'package:mg_read/features/cache/data/content_library_cover_cache_gateway.dart';
import 'package:mg_read/features/cache/data/content_library_database_cache_gateway.dart';
import 'package:mg_read/features/cache/data/content_library_manga_image_cache_gateway.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_saver.dart';
import 'package:mg_read/features/discovery/application/discovery_bookshelf_remover.dart';
import 'package:mg_read/features/diagnostics/application/diagnostics_activation.dart';
import 'package:mg_read/features/library/domain/library_item_summary.dart';
import 'package:mg_read/features/lan_sync/application/lan_peer_service.dart';
import 'package:mg_read/features/tv_companion/application/companion_controller.dart';
import 'package:mg_read/features/tv_companion/data/companion_repository.dart';

import 'app_tv_companion.dart';
import 'app_tv_companion_video.dart';

typedef SettingsDataRootResolver = Future<Directory> Function();
typedef MgReadAppRunner = void Function(Widget app);
typedef AppDiagnosticsServiceFactory = Future<AppDiagnosticsService> Function(Directory dataRoot);
typedef ContentLibraryFactory = Future<ContentLibrary> Function(
  Directory dataRoot,
  DiagnosticsManager diagnostics,
  AppPersistence? persistence,
);
typedef AppPersistenceFactory = Future<AppPersistence> Function(Directory dataRoot, DiagnosticsManager diagnostics);

final class _UseDefaultDiagnosticsFactory {
  const _UseDefaultDiagnosticsFactory();
}

const _useDefaultDiagnosticsFactory = _UseDefaultDiagnosticsFactory();

/// Starts the Flutter host composition root.
///
/// This boundary owns framework initialization, the immediate startup surface,
/// and the application ProviderScope. The startup surface is mounted before
/// potentially slow first-run SQLite/JSON work so a desktop window always
/// exists while the explicitly overridden ProviderScope is composed. This
/// boundary never starts the Node Runtime.
Future<void> bootstrapMgReadApp({
  AppSettingsManager? settingsManager,
  AppDiagnosticsService? diagnosticsService,
  DiagnosticsManager? diagnosticsManager,
  Object? diagnosticsServiceFactory = _useDefaultDiagnosticsFactory,
  ContentLibrary? contentLibrary,
  ContentLibraryFactory? contentLibraryFactory = _openDefaultContentLibrary,
  AppPersistenceFactory? appPersistenceFactory = _openDefaultAppPersistence,
  SettingsDataRootResolver dataRootResolver = _defaultSettingsDataRoot,
  Future<bool> Function() televisionDetector = _detectTelevision,
  MgReadAppRunner appRunner = runApp,
  Widget child = const MgReadApp(),
}) async {
  if (diagnosticsService != null && diagnosticsManager != null) {
    throw ArgumentError('Provide diagnosticsService or diagnosticsManager, not both.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  // Read the small platform launch preference before any Facade is created.
  // No Node VM or service starts until the normal post-frame warmup.
  if (Platform.isAndroid && !const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME')) {
    await AndroidNodeRuntimeSettings.instance.initialize();
  }
  // The real ProviderScope and MgReadApp are mounted exactly once before any
  // application-support lookup or first-run database open.
  Future<Directory>? dataRootFuture;
  Future<Directory> resolveDataRoot() => dataRootFuture ??= dataRootResolver();
  var fileRecordingEnabled = diagnosticsService != null;
  final liveDiagnostics = LiveDiagnosticsBuffer();
  final deferredDiagnostics = DeferredDiagnosticEventSink(
    minimumSeverity: kReleaseMode ? DiagnosticSeverity.warn : DiagnosticSeverity.debug,
    bufferBeforeAttach: false,
    mirrorSink: liveDiagnostics,
    persistentAdmission: (severity) => fileRecordingEnabled && severity.index >= liveDiagnostics.minimumSeverity.index,
  );
  final diagnostics =
      diagnosticsManager ??
      diagnosticsService?.manager ??
      DiagnosticsManager(
        sink: diagnosticsService == null ? deferredDiagnostics : const NoopDiagnosticEventSink(),
        registry: AppDiagnosticEvents.registry,
        source: DiagnosticSource.app,
      );
  final diagnosticsPorts = DeferredDiagnosticsPorts(coldArchive: ColdDiagnosticsLogArchive(resolveDataRoot));
  if (diagnosticsService != null) diagnosticsPorts.attach(diagnosticsService);
  AppSettingsManager? manager = settingsManager;
  final fatalErrorReporter = AppFatalErrorReporter(
    diagnostics,
    environment: AppFailureEnvironment(
      proxyPreferences: () {
        final current = manager;
        if (current == null) return {'customSourceProxyEnabled': 'unknown'};
        final settings = NetworkProxySettings.fromSettingValue(current.get(AppSettingKeys.networkProxyPreferences));
        final enabled = settings.isEnabled(NetworkProxyTraffic.sourceHttp);
        return {
          'customSourceProxyEnabled': enabled.toString(),
          if (enabled) 'customSourceProxy': Uri(scheme: settings.protocol.name, host: settings.host, port: settings.port).toString(),
        };
      },
    ),
  );
  final errorBoundary = AppDiagnosticsErrorBoundary.install(diagnostics, fatalReporter: fatalErrorReporter);
  AppPersistence? sharedPersistence;
  AppDiagnosticsService? persistentDiagnostics = diagnosticsService;
  manager ??= AppSettingsManager(
    registry: AppSettingKeys.registry,
    diagnostics: diagnostics,
    storeFactory: () async {
      final persistence = sharedPersistence;
      if (persistence != null) {
        return PersistentSettingsStore(
          records: persistence.metadataRecords,
          scope: const ScopeKey(kind: 'app', id: 'primary'),
          registry: AppSettingKeys.registry,
        );
      }
      return PersistentSettingsStore.open(
        dataRoot: await resolveDataRoot(),
        scope: const ScopeKey(kind: 'app', id: 'primary'),
        registry: AppSettingKeys.registry,
        diagnostics: diagnostics,
      );
    },
  );
  final resolvedManager = manager;
  late final AppStartupController startup;
  Future<AppDiagnosticsService?> openPersistentDiagnostics() async {
    if (!fileRecordingEnabled) return null;
    final existing = persistentDiagnostics;
    if (existing != null) return existing;
    if (diagnosticsManager != null || diagnosticsServiceFactory == null) {
      return null;
    }
    try {
      final root = await resolveDataRoot();
      final usesDefaultFactory = identical(diagnosticsServiceFactory, _useDefaultDiagnosticsFactory);
      final service = usesDefaultFactory
          ? await _openDefaultDiagnostics(root, existingManager: diagnostics)
          : await (diagnosticsServiceFactory as AppDiagnosticsServiceFactory)(root);
      // The default service attaches the existing deferred manager while it
      // opens. Only an injected factory owns a separate manager that still
      // needs an explicit bridge here.
      if (!usesDefaultFactory) {
        await deferredDiagnostics.attach(service.manager.sink);
      }
      diagnosticsPorts.attach(service);
      persistentDiagnostics = service;
      startup.recordStage('diagnostics', resultState: 'ready');
      return service;
    } on Object {
      fileRecordingEnabled = false;
      startup.recordStage('diagnostics', resultState: 'failure', errorCode: 'diagnostics_unavailable');
      return null;
    }
  }

  Future<AppStartupResources> openResources() async {
    AppPersistence? attemptPersistence;
    ContentLibrary? attemptLibrary = contentLibrary;
    AppDiagnosticsService? attemptDiagnostics;
    try {
      if (attemptLibrary == null && contentLibraryFactory != null) {
        if (appPersistenceFactory != null) {
          startup.beginPhase(AppStartupPhase.persistence);
          attemptPersistence = await appPersistenceFactory(await resolveDataRoot(), diagnostics);
          sharedPersistence = attemptPersistence;
          startup.recordStage('persistence', resultState: 'ready');
        }
        startup.beginPhase(AppStartupPhase.library);
        attemptLibrary = await contentLibraryFactory(await resolveDataRoot(), diagnostics, attemptPersistence);
        startup.recordStage('library', resultState: 'ready');
      }
      startup.beginPhase(AppStartupPhase.settings);
      if (startup.attemptNumber > 1 && resolvedManager.state == SettingsState.failed) {
        await resolvedManager.retryInitialization();
      } else {
        await resolvedManager.initialize();
      }
      if (resolvedManager.state != SettingsState.ready) {
        throw StateError('settings_not_ready');
      }
      if (resolvedManager.supports(AppSettingKeys.tvMode) &&
          !resolvedManager.isExplicitlySet(AppSettingKeys.tvMode) &&
          await televisionDetector()) {
        await resolvedManager.set(AppSettingKeys.tvMode, true);
      }
      startup.recordStage('settings', resultState: 'ready');
      if (resolvedManager.supports(AppSettingKeys.diagnosticsEnabled) && resolvedManager.get(AppSettingKeys.diagnosticsEnabled)) {
        fileRecordingEnabled = true;
        attemptDiagnostics = await openPersistentDiagnostics();
      }
      return AppStartupResources(contentLibrary: attemptLibrary, persistence: attemptPersistence, diagnosticsService: attemptDiagnostics);
    } on Object catch (error, stack) {
      fatalErrorReporter.reportUnhandled(
        boundary: 'app-startup',
        errorCode: 'startup_failed',
        errorText: error.toString(),
        stackTrace: stack,
        fatal: false,
      );
      try {
        await attemptLibrary?.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        await attemptPersistence?.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
      rethrow;
    }
  }

  startup = AppStartupController(
    openResources: openResources,
    diagnostics: diagnostics,
    diagnosticsServiceLoader: openPersistentDiagnostics,
    ownsLoadingAnimation: true,
  );
  final diagnosticsActivation = _AppDiagnosticsActivation(
    settings: resolvedManager,
    openForCurrentRun: () async {
      fileRecordingEnabled = true;
      final service = await startup.ensureDiagnosticsReady();
      fileRecordingEnabled = service != null;
      return service;
    },
    stopForCurrentRun: () async {
      fileRecordingEnabled = false;
      await diagnostics.flush();
    },
    isCurrentRunEnabled: () => fileRecordingEnabled && persistentDiagnostics != null,
  );
  Future<ContentLibrary> getLibrary() => startup.contentLibrary;
  Future<AppPersistence> getPersistence() async {
    await startup.start();
    final persistence = sharedPersistence;
    if (persistence == null) throw StateError('app_persistence_unavailable');
    return persistence;
  }

  final sourcePrefetchers = AppContentLibrarySourcePrefetcherCoordinator(diagnostics, settings: resolvedManager);
  startup.recordStage('composition', resultState: 'mounted');
  // Do this before any application-support lookup and first-run database open.
  appRunner(
    ProviderScope(
      overrides: [
        appStartupControllerProvider.overrideWithValue(startup),
        appSettingsProvider.overrideWithValue(resolvedManager),
        diagnosticsManagerProvider.overrideWithValue(diagnostics),
        fatalErrorReporterProvider.overrideWithValue(fatalErrorReporter),
        deviceIdentityStoreProvider.overrideWithValue(DeferredPersistentDeviceIdentityStore(getPersistence)),
        lanSyncNetworkEnvironmentProvider.overrideWithValue(PlatformLanSyncNetworkEnvironment()),
        lanSyncSettingsProvider.overrideWithValue(resolvedManager),
        pairedDeviceRepositoryProvider.overrideWithValue(DeferredPairedDeviceRepository(getPersistence)),
        companionRepositoryProvider.overrideWithValue(PersistentCompanionRepository(() async => (await getPersistence()).metadataRecords)),
        companionLibraryProvider.overrideWithValue(getLibrary),
        localContentLibraryProvider.overrideWithValue(getLibrary),
        lanPeerServiceProvider.overrideWith((ref) => ref.read(companionControllerProvider)),
        companionHandoffLauncherProvider.overrideWith(
          (ref) =>
              (content, execution) => launchCompanionSourceVideo(ref, content, execution),
        ),
        companionOpenSearchProvider.overrideWith(
          (ref) =>
              () => openCompanionSearch(ref),
        ),
        companionNavigateProvider.overrideWith(
          (ref) =>
              (key) => navigateCompanion(ref, key),
        ),
        companionLocalResumeLauncherProvider.overrideWith(
          (ref) =>
              (checkpoint) => resumeCompanionHistoryLocally(ref, checkpoint),
        ),
        companionOpenDeviceSyncProvider.overrideWith(
          (ref) =>
              () => openCompanionDeviceSync(ref),
        ),
        diagnosticsQueryProvider.overrideWithValue(diagnosticsService ?? diagnosticsPorts),
        diagnosticsCaptureProvider.overrideWithValue(diagnosticsService ?? diagnosticsPorts),
        diagnosticsMaintenanceProvider.overrideWithValue(diagnosticsService ?? diagnosticsPorts),
        diagnosticsLogArchiveProvider.overrideWithValue(diagnosticsService ?? diagnosticsPorts),
        diagnosticsLiveBufferProvider.overrideWithValue(liveDiagnostics),
        diagnosticsActivationProvider.overrideWithValue(diagnosticsActivation),
        if (contentLibrary != null || contentLibraryFactory != null)
          libraryOverviewLoaderProvider.overrideWithValue(DeferredLibraryOverviewLoader(startup)),
        if (contentLibrary != null || contentLibraryFactory != null)
          libraryBookRemoverProvider.overrideWith(
            (ref) => DeferredLibraryBookRemover(
              getLibrary,
              onRemoved: (bookId) {
                if (ref.mounted && ref.read(bookshelfMembershipProvider.exists)) {
                  ref.read(bookshelfMembershipProvider.notifier).markRemovedByItemId(bookId);
                }
              },
            ),
          ),
        if (contentLibrary != null || contentLibraryFactory != null)
          libraryBookVisibilityChangerProvider.overrideWithValue(DeferredLibraryBookVisibilityChanger(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          libraryBookDetailLauncherProvider.overrideWithValue(DeferredLibraryBookDetailLauncher(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          libraryBookRefresherProvider.overrideWith(
            (ref) => DeferredLibraryBookRefresher(getLibrary, ref.read(sourceContentGatewayProvider)),
          ),
        if (contentLibrary != null || contentLibraryFactory != null)
          profileReadingStatsLoaderProvider.overrideWithValue(DeferredProfileReadingStatsLoader(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          lanSyncGatewayProvider.overrideWith((ref) {
            final runtime = ref.watch(pluginRuntimeFacadeProvider);
            return DeferredLanSyncGateway(
              () async => MgReadLanSyncGateway(await getLibrary(), runtime),
              onPluginCatalogChanged: () => ref.read(pluginRuntimeCatalogChangeProvider.notifier).publish(),
            );
          }),
        if (contentLibrary != null || contentLibraryFactory != null)
          bookshelfMembershipLoaderProvider.overrideWithValue(DeferredBookshelfMembershipLoader(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          discoveryBookshelfSaverProvider.overrideWith((ref) {
            final membership = ref.read(bookshelfMembershipProvider.notifier);
            sourcePrefetchers.configureProxyManager(ref.read(configuredFlutterNetworkProxyManagerProvider));
            return DeferredDiscoveryBookshelfSaver(
              getLibrary,
              ref.read(sourceContentGatewayProvider),
              membership,
              prefetchers: sourcePrefetchers,
              onMutationStarted: (mutation) => ref
                  .read(libraryPageControllerProvider.notifier)
                  .beginAddition(mutationId: mutation.id, provisionalItem: _summaryFromShelfRequest(mutation.id, mutation.request)),
              onMutationCommitted: (mutation, item) =>
                  ref.read(libraryPageControllerProvider.notifier).commitAddition(mutationId: mutation.id, durableItem: item),
              onMutationFailed: (mutation) => ref.read(libraryPageControllerProvider.notifier).rollbackAddition(mutation.id),
            );
          }),
        if (contentLibrary != null || contentLibraryFactory != null)
          discoveryBookshelfRemoverProvider.overrideWith((ref) {
            final operation = ref.read(libraryBookRemovalOperationProvider);
            if (operation == null) return null;
            return CoordinatedDiscoveryBookshelfRemover(
              membership: ref.read(bookshelfMembershipProvider.notifier),
              removeBook: operation.removeBook,
            );
          }),
        if (contentLibrary != null || contentLibraryFactory != null)
          bookCoverBytesLoaderProvider.overrideWith((ref) {
            final loader = DeferredBookCoverBytesLoader(
              getLibrary,
              ref.read(configuredFlutterNetworkProxyManagerProvider),
              resolveResource: (url) => resolveSourceResource(ref.read(sourceContentGatewayProvider), url),
            );
            ref.onDispose(() => unawaited(loader.dispose()));
            return loader;
          }),
        if (contentLibrary != null || contentLibraryFactory != null) bookCoverBytesLoaderAvailableProvider.overrideWithValue(true),
        if (contentLibrary != null || contentLibraryFactory != null)
          coverCacheGatewayProvider.overrideWithValue(ContentLibraryCoverCacheGateway(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          databaseCacheGatewayProvider.overrideWithValue(ContentLibraryDatabaseCacheGateway(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          mangaImageCacheGatewayProvider.overrideWithValue(ContentLibraryMangaImageCacheGateway(getLibrary)),
        if (contentLibrary != null || contentLibraryFactory != null)
          libraryReaderLauncherProvider.overrideWith((ref) {
            final proxyManager = ref.read(configuredFlutterNetworkProxyManagerProvider);
            sourcePrefetchers.configureProxyManager(proxyManager);
            return DeferredLibraryReaderLauncher(
              getLibrary,
              ref.read(sourceContentGatewayProvider),
              sourcePrefetchers,
              resolvedManager,
              ref.read(chapterCacheTaskControllerProvider.notifier),
              proxyManager,
              ref.read(libraryBookRefresherProvider),
            );
          }),
      ],
      child: AppSettingsLifecycleHost(
        manager: resolvedManager,
        diagnostics: diagnostics,
        closeDiagnostics: null,
        disposeDiagnosticsBoundary: errorBoundary.dispose,
        disposeFatalErrorReporter: fatalErrorReporter.dispose,
        closeContentLibrary: startup.close,
        child: child,
      ),
    ),
  );
  final bootstrapStopwatch = Stopwatch()..start();
  final bootstrapSpan = diagnostics.startSpan(
    AppDiagnosticEvents.bootstrap,
    attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{'stage': DiagnosticValue.string('composition')}),
  );
  await startup.start();
  if (startup.state.isReady) {
    bootstrapSpan.complete(attributes: DiagnosticObjectValue(<String, DiagnosticValue>{'stage': DiagnosticValue.string('mounted')}));
    bootstrapStopwatch.stop();
    reportSlowDiagnostic(
      diagnostics,
      subjectComponent: 'app.bootstrap',
      operation: 'composition',
      elapsed: bootstrapStopwatch.elapsed,
      threshold: AppDiagnosticThresholds.bootstrap,
      outcome: DiagnosticOutcome.success,
      traceContext: bootstrapSpan.traceContext,
    );
  } else {
    bootstrapSpan.fail(
      attributes: DiagnosticObjectValue(<String, DiagnosticValue>{
        'stage': DiagnosticValue.string('failed'),
        'errorCode': DiagnosticValue.string('bootstrap_failed'),
      }),
    );
    bootstrapStopwatch.stop();
    reportSlowDiagnostic(
      diagnostics,
      subjectComponent: 'app.bootstrap',
      operation: 'composition',
      elapsed: bootstrapStopwatch.elapsed,
      threshold: AppDiagnosticThresholds.bootstrap,
      outcome: DiagnosticOutcome.error,
      traceContext: bootstrapSpan.traceContext,
    );
    // Startup failures are rendered in-place by the mounted gate. Keep the
    // process alive so the user can retry without replacing the container.
  }
}

Future<Directory> _defaultSettingsDataRoot() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}persistence');
}

Future<AppDiagnosticsService> _openDefaultDiagnostics(Directory dataRoot, {DiagnosticsManager? existingManager}) =>
    AppDiagnosticsService.open(
      dataRoot: dataRoot,
      configuration: const PersistentDiagnosticsConfiguration(minimumSeverity: DiagnosticSeverity.debug),
      buildMode: kReleaseMode
          ? 'release'
          : kProfileMode
          ? 'profile'
          : 'debug',
      platform: Platform.operatingSystem,
      deferStartupMaintenance: true,
      existingManager: existingManager,
    );

final class _AppDiagnosticsActivation implements DiagnosticsActivation {
  const _AppDiagnosticsActivation({
    required this._settings,
    required this._openForCurrentRun,
    required this._isCurrentRunEnabled,
    required this._stopForCurrentRun,
  });

  final AppSettingsManager _settings;
  final Future<AppDiagnosticsService?> Function() _openForCurrentRun;
  final bool Function() _isCurrentRunEnabled;
  final Future<void> Function() _stopForCurrentRun;

  @override
  bool get enabledForCurrentRun => _isCurrentRunEnabled();

  @override
  Future<bool> enableForCurrentRun() async {
    if (!_settings.supports(AppSettingKeys.diagnosticsEnabled)) return false;
    final service = await _openForCurrentRun();
    if (service == null) return false;
    try {
      await _settings.set(AppSettingKeys.diagnosticsEnabled, true);
      await _settings.flush();
      return true;
    } on Object {
      await _stopForCurrentRun();
      rethrow;
    }
  }

  @override
  Future<void> disableForCurrentRun() async {
    await _stopForCurrentRun();
    if (!_settings.supports(AppSettingKeys.diagnosticsEnabled)) return;
    await _settings.set(AppSettingKeys.diagnosticsEnabled, false);
    await _settings.flush();
  }
}

Future<ContentLibrary> _openDefaultContentLibrary(Directory dataRoot, DiagnosticsManager diagnostics, AppPersistence? persistence) =>
    persistence == null
    ? ContentLibrary.open(dataRoot: dataRoot, diagnostics: diagnostics)
    : Future<ContentLibrary>.value(ContentLibrary.fromPersistence(persistence, diagnostics: diagnostics));

Future<AppPersistence> _openDefaultAppPersistence(Directory dataRoot, DiagnosticsManager diagnostics) => AppPersistence.open(
  dataRoot: dataRoot,
  registry: RecordDocumentRegistry(<RecordDocumentCodec>[
    ...contentLibraryRecordDocumentCodecs,
    ...deviceIdentityRecordDocumentCodecs,
    pairedDeviceRecordDocumentCodec,
    companionPolicyCodec,
    ...settingsRecordDocumentCodecs(AppSettingKeys.registry, scopeKind: 'app'),
  ]),
  diagnostics: diagnostics,
);

LibraryItemSummary _summaryFromShelfRequest(String mutationId, BookshelfAddRequest request) => LibraryItemSummary(
  id: 'pending-shelf:$mutationId',
  title: request.title,
  contentKind: request.kind,
  author: request.author,
  coverUrl: request.coverUrl,
  coverOrientation: request.coverOrientation,
  coverPluginId: request.pluginId,
  coverPluginVersion: request.pluginVersion,
  coverRemoteContentId: request.remoteContentId,
  sourceName: request.sourceName,
  sourceUrl: request.sourceUrl,
  description: request.description,
  language: request.language,
  accessCode: request.accessCode,
  wordCount: request.wordCount,
  chapterCount: request.chapterCount,
  publishedAt: request.publishedAt,
  updatedAt: request.updatedAt,
  statusLabel: request.statusLabel,
  latestChapterId: request.latestChapterId,
  latestChapterTitle: request.latestChapterTitle,
  latestChapterUrl: request.latestChapterUrl,
  latestChapterUpdatedAt: request.latestChapterUpdatedAt,
  categories: request.categories,
  tags: request.tags,
  attributes: <LibraryItemSummaryAttribute>[
    for (final attribute in request.attributes)
      LibraryItemSummaryAttribute(key: attribute.key, label: attribute.label, value: attribute.value),
  ],
);

Future<bool> _detectTelevision() async {
  if (!Platform.isAndroid) return false;
  try {
    return await const MethodChannel('mgread/device_profile').invokeMethod<bool>('isTelevision').timeout(const Duration(seconds: 2)) ??
        false;
  } catch (_) {
    return false;
  }
}
