part of mgread_plugin_runtime;

/// Management stays on the shared worker. Content calls go directly to each
/// initialized plugin, with one HTTP connection per call. Closing that connection
/// cancels its async work; no call IDs or separate cancellation requests cross
/// the transport. A worker boundary invalidates all registered endpoints.
extension _NativeRuntimeSupervisorTransport on _NativeRuntimeSupervisor {
  Future<_NativePluginEndpoint> _initializePlugin(
    _NativeRuntimeReady ready,
    String id,
  ) {
    return _pluginInitializations.putIfAbsent(id, () async {
      try {
        final raw = await _invokeReadyRpc(
          ready,
          method: 'plugins.native.initialize.v1',
          params: {'pluginId': id},
          timeout: _NativeRuntimeSupervisor._startupTimeout,
        );
        return _resourceEndpoints.register(raw, id);
      } on Object catch (error) {
        if (error is PluginRuntimeException &&
            error.code == 'plugin_init_failed')
          await _breakWorker(error);
        _pluginInitializations.remove(id);
        rethrow;
      }
    });
  }

  Future<Object?> _invokeRpc({
    required String method,
    required Map<String, Object?> params,
    Duration timeout = const Duration(seconds: 5),
    PluginInvocationCancellation? cancellation,
  }) async {
    cancellation?._throwIfCancelled();
    final ready = await _ensureStarted();
    if (method.startsWith('source.') ||
        method.startsWith('runtime.sourceResource.')) {
      final route = method.startsWith('runtime.sourceResource.')
          ? _SourceResourceUrl.require(params['url'] as String)
          : null;
      final id = route?.pluginId ?? params['pluginId'] as String;
      if (route != null && route.engine != PluginEngine.native)
        throw const PluginRuntimeException(
          'invalid_request',
          'Resource engine does not match its plugin.',
        );
      if (const {
        'source.discover.v1',
        'source.search.v1',
        'source.searchSuggestions.v1',
      }.contains(method)) {
        final raw = await _invokeReadyRpc(
          ready,
          method: 'plugins.list.v1',
          params: const {},
          cancellation: cancellation,
        );
        final plugins = const InstalledPluginsInvocation()._decodeResult(raw);
        final source = plugins.where((plugin) => plugin.id == id).firstOrNull;
        if (source != null && source.sourceState != 'available') {
          throw const PluginRuntimeException(
            'plugin_disabled',
            '该数据源已禁用或失效，发现和搜索不可用。',
          );
        }
      }
      final endpoint = await _awaitPluginInvocation(
        _initializePlugin(ready, id),
        cancellation,
      );
      cancellation?._throwIfCancelled();
      if (route != null) {
        return method == 'runtime.sourceResource.resolve.v1'
            ? {
                'url': route.uri
                    .replace(host: '127.0.0.1', port: endpoint.port)
                    .toString(),
              }
            : {'pluginId': id, 'request': route.request};
      }
      return _invokeReadyRpc(
        ready,
        method: method,
        params: params,
        timeout: timeout,
        cancellation: cancellation,
        endpoint: endpoint,
      );
    }
    return _invokeReadyRpc(
      ready,
      method: method,
      params: params,
      timeout: timeout,
      cancellation: cancellation,
    );
  }

