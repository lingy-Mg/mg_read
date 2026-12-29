/// Process-scoped owner for the complete source-audio playback session.
///
/// Responsibilities:
/// - Create, replace and close one [AudioPlayerEngine] independently of UI.
/// - Retain Runtime data access, progress storage and Android media-session
///   attachment for exactly the active playback lifetime.
/// - Publish presentation and exit-confirmation state to transient views.
/// - Forward app lifecycle recovery to the engine without capturing a Widget.
///
/// Notes:
/// - Durable state contains only stable content/chapter IDs and position.
/// - Media URLs, request headers and Runtime authorization remain memory-only.
/// - The live remember-position preference gates shelf progress in the store;
///   toggling it never replaces the engine or seeks the current audio.
/// - Ordinary progress writes are throttled to 10 seconds; pause, selection,
///   backgrounding and exit still flush. Abrupt termination may lose the tail.
/// - The native Android foreground service remains provided by audio_service.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mg_read_audio_player/mg_read_audio_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/lifecycle/app_startup.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/core/settings/settings.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/network_proxy/application/flutter_network_proxy_manager.dart';
import 'package:mg_read/features/network_proxy/application/network_proxy_settings.dart';

import 'android_audio_background_service.dart';
import 'source_audio_playback_lifecycle.dart';
import 'source_audio_playlist_data_source.dart';
import 'source_audio_usage.dart';
import 'transient_source_audio_playback_state_store.dart';

/// Source inputs retained only while their global audio session is active.
final class SourceAudioPlaybackRequest {
  const SourceAudioPlaybackRequest({
    required this.detail,
    required this.firstCatalogPage,
    required this.chapter,
    required this.libraryItemId,
    this.pluginVersion = 'unknown',
  });

  final PluginContentDetail detail;
  final PluginChaptersResult firstCatalogPage;
  final PluginChapterSummary chapter;
  final String? libraryItemId;
  final String pluginVersion;
}

enum SourceAudioPresentation { inactive, expanded, minimized }

/// Immutable presentation projection of the app-global playback service.
final class SourceAudioPlaybackState {
  const SourceAudioPlaybackState._({
    required this.presentation,
    required this.keepScreenOn,
    required this.rememberPosition,
    this.sessionId,
    this.request,
    this.controller,
    this.setupFailure,
    this.playerPresented = false,
    this.exitDecisionRequested = false,
  });

  const SourceAudioPlaybackState.inactive()
    : this._(presentation: SourceAudioPresentation.inactive, keepScreenOn: true, rememberPosition: true);

  const SourceAudioPlaybackState.active({
    required int sessionId,
    required SourceAudioPlaybackRequest request,
    required SourceAudioPresentation presentation,
    required bool keepScreenOn,
    bool rememberPosition = true,
    AudioPlayerController? controller,
    AudioPlayerFailure? setupFailure,
    bool playerPresented = false,
    bool exitDecisionRequested = false,
  }) : this._(
         presentation: presentation,
         sessionId: sessionId,
         request: request,
         controller: controller,
         setupFailure: setupFailure,
         playerPresented: playerPresented,
         exitDecisionRequested: exitDecisionRequested,
         keepScreenOn: keepScreenOn,
         rememberPosition: rememberPosition,
       );

  final SourceAudioPresentation presentation;
  final int? sessionId;
  final SourceAudioPlaybackRequest? request;
  final AudioPlayerController? controller;
  final AudioPlayerFailure? setupFailure;
  final bool playerPresented;
  final bool exitDecisionRequested;
  final bool keepScreenOn;
  final bool rememberPosition;

  bool get isActive => presentation != SourceAudioPresentation.inactive && sessionId != null && request != null;

