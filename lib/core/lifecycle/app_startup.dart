/// Owns startup attempts, initial readiness, retry and disposal of app resources.
/// Feature adapters are composed by bootstrap and never imported here.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/core/persistence/persistence.dart';

enum AppStartupPhase {
  persistence('正在打开本地书架…'),
  library('正在加载书架数据…'),
  settings('正在读取应用设置…'),
  firstFrame('正在准备书架…');

  const AppStartupPhase(this.label);
  final String label;
}

enum AppStartupStatus { booting, ready, retryableFailure }

@immutable
final class AppStartupState {
  const AppStartupState._(this.status, {this.errorCode});

  const AppStartupState.booting() : this._(AppStartupStatus.booting);
  const AppStartupState.ready() : this._(AppStartupStatus.ready);
  const AppStartupState.retryableFailure(String code) : this._(AppStartupStatus.retryableFailure, errorCode: code);

  final AppStartupStatus status;
  final String? errorCode;

  bool get isBooting => status == AppStartupStatus.booting;
  bool get isReady => status == AppStartupStatus.ready;
}

final appStartupControllerProvider = Provider<AppStartupController>((ref) {
  // Isolated feature/widget tests intentionally compose MgReadApp without
  // the desktop bootstrap. Keep that contract usable while production
  // bootstrap always overrides this provider with the real controller.
  final diagnostics = DiagnosticsManager(
    sink: const NoopDiagnosticEventSink(),
    registry: AppDiagnosticEvents.registry,
    source: DiagnosticSource.app,
  );
  final controller = AppStartupController(openResources: () async => const AppStartupResources(), diagnostics: diagnostics)
    ..state = const AppStartupState.ready();
  ref.onDispose(() {
    unawaited(controller.close());
  });
  return controller;
});

typedef AppStartupResourcesFactory = Future<AppStartupResources> Function();
typedef ContentLibraryGetter = Future<ContentLibrary> Function();
typedef AppDiagnosticsServiceLoader = Future<AppDiagnosticsService?> Function();

/// Resources that remain owned by the application lifecycle host.
final class AppStartupResources {
  const AppStartupResources({this.contentLibrary, this.persistence, this.diagnosticsService});

  final ContentLibrary? contentLibrary;
  final AppPersistence? persistence;
  final AppDiagnosticsService? diagnosticsService;
}

/// Owns one startup attempt at a time. A retry while booting returns the same
/// future, preventing duplicate opens and duplicate Runtime-adjacent work.
final class AppStartupController extends ValueNotifier<AppStartupState> {
  AppStartupController({
    required this.openResources,
    required this.diagnostics,
    this.diagnosticsServiceLoader,
    this.ownsLoadingAnimation = false,
  }) : super(const AppStartupState.booting());

  final AppStartupResourcesFactory openResources;
  final DiagnosticsManager diagnostics;
  final AppDiagnosticsServiceLoader? diagnosticsServiceLoader;
  final bool ownsLoadingAnimation;

  AppStartupState get state => value;
  set state(AppStartupState next) => value = next;
  int get attemptNumber => _attemptNumber;
  AppStartupPhase _activePhase = AppStartupPhase.persistence;
  AppStartupPhase get activePhase => _activePhase;

  void beginPhase(AppStartupPhase phase) {
    if (_disposed) return;
    _activePhase = phase;
    recordStage(phase.name, resultState: 'starting');
    notifyListeners();
  }

  bool get requiresLibraryFrame => _resources?.contentLibrary != null;
  bool get hasLibraryTerminalFrame => _libraryFrameRecorded;
  bool get isInteractive => state.isReady && (!requiresLibraryFrame || hasLibraryTerminalFrame);
  bool get isClosed => _disposed;

  Future<void>? _attempt;
  Future<ContentLibrary>? _libraryFuture;
  Completer<void> _libraryTerminalCompleter = Completer<void>();
  AppStartupResources? _resources;
  Future<AppDiagnosticsService?>? _diagnosticsServiceFuture;
  bool _disposed = false;
  bool _shellFrameRecorded = false;
  bool _libraryFrameRecorded = false;
  int _attemptNumber = 0;
  final Stopwatch _elapsed = Stopwatch()..start();