  Future<Object?> _invokeReadyRpc(
    _NativeRuntimeReady ready, {
    required String method,
    required Map<String, Object?> params,
    Duration timeout = const Duration(seconds: 5),
    PluginInvocationCancellation? cancellation,
    _NativePluginEndpoint? endpoint,
  }) async {
    cancellation?._throwIfCancelled();
    if (!identical(ready, _ready))
      throw const PluginRuntimeException(
        'transport_disconnected',
        'The native worker is unavailable.',
      );
    final usePipe = endpoint == null && ready.usesStdio;
    // An independent HTTP connection lets content cancellation close it even
    // after headers. Give dial failures a shorter limit than plugin work.
    final connectTimeout = const Duration(seconds: 3);
    final client = usePipe
        ? null
        : _runtimeLoopbackTransport.createClient(
            connectionTimeout: timeout < connectTimeout
                ? timeout
                : connectTimeout,
          );
    final id = ++_invocationSequence;
    final pending = _NativeInFlight();
    _inFlight[id] = pending;
    void abort() {
      pending.request?.abort();
      client?.close(force: true);
    }

    try {
      final response =
          await _awaitPluginInvocation<Object?>(
            Future.any<Object?>([
              if (client == null)
                _sendPipeRpc(id, method, params, pending)
              else
                _postRpc(
                  client: client,
                  ready: ready,
                  method: method,
                  params: params,
                  pending: pending,
                  endpoint: endpoint,
                ),
              pending.failure.future.then<Object?>((error) => throw error),
            ]),
            cancellation,
            onCancel: abort,
          ).timeout(
            timeout,
            onTimeout: () {
              abort();
              throw PluginRuntimeException(
                'timeout',
                usePipe
                    ? 'The native control request timed out.'
                    : 'The native HTTP request timed out.',
              );
            },
          );
      return _decodeNativeRpc(response, ready, params, endpoint);
    } on PluginRuntimeException catch (error) {
      cancellation?._throwIfCancelled();
      if (identical(ready, _ready) &&
          endpoint == null &&
          const {
            'transport_disconnected',
            'timeout',
            'native_loopback_unreachable',
          }.contains(error.code)) {
        _record(
          RuntimeDiagnostic(
            code: error.code,
            level: RuntimeDiagnosticLevel.error,
            message: error.message,
          ),
        );
        await _breakWorker(error);
      }
      rethrow;
    } on Object {
      cancellation?._throwIfCancelled();
      const failure = PluginRuntimeException(
        'transport_disconnected',
        'The native control or content request failed.',
      );
      if (identical(ready, _ready) && endpoint == null)
        await _breakWorker(failure);
      throw failure;
    } finally {
      _inFlight.remove(id);
      abort();
    }
  }

  Future<Object?> _sendPipeRpc(
    int id,
    String method,
    Map<String, Object?> params,
    _NativeInFlight pending,
  ) async {
    final process = _process;
    if (process == null) {
      throw const PluginRuntimeException(
        'transport_disconnected',
        'The native worker control pipe is unavailable.',
      );
    }
    final frame = utf8.encode(
      '${jsonEncode({'id': id, 'method': method, 'params': params})}\n',
    );
    if (frame.length - 1 > _NativeRuntimeSupervisor._maxControlResponseBytes) {
      throw const PluginRuntimeException(
        'request_too_large',
        'Native request exceeds its size limit.',
      );
    }
    process.stdin.add(frame);
    return pending.pipeResponse.future;
  }

  void _handlePipeResponse(String line) {
    try {
      final message = _nativeObject(jsonDecode(line), 'control frame');
      final id = message['id'];
      if (id is! int || !message.containsKey('response')) {
        throw const FormatException('Invalid native control frame.');
      }
      final pending = _inFlight[id];
      if (pending != null && !pending.pipeResponse.isCompleted) {
        pending.pipeResponse.complete(message['response']);
      }
    } on Object {
      _failNativeInvocations(
        const PluginRuntimeException(
          'transport_disconnected',
          'The native worker returned an invalid control frame.',
        ),
      );
    }
  }