  SourceAudioPlaybackState copyWith({
    SourceAudioPresentation? presentation,
    AudioPlayerController? controller,
    bool clearController = false,
    AudioPlayerFailure? setupFailure,
    bool clearSetupFailure = false,
    bool? playerPresented,
    bool? exitDecisionRequested,
    bool? keepScreenOn,
    bool? rememberPosition,
  }) {
    final currentSessionId = sessionId;
    final currentRequest = request;
    if (currentSessionId == null || currentRequest == null) {
      return const SourceAudioPlaybackState.inactive();
    }
    return SourceAudioPlaybackState.active(
      sessionId: currentSessionId,
      request: currentRequest,
      presentation: presentation ?? this.presentation,
      controller: clearController ? null : controller ?? this.controller,
      setupFailure: clearSetupFailure ? null : setupFailure ?? this.setupFailure,
      playerPresented: playerPresented ?? this.playerPresented,
      exitDecisionRequested: exitDecisionRequested ?? this.exitDecisionRequested,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      rememberPosition: rememberPosition ?? this.rememberPosition,
    );
  }
}

/// Optional host transport seam; production uses the package MediaKit backend.
typedef SourceAudioPlaybackBackendFactory = AudioPlaybackBackend Function();

final sourceAudioPlaybackBackendFactoryProvider = Provider<SourceAudioPlaybackBackendFactory?>((ref) => null);

final sourceAudioPlaybackServiceProvider = NotifierProvider<SourceAudioPlaybackService, SourceAudioPlaybackState>(
  SourceAudioPlaybackService.new,
);

/// Owns the lifetime and dependencies of the one app-global audio session.
final class SourceAudioPlaybackService extends Notifier<SourceAudioPlaybackState> with WidgetsBindingObserver {
  int _nextSessionId = 0;
  int _operationGeneration = 0;
  int _openGeneration = 0;
  String? _openingKey;
  Future<void>? _opening;
  AudioPlayerEngine? _engine;
  AudioPlayerController? _controller;
  SourceAudioPlaylistDataSource? _dataSource;
  final usagePrompt = ValueNotifier<({String message, bool stopped})?>(null);
  Completer<bool>? _consent;

  bool get hasMeteredAudio => _dataSource?.usage?.active == true;

  Future<bool> _askUsage(int sessionId, String notice, PluginInvocationCancellation cancellation) async {
    if (_disposed || state.sessionId != sessionId || cancellation.isCancelled || usagePrompt.value != null) return false;
    final pending = _consent = Completer<bool>();
    final remove = cancellation.onCancel(() {
      if (!pending.isCompleted) pending.complete(false);
    });
    expand();
    usagePrompt.value = (message: notice, stopped: false);
    try {
      return await pending.future;
    } finally {
      remove();
      if (identical(_consent, pending)) {
        _consent = null;
        if (!_disposed) usagePrompt.value = null;
      }
    }
  }

  void resolveUsage(bool accept) {
    final pending = _consent;
    if (pending != null && !pending.isCompleted) pending.complete(accept);
  }

  void _stopUsage(int sessionId, String message) {
    if (_disposed || state.sessionId != sessionId) return;
    expand();
    usagePrompt.value = (message: message, stopped: true);
  }

  SourceAudioPlaybackLifecycle? _screenLifecycle;
  Completer<void>? _completion;
  Future<void>? _stopFuture;
  bool _disposed = false;

  AudioPlayerController? get controller => _controller;

  @visibleForTesting
  AudioPlayerEngine? get engine => _engine;

  @override
  SourceAudioPlaybackState build() {
    WidgetsBinding.instance.addObserver(this);
    final settings = ref.read(appSettingsProvider);
    final preferenceSubscription = settings.changes.listen((_) {
      if (!_disposed && state.isActive) {
        final enabled = _rememberPosition(settings);
        if (enabled != state.rememberPosition) state = state.copyWith(rememberPosition: enabled);
      }
    });
    ref.onDispose(() {
      _disposed = true;
      resolveUsage(false);
      usagePrompt.dispose();
      unawaited(preferenceSubscription.cancel());
      _operationGeneration++;
      WidgetsBinding.instance.removeObserver(this);
      unawaited(_disposeCurrentResources());
      _completeCurrent();
    });
    return const SourceAudioPlaybackState.inactive();
  }

