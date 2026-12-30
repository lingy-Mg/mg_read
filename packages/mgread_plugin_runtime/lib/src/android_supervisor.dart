part of mgread_plugin_runtime;

const MethodChannel _androidRuntimeChannel = MethodChannel(
  'mgread_plugin_runtime/android',
);
const EventChannel _androidRuntimeProgressChannel = EventChannel(
  'mgread_plugin_runtime/android/progress',
);
const Duration _androidStartupTimeout = Duration(seconds: 30);

/// Flutter-facing Android supervisor backed by the Runtime-owned Javet host.
final class _AndroidRuntimeSupervisor
    implements _RuntimeSupervisor, _PluginUpdateStager {
  int _proxyGeneration = 0;
  Uri? _readerProxy;
  @override
  Future<void> configureNodeEnvironmentProxy(bool enabled) async {
    if (_disposed) {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime has been closed.',
      );
    }
  }

  @override
  Future<void> configurePluginHttpProxy(Uri? proxyUri) async {
    if (_disposed) {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime has been closed.',
      );
    }
    final generation = ++_proxyGeneration;
    final deadline = DateTime.now()
        .add(_androidStartupTimeout)
        .millisecondsSinceEpoch;
    final requestId =
        'dart-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${++_invocationSequence}';
    try {
      final encoded = await _androidRuntimeChannel
          .invokeMethod<String>('invoke', <String, Object?>{
            'requestId': requestId,
            'method': 'runtime.pluginHttpProxy.configure.v1',
            'params': <String, Object?>{'proxyUrl': proxyUri?.toString()},
            'deadlineUnixMs': deadline,
          })
          .timeout(
            _androidStartupTimeout,
            onTimeout: () {
              _cancelInvocation(requestId);
              throw TimeoutException(
                'The Android Runtime proxy configuration timed out.',
                _androidStartupTimeout,
              );
            },
          );
      if (encoded == null) {
        throw const PluginRuntimeException(
          'runtime_no_response',
          'The Android Runtime returned no proxy configuration result.',
        );
      }
      _started = true;
      final decoded = jsonDecode(encoded);
      if (decoded is! Map<Object?, Object?> || decoded['ok'] != true) {
        final error = decoded is Map<Object?, Object?>
            ? decoded['error']
            : null;
        final code = error is Map<Object?, Object?> && error['code'] is String
            ? error['code'] as String
            : 'invalid_response';
        throw PluginRuntimeException(
          code,
          'The Android Runtime rejected the plugin HTTP proxy setting.',
        );
      }
      final result = decoded['result'];
      if (result is! Map<Object?, Object?> ||
          result.length != 1 ||
          result['enabled'] != (proxyUri != null)) {
        throw const PluginRuntimeException(
          'invalid_response',
          'The Android Runtime returned an invalid plugin HTTP proxy result.',
        );
      }
      if (!_disposed &&
          generation == _proxyGeneration &&
          _readerProxy != proxyUri) {
        _readerProxy = proxyUri;
        await _androidRuntimeChannel.invokeMethod<void>(
          'configureReaderProxy',
          {'proxyUrl': proxyUri?.toString()},
        );
      }
    } on PluginRuntimeException {
      rethrow;
    } on PlatformException catch (error) {
      throw PluginRuntimeException(
        error.code,
        'The Android Runtime proxy configuration failed.',
      );
    } on TimeoutException {
      throw const PluginRuntimeException(
        'timeout',
        'The Android Runtime proxy configuration timed out.',
      );
    }
  }

  final StreamController<RuntimeDiagnostic> _diagnosticsController =
      StreamController<RuntimeDiagnostic>.broadcast();
  final List<RuntimeDiagnostic> _latestDiagnostics = <RuntimeDiagnostic>[];
  final StreamController<RuntimeInitializationProgress>
  _initializationController =
      StreamController<RuntimeInitializationProgress>.broadcast();
  late final StreamSubscription<dynamic> _progressSubscription =
      _androidRuntimeProgressChannel.receiveBroadcastStream().listen(
        _onNativeProgress,
        onError: (Object _, StackTrace __) {
          _recordDiagnostic(
            const RuntimeDiagnostic(
              code: 'runtime_progress_channel_failed',
              level: RuntimeDiagnosticLevel.warning,
              message: 'The Android Runtime progress channel failed.',
            ),
          );
        },
      );
  bool _disposed = false;
  bool _started = false;
  int _invocationSequence = 0;

  @override
  Stream<RuntimeDiagnostic> get diagnostics => _diagnosticsController.stream;

  @override
  Stream<RuntimeInitializationProgress> get initialization =>
      _initializationController.stream;

  @override
  Stream<DevelopmentPluginChangeBatch> get developmentChanges =>
      const Stream<DevelopmentPluginChangeBatch>.empty();

  @override
  List<RuntimeDiagnostic> get latestDiagnostics =>
      List<RuntimeDiagnostic>.unmodifiable(_latestDiagnostics);

  @override
  int get debugProcessStartCount => 0;

  @override
  Future<T> invoke<T>(
    PluginInvocation<T> invocation, {
    PluginInvocationCancellation? cancellation,
  }) async {
    if (_disposed) {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime has been closed.',
      );
    }
    // A size request can be the first Android Runtime call. Keep the normal
    // cold-start allowance for long-running filesystem measurement.
    final timeout = _started
        ? invocation._timeout
        : invocation._timeout > _androidStartupTimeout
        ? invocation._timeout
        : _androidStartupTimeout;
    final deadline = DateTime.now().add(timeout).millisecondsSinceEpoch;
    final requestId =
        'dart-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${++_invocationSequence}';
    _recordDiagnostic(
      const RuntimeDiagnostic(
        code: 'runtime_facade_invoke_started',
        level: RuntimeDiagnosticLevel.info,
        message: 'The Android Runtime capability invocation started.',
      ),
    );
    final params = invocation._wireParams;
    final scheduled = _scheduledParams(
      invocation._wireMethod,
      params,
      requestId,
      cancellation,
    );
    final unsubscribe = identical(scheduled, params)
        ? null
        : cancellation!.onPromote(() {
            _androidRuntimeChannel.invokeMethod<String>(
              'invoke',
              <String, Object?>{
                'requestId': 'promotion-${++_invocationSequence}',
                'method': 'runtime.browser.promote.v1',
                'params': {
                  'ticket': requestId,
                  'priority': cancellation.priority.index,
                },
                'deadlineUnixMs': deadline,
              },
            ).ignore();
          });
    try {
      final nativeInvocation = _androidRuntimeChannel
          .invokeMethod<String>('invoke', <String, Object?>{
            'requestId': requestId,
            'method': invocation._wireMethod,
            'params': scheduled,
            'deadlineUnixMs': deadline,
          });
      final encoded =
          await _awaitPluginInvocation(
            nativeInvocation,
            cancellation,
            onCancel: () => _cancelInvocation(requestId),
          ).timeout(
            timeout,
            onTimeout: () {
              _cancelInvocation(requestId);
              throw TimeoutException(
                'The Android Runtime capability call timed out.',
                timeout,
              );
            },
          );
      if (encoded == null) {
        throw const PluginRuntimeException(
          'runtime_no_response',
          'The Android Runtime returned no result.',
        );
      }
      // A non-null bridge payload proves the owned Runtime started, even when
      // that payload is later rejected by the typed wire decoder.
      _started = true;
      final decoded = jsonDecode(encoded);
      if (decoded is! Map<Object?, Object?>) {
        throw const PluginRuntimeException(
          'invalid_response',
          'The Android Runtime returned an invalid result.',
        );
      }
      if (decoded['ok'] != true) {
        final error = decoded['error'];
        final code = error is Map<Object?, Object?> && error['code'] is String
            ? error['code'] as String
            : 'internal';
        final message =
            error is Map<Object?, Object?> && error['message'] is String
            ? error['message'] as String
            : 'The Android Runtime rejected the request.';
        throw PluginRuntimeException(code, message);
      }
      final result = invocation._decodeResult(decoded['result']);
      _recordDiagnostic(
        const RuntimeDiagnostic(
          code: 'runtime_facade_invoke_completed',
          level: RuntimeDiagnosticLevel.info,
          message: 'The Android Runtime capability invocation completed.',
        ),
      );
      return result;
    } on PluginRuntimeException {
      _recordDiagnostic(
        const RuntimeDiagnostic(
          code: 'runtime_facade_invoke_rejected',
          level: RuntimeDiagnosticLevel.warning,
          message: 'The Android Runtime rejected a capability invocation.',
        ),
      );
      rethrow;
    } on PlatformException catch (error) {
      _recordDiagnostic(
        const RuntimeDiagnostic(
          code: 'runtime_facade_invoke_bridge_failed',
          level: RuntimeDiagnosticLevel.error,
          message: 'The Android Runtime platform bridge failed.',
        ),
      );
      throw PluginRuntimeException(
        error.code,
        'The Android Runtime platform bridge failed.',
      );
    } on TimeoutException {
      _recordDiagnostic(
        const RuntimeDiagnostic(
          code: 'runtime_facade_invoke_timeout',
          level: RuntimeDiagnosticLevel.warning,
          message: 'The Android Runtime capability invocation timed out.',
        ),
      );
      throw const PluginRuntimeException(
        'timeout',
        'The Android Runtime capability call timed out.',
      );
    } on Object {
      _recordDiagnostic(
        const RuntimeDiagnostic(
          code: 'runtime_facade_invoke_failed',
          level: RuntimeDiagnosticLevel.error,
          message: 'The Android Runtime capability invocation failed.',
        ),
      );
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime capability call failed.',
      );
    } finally {
      unsubscribe?.call();
    }
  }

  void _cancelInvocation(String requestId) {
    unawaited(
      _androidRuntimeChannel
          .invokeMethod<void>('cancelInvocation', <String, Object?>{
            'requestId': requestId,
          })
          .catchError((Object _) {}),
    );
  }

  @override
  Future<bool> pickAndImportLocalPlugin() =>
      _artifactImporter.exclusive(_pickAndImportLocalPlugin);

  Future<bool> _pickAndImportLocalPlugin() async {
    if (_disposed) {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime has been closed.',
      );
    }
    try {
      final imported = await _androidRuntimeChannel.invokeMethod<bool>(
        'pickAndImportLocalPlugin',
      );
      if (imported != true) return false;
      _started = false;
      return true;
    } on PlatformException catch (error) {
      throw PluginRuntimeException(
        error.code,
        'The Android Runtime could not import the selected plugin.',
      );
    } on Object {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime could not import the selected plugin.',
      );
    }
  }

  @override
  Future<Stream<List<int>>> exportPluginArtifact(
    PluginTransferArtifact artifact,
  ) async {
    final materialized = await materializePluginArtifact(
      PluginTransferOffer(
        developmentFingerprint: artifact.developmentFingerprint,
        developmentRevision: artifact.developmentRevision,
        format: artifact.format,
        pluginId: artifact.pluginId,
        provenance: artifact.provenance,
        version: artifact.version,
      ),
    );
    if (materialized.artifact.bytes != artifact.bytes ||
        materialized.artifact.checksum != artifact.checksum) {
      throw const PluginRuntimeException(
        'plugin_transfer_checksum_mismatch',
        'Android Runtime returned an invalid transfer artifact.',
      );
    }
    return materialized.bytes;
  }

  @override
  Future<MaterializedPluginArtifact> materializePluginArtifact(
    PluginTransferOffer offer,
  ) async {
    try {
      final metadata = await _androidRuntimeChannel
          .invokeMethod<Object?>('beginPluginTransferExport', <String, Object?>{
            'format': offer.format.name,
            'pluginId': offer.pluginId,
            'version': offer.version,
          });
      final item = _jsonObject(metadata, 'Android plugin transfer export');
      final id = item['id'];
      final bytes = item['bytes'];
      final checksum = item['checksum'];
      if (id is! String ||
          bytes is! int ||
          bytes <= 0 ||
          bytes > maxPluginTransferBytes ||
          item['format'] != offer.format.name ||
          checksum is! String ||
          !RegExp(r'^[a-f0-9]{8}$').hasMatch(checksum)) {
        if (id is String) {
          try {
            await _androidRuntimeChannel.invokeMethod<void>(
              'cancelPluginTransferExport',
              <String, Object?>{'id': id},
            );
          } on Object {
            // Preserve the stable metadata failure.
          }
        }
        throw const PluginRuntimeException(
          'plugin_transfer_checksum_mismatch',
          'Android Runtime returned an invalid transfer artifact.',
        );
      }
      final artifact = PluginTransferArtifact(
        bytes: bytes,
        developmentFingerprint: offer.developmentFingerprint,
        developmentRevision: offer.developmentRevision,
        format: offer.format,
        pluginId: offer.pluginId,
        provenance: offer.provenance,
        checksum: checksum,
        version: offer.version,
      );
      return MaterializedPluginArtifact(
        artifact: artifact,
        bytes: _readAndroidExport(id, bytes),
      );
    } on PlatformException catch (error) {
      throw PluginRuntimeException(
        error.code,
        'The Android Runtime could not export the plugin artifact.',
      );
    }
  }

  @override
  Future<PluginDevelopmentPackage> packageDevelopmentPlugin(
    String pluginId,
    String directoryPath,
  ) {
    throw const PluginRuntimeException(
      'unsupported',
      'Development source packaging is available on Windows only.',
    );
  }

  Stream<List<int>> _readAndroidExport(String id, int expectedBytes) async* {
    var received = 0;
    try {
      while (received < expectedBytes) {
        final chunk = await _androidRuntimeChannel.invokeMethod<Uint8List>(
          'readPluginTransferExportChunk',
          <String, Object?>{'id': id},
        );
        if (chunk == null ||
            chunk.isEmpty ||
            received + chunk.length > expectedBytes) {
          throw const PluginRuntimeException(
            'plugin_transfer_size_mismatch',
            'The Android Runtime transfer artifact was truncated.',
          );
        }
        received += chunk.length;
        yield chunk;
      }
      if (received != expectedBytes) {
        throw const PluginRuntimeException(
          'plugin_transfer_size_mismatch',
          'The Android Runtime transfer artifact was truncated.',
        );
      }
    } finally {
      if (received < expectedBytes) {
        await _androidRuntimeChannel.invokeMethod<void>(
          'cancelPluginTransferExport',
          <String, Object?>{'id': id},
        );
      }
    }
  }

  late final _artifactImporter = _PluginArtifactImporter(
    assertOpen: () {
      if (_disposed)
        throw const PluginRuntimeException(
          'runtime_unavailable',
          'Android Runtime is closed.',
        );
    },
    plan: (artifacts, force) => invoke(
      PluginTransferPlanInvocation(
        artifacts: artifacts,
        forceUpgradePluginIds: force,
      ),
    ),
    begin: (artifacts) =>
        _beginAndroidPluginImport(_androidRuntimeChannel, artifacts),
    verify: (batch, artifacts) =>
        invoke(_VerifyPluginImportInvocation(batch.id, artifacts)),
    publishAndRestart: (batch) async {
      await _androidRuntimeChannel.invokeMethod<void>(
        'finishPluginTransferBatch',
        {'id': batch.id},
      );
      _started = false;
    },
    cancel: (batch) => _androidRuntimeChannel.invokeMethod<void>(
      'cancelPluginTransferBatch',
      {'id': batch.id},
    ),
    publishForNextLaunch: (batch) => _androidRuntimeChannel.invokeMethod<void>(
      'stagePluginUpdateBatch',
      {'id': batch.id},
    ),
    installed: () => invoke(const InstalledPluginsInvocation()),
  );

  @override
  Future<List<PluginTransferImportResult>> importPluginArtifacts(
    List<_PluginArtifactInput> artifacts, {
    Set<String> forceUpgradePluginIds = const {},
  }) => _artifactImporter.importArtifacts(
    artifacts,
    forceUpgradePluginIds: forceUpgradePluginIds,
  );

  @override
  Future<void> importLocalPlugin(String sourcePath) =>
      _artifactImporter.exclusive(() => _importLocalPlugin(sourcePath));

  @override
  Future<List<PluginTransferImportResult>?> installPluginUpdates(
    List<_PluginArtifactInput> artifacts, {
    bool Function()? canActivate,
  }) => _artifactImporter.installUpdates(artifacts, canActivate: canActivate);

  Future<void> _importLocalPlugin(String sourcePath) async {
    if (_disposed) {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime has been closed.',
      );
    }
    try {
      await _androidRuntimeChannel.invokeMethod<void>(
        'importLocalPlugin',
        <String, Object?>{'sourcePath': sourcePath},
      );
      _started = false;
    } on PlatformException catch (error) {
      throw PluginRuntimeException(
        error.code,
        'The Android Runtime could not import the selected plugin.',
      );
    } on Object {
      throw const PluginRuntimeException(
        'runtime_unavailable',
        'The Android Runtime could not import the selected plugin.',
      );
    }
  }

  @override
  Future<void> setDevelopmentDirectory(String path) {
    throw const PluginRuntimeException(
      'unsupported',
      'Development source directories are available on Windows only.',
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _androidRuntimeChannel.invokeMethod<void>('dispose');
    await _progressSubscription.cancel();
    await _diagnosticsController.close();
    await _initializationController.close();
  }

  void _recordDiagnostic(RuntimeDiagnostic diagnostic) {
    if (_latestDiagnostics.length == _maxDiagnosticEntries) {
      _latestDiagnostics.removeAt(0);
    }
    _latestDiagnostics.add(diagnostic);
    if (!_diagnosticsController.isClosed) {
      _diagnosticsController.add(diagnostic);
    }
  }

  void _onNativeProgress(dynamic raw) {
    if (raw is! Map<Object?, Object?>) return;
    final completedBytes = raw['completedBytes'];
    final catalogState = raw['catalogState'];
    final durationMicros = raw['durationMicros'];
    final itemCount = raw['itemCount'];
    final stage = raw['stage'];
    final totalBytes = raw['totalBytes'];
    final detail = raw['detail'];
    if (completedBytes is! int ||
        stage is! String ||
        totalBytes is! int ||
        (detail != null && detail is! String) ||
        (catalogState != null && catalogState is! String) ||
        (durationMicros != null && durationMicros is! int) ||
        (itemCount != null && itemCount is! int) ||
        completedBytes < 0 ||
        totalBytes < 0 ||
        completedBytes > totalBytes && totalBytes != 0) {
      return;
    }
    final progress = RuntimeInitializationProgress.fromPlatform(
      catalogState: catalogState as String?,
      completedBytes: completedBytes,
      detail: detail as String?,
      durationMicros: durationMicros as int?,
      itemCount: itemCount as int?,
      stage: stage,
      totalBytes: totalBytes,
    );
    if (progress != null && !_initializationController.isClosed) {
      _initializationController.add(progress);
    }
  }
}
