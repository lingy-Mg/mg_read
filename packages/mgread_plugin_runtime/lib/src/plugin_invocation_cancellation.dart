part of mgread_plugin_runtime;

/// Scheduling hint for browser work only. Lower indices are served first.
enum PluginInvocationPriority { foreground, adjacent, download, prefetch }

/// Caller-owned cancellation for one or more related Runtime invocations.
///
/// Cancellation is idempotent. Desktop forwards it through the negotiated wire
/// cancel frame; Android aborts the matching embedded invocation. Callers may
/// share one instance across parallel detail and catalog requests.
final class PluginInvocationCancellation {
  PluginInvocationCancellation({
    PluginInvocationPriority priority = PluginInvocationPriority.foreground,
  }) : _priority = priority;

  PluginInvocationPriority _priority;
  PluginInvocationPriority get priority => _priority;
  final Map<int, VoidCallback> _promotions = <int, VoidCallback>{};

  void promote(PluginInvocationPriority priority) {
    if (_isCancelled || priority.index >= _priority.index) return;
    _priority = priority;
    for (final listener in _promotions.values.toList()) {
      listener();
    }
  }

  /// Returns an unsubscribe callback. Promotions never restart the request.
  VoidCallback onPromote(VoidCallback listener) {
    if (_isCancelled) return () {};
    final id = ++_nextListenerId;
    _promotions[id] = listener;
    return () => _promotions.remove(id);
  }

  VoidCallback onCancel(VoidCallback listener) => _listen(listener);

  bool _isCancelled = false;
  int _nextListenerId = 0;
  final Map<int, VoidCallback> _listeners = <int, VoidCallback>{};

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    _promotions.clear();
    final listeners = List<VoidCallback>.of(_listeners.values);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  VoidCallback _listen(VoidCallback listener) {
    if (_isCancelled) {
      listener();
      return () {};
    }
    final id = ++_nextListenerId;
    _listeners[id] = listener;
    return () => _listeners.remove(id);
  }

  void _throwIfCancelled() {
    if (_isCancelled) throw _pluginInvocationCancelled;
  }
}

// Only the JS transports use browser scheduling. Native source parameters
// stay unchanged, including on hybrid installations.
Map<String, Object?> _scheduledParams(
  String method,
  Map<String, Object?> params,
  String ticket,
  PluginInvocationCancellation? cancellation,
) {
  if (cancellation == null ||
      cancellation.priority == PluginInvocationPriority.foreground ||
      !const {
        'source.search.v1',
        'source.searchSuggestions.v1',
        'source.discover.v1',
        'source.getContent.v1',
        'source.getDetail.v1',
        'source.getChapters.v1',
      }.contains(method)) {
    return params;
  }
  return {
    ...params,
    'browserTicket': ticket,
    'browserPriority': cancellation.priority.index,
  };
}

const PluginRuntimeException _pluginInvocationCancelled =
    PluginRuntimeException(
      'cancelled',
      'The Runtime capability call was cancelled.',
    );

Future<T> _awaitPluginInvocation<T>(
  Future<T> operation,
  PluginInvocationCancellation? cancellation, {
  VoidCallback? onCancel,
}) async {
  if (cancellation == null) return operation;
  cancellation._throwIfCancelled();
  final cancelled = Completer<T>();
  final raced = Future.any<T>(<Future<T>>[operation, cancelled.future]);
  final stopListening = cancellation._listen(() {
    onCancel?.call();
    if (!cancelled.isCompleted)
      cancelled.completeError(_pluginInvocationCancelled);
  });
  try {
    return await raced;
  } finally {
    stopListening();
  }
}