  /// Replaces any existing playback and expands the new global session.
  Future<void> open(SourceAudioPlaybackRequest request) {
    final key = '${request.detail.pluginId}:${request.detail.summary.id}:${request.chapter.id}';
    if (_openingKey == key && _opening != null) return _opening!;
    final generation = ++_openGeneration;
    _openingKey = key;
    final task = _open(request, generation);
    _opening = task;
    return task.whenComplete(() {
      if (identical(_opening, task)) {
        _opening = null;
        _openingKey = null;
      }
    });
  }

  Future<void> _open(SourceAudioPlaybackRequest request, int generation) async {
    await (_stopFuture ?? Future<void>.value());
    if (_disposed || generation != _openGeneration) return;
    await _stopCurrent();
    if (_disposed || generation != _openGeneration) return;
    final settings = ref.read(appSettingsProvider);
    final keepScreenOn = settings.supports(AppSettingKeys.audioKeepScreenOn) ? settings.get(AppSettingKeys.audioKeepScreenOn) : true;
    final sessionId = ++_nextSessionId;
    final completion = Completer<void>();
    _completion = completion;
    state = SourceAudioPlaybackState.active(
      sessionId: sessionId,
      request: request,
      presentation: SourceAudioPresentation.expanded,
      keepScreenOn: keepScreenOn,
      rememberPosition: _rememberPosition(settings),
    );
    unawaited(_prepare(sessionId, request));
    await completion.future;
  }

  /// Expands the existing shelf playback without resolving the source again.
  ///
  /// A shelf item can be opened while its audio session is minimized (or
  /// still preparing). In that case the active session already owns the
  /// resolved source and must remain the single playback owner. The content
  /// ID fallback covers sessions opened from a non-shelf route that did not
  /// have a persistent library ID yet.
  bool revealExistingForShelfItem({required String libraryItemId, required String contentId}) {
    if (_disposed || !state.isActive) return false;
    final request = state.request;
    if (request == null) return false;
    final sameShelfItem = request.libraryItemId == libraryItemId;
    final sameUnpersistedContent = request.libraryItemId == null && request.detail.summary.id == contentId;
    if (!sameShelfItem && !sameUnpersistedContent) return false;
    expand();
    return true;
  }

  Future<void> retryPreparation() async {
    final sessionId = state.sessionId;
    final request = state.request;
    if (_disposed || sessionId == null || request == null || _engine != null) {
      return;
    }
    state = state.copyWith(clearSetupFailure: true);
    await _prepare(sessionId, request);
  }