  Future<void> start() => _runIfNeeded();

  Future<void> retry() {
    final inFlight = _attempt;
    if (inFlight != null) return inFlight;
    if (_disposed || state.isReady) return Future<void>.value();
    if (!_libraryTerminalCompleter.isCompleted) _libraryTerminalCompleter.complete();
    _libraryTerminalCompleter = Completer<void>();
    state = const AppStartupState.booting();
    return _runIfNeeded();
  }

  Future<ContentLibrary> get contentLibrary {
    if (_disposed) return Future.error(StateError('startup_closed'));
    return _libraryFuture ??= _openLibraryFuture();
  }

  Future<void> waitForLibraryTerminalFrame() => _libraryTerminalCompleter.future;

  /// Completes only when the successfully opened application has rendered its
  /// terminal library frame. Failed attempts remain parked until retry.
  Future<void> waitForSuccessfulLibraryTerminalFrame() {
    bool isSuccessfulTerminalFrame() => state.isReady && hasLibraryTerminalFrame;
    if (isSuccessfulTerminalFrame() || _disposed) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    late VoidCallback listener;
    listener = () {
      if (!isSuccessfulTerminalFrame() && !_disposed) return;
      removeListener(listener);
      if (!completer.isCompleted) completer.complete();
    };
    addListener(listener);
    listener();
    return completer.future;
  }

  void signalLibraryTerminalFrame({String resultState = 'ready'}) {
    if (_disposed) return;
    if (!_libraryFrameRecorded) {
      _libraryFrameRecorded = true;
      recordStage('libraryFirstUsableFrame', resultState: resultState);
      // The gate listens to this notification while startup.status remains
      // ready. This unlocks the real route without replacing its container.
      notifyListeners();
    }
    if (!_libraryTerminalCompleter.isCompleted) _libraryTerminalCompleter.complete();
  }

  void recordShellFirstFrame({String resultState = 'booting'}) {
    if (_shellFrameRecorded) return;
    _shellFrameRecorded = true;
    recordStage('shellFirstFrame', resultState: resultState);
  }