  Future<Object?> _postRpc({
    required HttpClient client,
    required _NativeRuntimeReady ready,
    required String method,
    required Map<String, Object?> params,
    required _NativeInFlight pending,
    _NativePluginEndpoint? endpoint,
  }) async {
    final uri = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: endpoint?.port ?? ready.port,
      path: endpoint == null ? '/rpc' : '/invoke',
    );
    final HttpClientRequest request;
    try {
      request = await client.postUrl(uri);
    } on SocketException {
      const failure = PluginRuntimeException(
        'native_loopback_unreachable',
        _nativeLoopbackFailureMessage,
      );
      if (endpoint != null) {
        _record(
          const RuntimeDiagnostic(
            code: 'native_loopback_unreachable',
            level: RuntimeDiagnosticLevel.error,
            message: _nativeLoopbackFailureMessage,
          ),
        );
      }
      throw failure;
    }
    pending.request = request;
    request.followRedirects = false;
    request.persistentConnection = false;
    request.headers
      ..set(
        HttpHeaders.authorizationHeader,
        'Bearer ${endpoint?.controlToken ?? ready.token}',
      )
      ..contentType = ContentType.json;
    request.write(jsonEncode({'method': method, 'params': params}));
    final response = await request.close();
    return jsonDecode(await _readNativeResponse(response));
  }

  Object? _decodeNativeRpc(
    Object? raw,
    _NativeRuntimeReady ready,
    Map<String, Object?> params,
    _NativePluginEndpoint? endpoint,
  ) {
    final envelope = _nativeObject(raw, 'Native Runtime response');
    if (!identical(ready, _ready))
      throw const PluginRuntimeException(
        'transport_disconnected',
        'Native worker generation has changed.',
      );
    if (envelope['ok'] == true && envelope.containsKey('result')) {
      if (endpoint != null) {
        final result = _nativeObject(
          envelope['result'],
          'Native source result',
        );
        if (result['pluginId'] != params['pluginId'])
          throw const PluginRuntimeException(
            'invalid_response',
            'Source result owner mismatch.',
          );
        _resourceEndpoints.validateResult(
          result,
          params['pluginId'] as String?,
        );
      }
      return envelope['result'];
    }
    if (envelope['ok'] == false) {
      final error = _nativeObject(envelope['error'], 'Native Runtime error');
      final code = error['code'], message = error['message'];
      if (code is String &&
          RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(code) &&
          message is String &&
          message.isNotEmpty &&
          message.length <= _maxStructuredDiagnosticMessageLength)
        throw PluginRuntimeException(code, message);
    }
    throw const PluginRuntimeException(
      'invalid_response',
      'Invalid native Runtime response.',
    );
  }

  Future<String> _readNativeResponse(HttpClientResponse response) async {
    if (response.contentLength >
        _NativeRuntimeSupervisor._maxControlResponseBytes)
      throw const PluginRuntimeException(
        'response_too_large',
        'Native response exceeds its size limit.',
      );
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length >
          _NativeRuntimeSupervisor._maxControlResponseBytes)
        throw const PluginRuntimeException(
          'response_too_large',
          'Native response exceeds its size limit.',
        );
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  Future<void> _onProcessExit(
    Process process,
    int exitCode,
    Completer<String> readyLine,
  ) async {
    if (!readyLine.isCompleted) {
      readyLine.completeError(
        const PluginRuntimeException(
          'runtime_exited_before_ready',
          'The native Runtime host exited before it became ready.',
        ),
      );
    }
    if (!identical(_process, process)) return;
    _process = null;
    _stopUnconfirmed = false;
    _ready = null;
    _resourceEndpoints.clear();
    _pluginInitializations.clear();
    _startup = null;
    _closeJobObject();
    if (!_disposed && !_intentionalStop) {
      const failure = PluginRuntimeException(
        'runtime_process_exited',
        'The native Runtime host exited unexpectedly.',
      );
      _record(
        const RuntimeDiagnostic(
          code: 'runtime_process_exited',
          level: RuntimeDiagnosticLevel.fatal,
          message: 'The native Runtime host exited unexpectedly.',
        ),
      );
      _failNativeInvocations(failure);
    }
    await _cancelWorkerOutput();
  }

  Future<void> _breakWorker(PluginRuntimeException failure) {
    final current = _cleanup;
    if (current != null) return current;
    late final Future<void> task;
    task = _stopWorker(failure: failure).whenComplete(() {
      if (identical(_cleanup, task)) _cleanup = null;
    });
    _cleanup = task;
    return task;
  }

  Future<void> _stopWorker({PluginRuntimeException? failure}) async {
    final process = _process;
    final job = _jobObject;
    _ready = null;
    _resourceEndpoints.clear();
    _pluginInitializations.clear();
    _startup = null;
    if (failure != null) _failNativeInvocations(failure);
    _intentionalStop = true;
    _stopUnconfirmed = true;
    try {
      if (_androidStartRequested) {
        await _NativeRuntimeSupervisor._channel
            .invokeMethod<void>('stop')
            .timeout(_NativeRuntimeSupervisor._shutdownTimeout);
        _androidStartRequested = false;
      }

      if (job != null) {
        try {
          job.close();
        } on WindowsJobObjectException catch (error) {
          _record(
            RuntimeDiagnostic(
              code: error.code,
              level: RuntimeDiagnosticLevel.error,
              message: error.message,
            ),
          );
          process?.kill();
        }
      } else {
        process?.kill();
      }
      if (process != null) {
        await process.exitCode.timeout(
          _NativeRuntimeSupervisor._shutdownTimeout,
        );
      }
      _process = null;
      _stopUnconfirmed = false;
    } on Object {
      throw const PluginRuntimeException(
        'native_stop_unconfirmed',
        'The native worker did not confirm exit; restart was stopped.',
      );
    } finally {
      _jobObject = null;
      _intentionalStop = false;
      await _cancelWorkerOutput();
    }
  }

  void _failNativeInvocations(PluginRuntimeException failure) {
    for (final pending in _inFlight.values) {
      // The waiter owns error propagation. A value also works if cleanup races
      // with attaching a listener to this request.
      if (!pending.failure.isCompleted) pending.failure.complete(failure);
      pending.request?.abort();
    }
  }

  Future<void> _cancelWorkerOutput() async {
    final stdout = _stdoutSubscription;
    final stderr = _stderrSubscription;
    _stdoutSubscription = null;
    _stderrSubscription = null;
    try {
      await Future.wait<void>([
        if (stdout != null) stdout.cancel(),
        if (stderr != null) stderr.cancel(),
      ]).timeout(_NativeRuntimeSupervisor._shutdownTimeout);
    } on TimeoutException {
      // A stuck pipe drain must not keep a confirmed process exit pending.
    }
  }

  Future<void> _restartAfterManagementChange() async {
    if (_ready != null) {
      try {
        await _invokeRpc(
          method: 'runtime.native.shutdown.v1',
          params: const <String, Object?>{},
          timeout: _NativeRuntimeSupervisor._shutdownTimeout,
        );
      } on Object {
        // A failed HTTP shutdown still requires confirmed process termination.
      }
    }
    await _stopWorker();
    await _ensureStarted();
  }
}

const _nativeLoopbackFailureMessage =
    '无法连接原生数据源的本地服务（127.0.0.1）。连接可能被系统网络过滤规则拦截。';

Stream<String> _nativeControlLines(Stream<List<int>> input) async* {
  final frame = BytesBuilder(copy: false);
  await for (final chunk in input) {
    var start = 0;
    while (start < chunk.length) {
      final newline = chunk.indexOf(10, start);
      final end = newline == -1 ? chunk.length : newline;
      if (frame.length + end - start >
          _NativeRuntimeSupervisor._maxControlResponseBytes) {
        throw const FormatException(
          'Native control frame exceeds its size limit.',
        );
      }
      frame.add(chunk.sublist(start, end));
      if (newline != -1) yield utf8.decode(frame.takeBytes());
      start = end + 1;
    }
  }
  if (frame.isNotEmpty)
    throw const FormatException('Incomplete native control frame.');
}