  Future<void> _prepare(int sessionId, SourceAudioPlaybackRequest request) async {
    final generation = ++_operationGeneration;
    final settings = ref.read(appSettingsProvider);
    AudioPlayerController? localController;
    SourceAudioPlaylistDataSource? localDataSource;
    try {
      final ContentLibrary? library = request.libraryItemId == null ? null : await ref.read(appStartupControllerProvider).contentLibrary;
      final itemId = request.libraryItemId == null ? null : LibraryItemId(request.libraryItemId!);
      final configuredProxyUri = await Future<Uri?>.value(
        ref.read(configuredFlutterNetworkProxyManagerProvider).proxyUriFor(NetworkProxyTraffic.audio),
      );
      if (!_isCurrent(sessionId, generation)) return;
      final proxyUri = configuredProxyUri?.scheme == 'http' ? configuredProxyUri : null;
      localController = AudioPlayerController();
      final gateway = ref.read(sourceContentGatewayProvider);
      localDataSource = SourceAudioPlaylistDataSource(
        gateway: gateway,
        usage: gateway is SourceAudioUsageGateway
            ? SourceAudioUsage(
                pluginId: request.detail.pluginId,
                controller: localController,
                gateway: gateway as SourceAudioUsageGateway,
                confirm: (notice, cancel) => _askUsage(sessionId, notice, cancel),
                onStop: (message) => _stopUsage(sessionId, message),
              )
            : null,
        pluginId: request.detail.pluginId,
        initialTrackId: request.chapter.id,
        initialDetail: request.detail,
        initialCatalog: request.libraryItemId == null ? request.firstCatalogPage : null,
      );
      final stateStore = TransientSourceAudioPlaybackStateStore(
        collectionId: request.detail.summary.id,
        initialTrackId: request.chapter.id,
        library: library,
        libraryItemId: itemId,
        rememberPosition: () => _rememberPosition(settings),
      );
      final serviceObserver = _SourceAudioPlaybackServiceObserver(
        service: this,
        sessionId: sessionId,
        diagnostics: ref.read(appStartupControllerProvider).diagnostics,
      );
      final observer = await AndroidAudioBackgroundService.instance.attach(
        controller: localController,
        onSystemStop: () => stop(sessionId: sessionId),
        onPlatformEvent: serviceObserver.recordStage,
        observer: serviceObserver,
      );
      if (!_isCurrent(sessionId, generation)) {
        localDataSource.cancelPendingLoads();
        await AndroidAudioBackgroundService.instance.detach(localController);
        localController.dispose();
        return;
      }
      final engine = AudioPlayerEngine(
        collectionId: request.detail.summary.id,
        dataSource: localDataSource,
        stateStore: stateStore,
        controller: localController,
        backend: ref.read(sourceAudioPlaybackBackendFactoryProvider)?.call(),
        proxyUri: proxyUri,
        observer: observer,
        saveInterval: const Duration(seconds: 10),
        prefetchBatchSize: 1,
        prefetchLeadTime: const Duration(seconds: 30),
      );
      _controller = localController;
      _dataSource = localDataSource;
      _engine = engine;
      _screenLifecycle = SourceAudioPlaybackLifecycle(
        controller: localController,
        settings: ref.read(appSettingsProvider),
        onPreferenceChanged: _publishKeepScreenOn,
      );
      state = state.copyWith(controller: localController, clearSetupFailure: true, keepScreenOn: _screenLifecycle!.keepScreenOn);
      await engine.initialize();
    } on Object catch (error) {
      if (!_isCurrent(sessionId, generation)) return;
      localDataSource?.cancelPendingLoads();
      await localDataSource?.usage?.close();
      if (localController != null) {
        await AndroidAudioBackgroundService.instance.detach(localController);
        localController.dispose();
      }
      state = state.copyWith(
        clearController: true,
        setupFailure: AudioPlayerFailure(
          code: 'audio_service_setup_failed',
          location: '后台播放服务初始化',
          message: '后台播放服务准备失败，请重试。',
          debugDetail: _boundedServiceFailureDetail(error),
        ),
        playerPresented: false,
      );
    }
  }

  bool _isCurrent(int sessionId, int generation) => !_disposed && state.sessionId == sessionId && generation == _operationGeneration;

  void minimize(int sessionId) {
    if (_disposed || state.sessionId != sessionId) return;
    state = state.copyWith(presentation: SourceAudioPresentation.minimized, exitDecisionRequested: false);
  }

  void expand() {
    if (_disposed || !state.isActive) return;
    state = state.copyWith(presentation: SourceAudioPresentation.expanded);
  }

  /// Dismisses the choice without changing playback or the saved preference.
  void cancelExitDecision(int sessionId) {
    if (_disposed || state.sessionId != sessionId || !state.exitDecisionRequested) return;
    state = state.copyWith(exitDecisionRequested: false);
  }

  Future<void> resolveExitDecision({required int sessionId, required bool continuePlaying, required bool remember}) async {
    if (_disposed || state.sessionId != sessionId) return;
    state = state.copyWith(exitDecisionRequested: false);
    final settings = ref.read(appSettingsProvider);
    if (remember && settings.supports(AppSettingKeys.audioExitBehavior)) {
      try {
        await settings.set(AppSettingKeys.audioExitBehavior, continuePlaying ? 'continue' : 'stop');
      } on Object {
        // The immediate choice remains valid when persistence is degraded.
      }
    }
    if (_disposed || state.sessionId != sessionId) return;
    if (continuePlaying) {
      minimize(sessionId);
    } else {
      await stop(sessionId: sessionId);
    }
  }