  void recordStage(
    String stage, {
    required String resultState,
    String? errorCode,
    int? attempt,
    int? durationMicros,
    int? phaseDurationMicros,
    int? itemCount,
    String? catalogState,
  }) {
    debugPrint(
      '[MgRead startup] stage=$stage state=$resultState attempt=${attempt ?? _attemptNumber} elapsedMs=${_elapsed.elapsedMilliseconds}${errorCode == null ? '' : ' code=$errorCode'}',
    );
    try {
      diagnostics.emit(
        AppDiagnosticEvents.startupStage,
        severity: resultState == 'timeout' ? DiagnosticSeverity.warn : null,
        attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
          'stage': DiagnosticValue.string(stage),
          'durationMicros': DiagnosticValue.int64(durationMicros ?? _elapsed.elapsedMicroseconds),
          if (phaseDurationMicros != null) 'phaseDurationMicros': DiagnosticValue.int64(phaseDurationMicros),
          if (itemCount != null) 'itemCount': DiagnosticValue.int64(itemCount),
          if (catalogState != null) 'catalogState': DiagnosticValue.string(catalogState),
          'resultState': DiagnosticValue.string(resultState),
          if (errorCode != null) 'errorCode': DiagnosticValue.string(errorCode),
          'attempt': DiagnosticValue.int64(attempt ?? _attemptNumber),
        }),
      );
    } catch (_) {}
  }

  /// Runs optional diagnostics retention only after Runtime warmup has
  /// finished. Diagnostics maintenance is intentionally fail-open.
  Future<String> runDeferredDiagnosticsMaintenance() async {
    if (_disposed) return 'skipped';
    final resourceService = _resources?.diagnosticsService;
    final pendingService = _diagnosticsServiceFuture;
    final service = resourceService ?? (pendingService == null ? null : await pendingService.catchError((_) => null));
    if (_disposed || service == null) return 'skipped';
    try {
      await service.enforceRetention(service.configuration.retentionPolicy).timeout(const Duration(seconds: 5));
      return 'complete';
    } on TimeoutException {
      return 'timeout';
    } catch (_) {
      return 'failure';
    }
  }

  /// Opens persistent diagnostics on demand. Normal startup calls this only
  /// after the first usable library frame and Runtime warmup; a startup failure
  /// may call it earlier to make the diagnostics route available.
  Future<AppDiagnosticsService?> ensureDiagnosticsReady() {
    if (_disposed) return Future.value();
    final resourceService = _resources?.diagnosticsService;
    if (resourceService != null) {
      return Future<AppDiagnosticsService?>.value(resourceService);
    }
    final loader = diagnosticsServiceLoader;
    if (loader == null) return Future<AppDiagnosticsService?>.value();
    return _diagnosticsServiceFuture ??= _loadDiagnosticsFailOpen(loader);
  }

  Future<AppDiagnosticsService?> _loadDiagnosticsFailOpen(AppDiagnosticsServiceLoader loader) async {
    try {
      return await loader();
    } catch (_) {
      return null;
    }
  }

  Future<void> _runIfNeeded() {
    final inFlight = _attempt;
    if (inFlight != null) return inFlight;
    if (_disposed || state.isReady) return Future<void>.value();
    final attemptNumber = ++_attemptNumber;
    _shellFrameRecorded = false;
    _libraryFrameRecorded = false;
    _resources = null;
    final future = _openAttempt(attemptNumber);
    _attempt = future;
    future.whenComplete(() {
      if (identical(_attempt, future)) _attempt = null;
    });
    return future;
  }

  Future<void> _openAttempt(int attemptNumber) async {
    _libraryFuture = null;
    try {
      final resources = await openResources();
      if (_disposed) {
        await _closeResources(resources);
        return;
      }
      _resources = resources;
      _activePhase = AppStartupPhase.firstFrame;
      state = const AppStartupState.ready();
      recordStage('resourcesReady', resultState: 'ready', attempt: attemptNumber);
    } on Object catch (error) {
      final resources = _resources;
      if (resources != null) await _closeResources(resources);
      _resources = null;
      if (!_disposed) {
        final normalized = AppError.fromUnknown(error);
        state = AppStartupState.retryableFailure(normalized.code.wireValue);
        recordStage('resourcesReady', resultState: 'retryableFailure', errorCode: normalized.code.wireValue, attempt: attemptNumber);
      }
    }
  }

  Future<ContentLibrary> _openLibraryFuture() async {
    await _runIfNeeded();
    // A retry may already have replaced the failed attempt while we waited.
    final retry = _attempt;
    if (retry != null) await retry;
    final library = _resources?.contentLibrary;
    if (_disposed || library == null) throw StateError('startup_failed');
    return library;
  }

  Future<void> close() async {
    if (_disposed) return;
    _disposed = true;
    notifyListeners();
    if (!_libraryTerminalCompleter.isCompleted) _libraryTerminalCompleter.complete();
    final attempt = _attempt;
    if (attempt != null) await attempt.catchError((_) {});
    final resources = _resources;
    _resources = null;
    if (resources != null) await _closeResources(resources);
    final diagnosticsFuture = _diagnosticsServiceFuture;
    final service = diagnosticsFuture == null ? null : await diagnosticsFuture.catchError((_) => null);
    if (service != null && !identical(service, resources?.diagnosticsService)) {
      try {
        await service.close();
      } catch (_) {}
    }
    if (service == null || !identical(service.manager, diagnostics)) {
      try {
        await diagnostics.close();
      } catch (_) {}
    }
    dispose();
  }

  Future<void> _closeResources(AppStartupResources resources) async {
    try {
      await resources.contentLibrary?.close();
    } catch (_) {}
    try {
      await resources.persistence?.close();
    } catch (_) {}
    try {
      await resources.diagnosticsService?.close();
    } catch (_) {}
  }
}