  Future<void> _handleExitRequested(int sessionId) async {
    if (_disposed || state.sessionId != sessionId) return;
    final settings = ref.read(appSettingsProvider);
    final behavior = settings.supports(AppSettingKeys.audioExitBehavior) ? settings.get(AppSettingKeys.audioExitBehavior) : 'ask';
    if (behavior == 'continue') {
      minimize(sessionId);
    } else if (behavior == 'stop') {
      await stop(sessionId: sessionId);
    } else if (!_disposed && state.sessionId == sessionId) {
      state = state.copyWith(exitDecisionRequested: true);
    }
  }

  /// Pauses, cancels and releases the matching session before returning.
  Future<void> stop({int? sessionId}) {
    if (sessionId == null || state.sessionId == sessionId) {
      _openGeneration++;
      _openingKey = null;
      _opening = null;
    }
    return _stopCurrent(sessionId: sessionId);
  }

  Future<void> _stopCurrent({int? sessionId}) {
    final activeSessionId = state.sessionId;
    if (activeSessionId == null || (sessionId != null && activeSessionId != sessionId)) {
      return _stopFuture ?? Future<void>.value();
    }
    return _stopFuture ??= _beginStop(activeSessionId).whenComplete(() {
      _stopFuture = null;
    });
  }

  Future<void> _beginStop(int sessionId) async {
    _operationGeneration++;
    if (!_disposed && state.sessionId == sessionId) {
      state = const SourceAudioPlaybackState.inactive();
    }
    await _disposeCurrentResources();
    _completeCurrent();
  }

  Future<void> _disposeCurrentResources() async {
    resolveUsage(false);
    if (!_disposed) usagePrompt.value = null;
    final engine = _engine;
    final controller = _controller;
    final dataSource = _dataSource;
    final screenLifecycle = _screenLifecycle;
    _engine = null;
    _controller = null;
    _dataSource = null;
    _screenLifecycle = null;
    dataSource?.cancelPendingLoads();
    if (controller != null) await controller.pause();
    await dataSource?.usage?.close();
    if (engine != null) await engine.close();
    if (controller != null) {
      await AndroidAudioBackgroundService.instance.detach(controller);
    }
    screenLifecycle?.dispose();
    controller?.dispose();
  }

  void _markPresented(int sessionId) {
    if (_disposed || state.sessionId != sessionId || state.playerPresented) {
      return;
    }
    state = state.copyWith(playerPresented: true);
  }

  void _publishKeepScreenOn() {
    final lifecycle = _screenLifecycle;
    if (_disposed || lifecycle == null || !state.isActive) return;
    state = state.copyWith(keepScreenOn: lifecycle.keepScreenOn);
  }

  Future<void> setKeepScreenOn(bool enabled) => _screenLifecycle?.setKeepScreenOn(enabled) ?? Future<void>.value();

  static bool _rememberPosition(AppSettingsManager settings) =>
      settings.supports(AppSettingKeys.audioRememberPosition) ? settings.get(AppSettingKeys.audioRememberPosition) : true;

  Future<void> setRememberPosition(bool enabled) => ref.read(appSettingsProvider).set(AppSettingKeys.audioRememberPosition, enabled);

  void _completeCurrent() {
    final completion = _completion;
    _completion = null;
    if (completion != null && !completion.isCompleted) completion.complete();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final engine = _engine;
    if (engine == null) return;
    final normalized = switch (state) {
      AppLifecycleState.resumed => AudioPlayerLifecycleState.resumed,
      AppLifecycleState.inactive => AudioPlayerLifecycleState.inactive,
      AppLifecycleState.paused => AudioPlayerLifecycleState.paused,
      AppLifecycleState.hidden => AudioPlayerLifecycleState.hidden,
      AppLifecycleState.detached => AudioPlayerLifecycleState.detached,
    };
    unawaited(engine.handleLifecycle(normalized));
  }
}

String _boundedServiceFailureDetail(Object error) {
  final text = error.toString().trim();
  final detail = text.isEmpty ? error.runtimeType.toString() : text;
  return detail.length <= 512 ? detail : detail.substring(0, 512);
}

/// Observer owned by the service; it never captures page or route state.
final class _SourceAudioPlaybackServiceObserver extends AudioPlayerObserver {
  const _SourceAudioPlaybackServiceObserver({required this.service, required this.sessionId, required this.diagnostics});

  final SourceAudioPlaybackService service;
  final int sessionId;
  final DiagnosticsManager diagnostics;

  @override
  FutureOr<void> onSessionStarted(String collectionId) {
    service._markPresented(sessionId);
    recordStage('sessionStarted');
  }

  @override
  FutureOr<void> onLifecycleChanged(AudioPlayerLifecycleState state, AudioPlaybackProgress? progress) {
    recordStage('lifecycle:${state.name}');
  }

  @override
  FutureOr<void> onSessionEnded(String collectionId, AudioPlaybackProgress? progress) {
    recordStage('sessionEnded');
  }

  @override
  void onFailure(AudioPlayerFailure failure) {
    service._markPresented(sessionId);
    if (diagnostics.isClosed) return;
    try {
      diagnostics.emit(
        AppDiagnosticEvents.audioPlaybackFailure,
        attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
          'errorCode': DiagnosticValue.string(failure.code),
          'errorLocation': DiagnosticValue.string(failure.location),
          if (failure.debugDetail case final detail?) 'errorText': DiagnosticValue.string(detail),
        }),
      );
    } on Object {
      // Diagnostics are fail-open and never delay playback recovery.
    }
  }

  @override
  FutureOr<void> onOperation(AudioPlayerOperationEvent event) {
    _emitState(
      stage: event.stage,
      currentTrackId: event.currentTrackId,
      targetTrackId: event.targetTrackId,
      playbackDesired: event.playbackDesired,
      playing: event.playing,
      buffering: event.buffering,
      resourceLoading: event.resourceLoading,
      completed: event.completed,
    );
  }

  @override
  FutureOr<void> onExitRequested(AudioPlaybackProgress? progress) => service._handleExitRequested(sessionId);

  void recordStage(String stage) {
    final snapshot = service.controller?.snapshot;
    _emitState(
      stage: stage,
      currentTrackId: snapshot?.currentTrack?.id,
      playbackDesired: snapshot?.playbackDesired,
      playing: snapshot?.playing,
      buffering: snapshot?.buffering,
      resourceLoading: snapshot?.resourceLoading,
      completed: snapshot?.completed,
    );
  }

  void _emitState({
    required String stage,
    String? currentTrackId,
    String? targetTrackId,
    bool? playbackDesired,
    bool? playing,
    bool? buffering,
    bool? resourceLoading,
    bool? completed,
  }) {
    if (diagnostics.isClosed) return;
    try {
      diagnostics.emit(
        AppDiagnosticEvents.audioPlaybackState,
        attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{
          'sessionId': DiagnosticValue.int64(sessionId),
          'stage': DiagnosticValue.string(stage),
          if (currentTrackId != null) 'currentTrackId': DiagnosticValue.string(currentTrackId),
          if (targetTrackId != null) 'targetTrackId': DiagnosticValue.string(targetTrackId),
          if (playbackDesired != null) 'playbackDesired': DiagnosticValue.boolean(playbackDesired),
          if (playing != null) 'playing': DiagnosticValue.boolean(playing),
          if (buffering != null) 'buffering': DiagnosticValue.boolean(buffering),
          if (resourceLoading != null) 'resourceLoading': DiagnosticValue.boolean(resourceLoading),
          if (completed != null) 'completed': DiagnosticValue.boolean(completed),
        }),
      );
    } on Object {
      // Diagnostics are fail-open and never delay playback transitions.
    }
  }
}
