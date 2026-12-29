/// Windows owner for browser.session.v1 and the single-page ctx.webview boundary.
///
/// One plugin owns at most one WebView2 and isolated user-data folder. Fixed
/// host scripts implement browser fetch; direct HTTP temporarily uses the
/// current browser session.
/// The new page API carries explicitly requested script bodies, raw CDP
/// commands, and JSON results; all supporting scripts and native inputs remain
/// host-owned.
/// Browser response bodies permit up to 10 MiB of UTF-8, matching the Core contract.
library;

import 'content_limits.dart';
import 'webview_cookie_transfer.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/services.dart';

part 'windows_webview_page.dart';

const _maximumRequestBytes = 1024 * 1024;
const _maximumResponseBytes = 10 * 1024 * 1024;
const _maximumTimeoutMs = 120000;
const _maximumPendingRequests = 16;
const _maximumResidentWebViews = 8;
const _pollDelay = Duration(milliseconds: 100);

/// Stable private-host failure consumed by the reverse Runtime bridge.
final class WindowsBrowserSessionException implements Exception {
  const WindowsBrowserSessionException(this.code);

  final String code;
}

/// Private reverse request surface shared by desktop and Android Node hosts.
abstract interface class RuntimeBrowserSessionHost {
  Future<Map<String, Object?>> request({
    required String jobId,
    required int deadlineUnixMs,
    required Map<String, Object?> raw,
  });
  Future<void> cancel(String jobId);
  Future<void> dispose();
}

/// Narrow native WebView2 surface. CDP commands are passed through only after
/// Runtime JSON validation.
abstract interface class WindowsBrowserPlatform {
  Future<String> create({
    required String pluginId,
    required String pluginName,
    required String profilePath,
  });
  Future<void> dispose(String sessionId);
  Future<void> dispatchMouseInput(
    String sessionId, {
    required double x,
    required double y,
    required double devicePixelRatio,
  });

  /// Observe focus without exposing text, keys or a reservation to the page.
  Future<bool> checkHiddenTarget(
    String sessionId, {
    required int targetId,
    required String action,
    double? x,
    double? y,
  });

  /// One browser action, including its release, stays on the WebView2 STA.
  Future<void> dispatchHiddenInput(
    String sessionId, {
    required String inputToken,
    required int deadlineUnixMs,
    required String method,
    required String paramsJson,
    String? releaseParamsJson,
  });
  Future<void> cancelHiddenInput(String inputToken);
  Future<String> callDevToolsProtocolMethod(
    String sessionId, {
    required String method,
    required String paramsJson,
  });
  Future<String> executeScript(String sessionId, String script);
  Future<void> insertText(String sessionId, String text);
  Future<void> dispatchKey(
    String sessionId, {
    required String key,
    required List<String> modifiers,
  });
  Future<List<Map<String, Object?>>> getCookies(String sessionId, String url);
  Future<void> hide(String sessionId);
  Future<bool> isVisible(String sessionId);
  Future<void> load(String sessionId, String url);
  Future<void> setCookie(String sessionId, Map<String, Object?> cookie);
  Future<void> show(String sessionId);
  Future<void> stop(String sessionId);
  Future<void> updateStatus(String sessionId, String status);
}

/// Method-channel adapter implemented by the package's Windows plugin.
final class MethodChannelWindowsBrowserPlatform
    implements WindowsBrowserPlatform {
  const MethodChannelWindowsBrowserPlatform();

  static const _channel = MethodChannel(
    'mgread_plugin_runtime/browser_session',
  );

  @override
  Future<String> create({
    required String pluginId,
    required String pluginName,
    required String profilePath,
  }) async {
    final value = await _channel.invokeMethod<String>(
      'create',
      <String, Object?>{
        'pluginId': pluginId,
        'pluginName': pluginName,
        'profilePath': profilePath,
      },
    );
    if (value == null || value.isEmpty)
      throw const WindowsBrowserSessionException('unsupported');
    return value;
  }

  @override
  Future<void> dispose(String sessionId) => _invoke('dispose', sessionId);

  @override
  Future<void> dispatchMouseInput(
    String sessionId, {
    required double x,
    required double y,
    required double devicePixelRatio,
  }) => _channel.invokeMethod<void>('dispatchMouseInput', <String, Object?>{
    'sessionId': sessionId,
    'x': x,
    'y': y,
    'devicePixelRatio': devicePixelRatio,
  });

  @override
  Future<bool> checkHiddenTarget(
    String sessionId, {
    required int targetId,
    required String action,
    double? x,
    double? y,
  }) async =>
      await _channel.invokeMethod<String>('checkHiddenTarget', {
        'sessionId': sessionId,
        'targetId': targetId,
        'action': action,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
      }) ==
      'true';

  @override
  Future<void> dispatchHiddenInput(
    String sessionId, {
    required String inputToken,
    required int deadlineUnixMs,
    required String method,
    required String paramsJson,
    String? releaseParamsJson,
  }) => _channel.invokeMethod<void>('dispatchHiddenInput', <String, Object?>{
    'sessionId': sessionId,
    'inputToken': inputToken,
    'deadlineUnixMs': deadlineUnixMs,
    'method': method,
    'paramsJson': paramsJson,
    if (releaseParamsJson != null) 'releaseParamsJson': releaseParamsJson,
  });

  @override
  Future<void> cancelHiddenInput(String inputToken) async {
    await _channel.invokeMethod<bool>('cancelHiddenInput', {
      'inputToken': inputToken,
    });
  }

  @override
  Future<void> insertText(String sessionId, String text) =>
      _channel.invokeMethod<void>('insertText', <String, Object?>{
        'sessionId': sessionId,
        'text': text,
      });

  @override
  Future<void> dispatchKey(
    String sessionId, {
    required String key,
    required List<String> modifiers,
  }) => _channel.invokeMethod<void>('dispatchKey', <String, Object?>{
    'sessionId': sessionId,
    'key': key,
    'modifiers': modifiers,
  });

  @override
  Future<String> callDevToolsProtocolMethod(
    String sessionId, {
    required String method,
    required String paramsJson,
  }) async {
    final value = await _channel.invokeMethod<String>(
      'callDevToolsProtocolMethod',
      <String, Object?>{
        'sessionId': sessionId,
        'method': method,
        'paramsJson': paramsJson,
      },
    );
    if (value == null)
      throw const WindowsBrowserSessionException('plugin_execution_failed');
    return value;
  }

  @override
  Future<String> executeScript(String sessionId, String script) async {
    final value = await _channel.invokeMethod<String>(
      'executeScript',
      <String, Object?>{'sessionId': sessionId, 'script': script},
    );
    if (value == null)
      throw const WindowsBrowserSessionException('plugin_execution_failed');
    return value;
  }

  @override
  Future<List<Map<String, Object?>>> getCookies(
    String sessionId,
    String url,
  ) async {
    final value = await _channel.invokeListMethod<Object?>(
      'getCookies',
      <String, Object?>{'sessionId': sessionId, 'url': url},
    );
    return <Map<String, Object?>>[
      for (final item in value ?? const <Object?>[])
        if (item is Map<Object?, Object?>)
          <String, Object?>{
            for (final entry in item.entries)
              if (entry.key is String) entry.key! as String: entry.value,
          },
    ];
  }

  @override
  Future<void> hide(String sessionId) => _invoke('hide', sessionId);

  @override
  Future<bool> isVisible(String sessionId) async =>
      await _channel.invokeMethod<bool>('isVisible', <String, Object?>{
        'sessionId': sessionId,
      }) ==
      true;

  @override
  Future<void> load(String sessionId, String url) =>
      _channel.invokeMethod<void>('load', <String, Object?>{
        'sessionId': sessionId,
        'url': url,
      });

  @override
  Future<void> setCookie(String sessionId, Map<String, Object?> cookie) =>
      _channel.invokeMethod<void>('setCookie', <String, Object?>{
        'sessionId': sessionId,
        'cookie': cookie,
      });

  @override
  Future<void> show(String sessionId) => _invoke('show', sessionId);

  @override
  Future<void> stop(String sessionId) => _invoke('stop', sessionId);

  @override
  Future<void> updateStatus(String sessionId, String status) =>
      _channel.invokeMethod<void>('updateStatus', <String, Object?>{
        'sessionId': sessionId,
        'status': status,
      });

  Future<void> _invoke(String method, String sessionId) => _channel
      .invokeMethod<void>(method, <String, Object?>{'sessionId': sessionId});
}

/// Bounded Windows browser-session host used only by the desktop Supervisor.
final class WindowsBrowserSessionHost implements RuntimeBrowserSessionHost {
  WindowsBrowserSessionHost(
    this._dataRoot, {
    WindowsBrowserPlatform platform =
        const MethodChannelWindowsBrowserPlatform(),
    HttpClient Function()? httpClientFactory,
    DateTime Function()? clock,
  }) : _platform = platform,
       _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _clock = clock ?? DateTime.now;

  final Directory _dataRoot;
  final WindowsBrowserPlatform _platform;
  final HttpClient Function() _httpClientFactory;
  final DateTime Function() _clock;
  final Map<String, _WindowsBrowserJob> _jobs = <String, _WindowsBrowserJob>{};
  final Map<String, _WindowsBrowserSession> _sessions =
      <String, _WindowsBrowserSession>{};
  final Map<String, _WindowsCreation> _creating = {};
  final Set<String> _debugPinnedPlugins = {};
  final Set<String> _cookieEditors = {};
  static const _mobileSource = 'org.mgread.hgeme';
  static const _mobileAgent =
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/152.0.0.0 Mobile Safari/537.36';
  int _reserved = 0;
  Completer<void>? _poolChanged;
  bool _disposed = false;

  // The Flutter facade alone can initiate a transfer. Reserve the normal
  // source profile for each native batch, releasing it for site verification.
  WebViewCookieTransfer siteCookies(String id, String name, Uri site) {
    Future<T> batch<T>(Future<T> Function(String) run) async {
      if (_disposed || _hasWork(id) || _debugPinnedPlugins.contains(id))
        throw CookieTransferFailure.busy;
      _cookieEditors.add(id);
      try {
        final session = await _sessionFor(id, name);
        if ((session.reservation != null &&
                session.reservedUntil > _clock().millisecondsSinceEpoch) ||
            await _platform.isVisible(session.sessionId)) {
          throw CookieTransferFailure.busy;
        }
        if (_disposed || !identical(_sessions[id], session))
          throw CookieTransferFailure.unavailable;
        return await run(session.sessionId);
      } finally {
        _cookieEditors.remove(id);
        _wakePool();
      }
    }

    return WebViewCookieTransfer(
      site,
      () => batch((key) => _platform.getCookies(key, site.toString())),
      (items) => batch((key) async {
        for (final item in items) {
          await _platform.setCookie(key, item);
        }
      }),
    );
  }

  @override
  Future<Map<String, Object?>> request({
    required String jobId,
    required int deadlineUnixMs,
    required Map<String, Object?> raw,
  }) async {
    if (_disposed) throw const WindowsBrowserSessionException('unsupported');
    final operation = raw['operation'];
    final page =
        operation == 'debug' ||
            (operation is String && operation.startsWith('page.'))
        ? _WindowsPageRequest.parse(raw)
        : null;
    final request = page == null
        ? _WindowsBrowserRequest.parse(raw)
        : _WindowsBrowserRequest.pagePlaceholder(page);
    if (_cookieEditors.contains(request.pluginId)) {
      throw const WindowsBrowserSessionException('interaction_required');
    }
    final control = const {
      'page.close',
      'page.release',
      'page.show',
      'page.hide',
      'debug',
    }.contains(operation);
    if (_jobs.containsKey(jobId) ||
        (!control && _jobs.length >= _maximumPendingRequests)) {
      throw const WindowsBrowserSessionException('overloaded');
    }
    var operationDeadline = _clock().millisecondsSinceEpoch + request.timeoutMs;
    // Bound the timer itself. A stalled native callback may never reach the
    // ownership check after await, leaving the next reservation locked out.
    if (page != null && page.headless && operation != 'page.open') {
      final owner = _sessions[page.pluginId];
      if (owner != null &&
          owner.headless &&
          owner.reservation == page.reservation &&
          owner.reservedUntil < operationDeadline) {
        operationDeadline = owner.reservedUntil;
      }
    }
    final job = _WindowsBrowserJob(
      jobId,
      deadlineUnixMs < operationDeadline ? deadlineUnixMs : operationDeadline,
      request,
      raw['background'] == true || page?.headless == true,
    );
    _check(job);
    _jobs[jobId] = job;
    // Even a stalled native callback must not hold the ordinary slot after a
    // cancellation or expiry. Every continuation checks the original owner
    // before the next side effect. Close can run while creation is pending.
    final timer = Timer(
      Duration(milliseconds: _remaining(job)),
      () => _abort(job, 'timeout'),
    );
    try {
      final result = await Future.any<Map<String, Object?>>([
        page != null ? _requestPage(job, page) : _requestLegacy(job),
        job.abort.future.then(
          (code) => throw WindowsBrowserSessionException(code),
        ),
      ]);
      _check(job);
      return result;
    } on WindowsBrowserSessionException {
      rethrow;
    } on MissingPluginException {
      throw const WindowsBrowserSessionException('unsupported');
    } on PlatformException catch (error) {
      _check(job);
      const allowed = {
        'cancelled',
        'interaction_required',
        'overloaded',
        'plugin_execution_failed',
        'timeout',
        'unsupported',
      };
      throw WindowsBrowserSessionException(
        allowed.contains(error.code) ? error.code : 'plugin_execution_failed',
      );
    } on TimeoutException {
      _abort(job, 'timeout');
      throw const WindowsBrowserSessionException('timeout');
    } on Object {
      _check(job);
      throw const WindowsBrowserSessionException('plugin_execution_failed');
    } finally {
      timer.cancel();
      _jobs.remove(jobId);
      job.client?.close(force: true);
      _release(job);
      _wakePool();
    }
  }

  Future<Map<String, Object?>> _requestLegacy(_WindowsBrowserJob job) async {
    final request = job.request;
    final http = request.transport == 'http';
    final visible = request.presentation == 'visible';
    if ((job.background && visible) ||
        (request.operation == 'interaction' &&
            request.action != 'coordinates' &&
            !visible)) {
      throw const WindowsBrowserSessionException('interaction_required');
    }
    var session = await _sessionFor(request.pluginId, request.pluginId);
    _bind(job, session, exclusive: !http);
    // Session HTTP only consults this profile. It never navigates, changes
    // presentation or stops the user's page, even on cancellation.
    if (http) return _httpFetch(job, session);
    await _guardBackground(job, session);
    _check(job);
    if (visible) {
      try {
        await _platform.show(session.sessionId);
      } on PlatformException catch (error) {
        if (error.code != 'unsupported') rethrow;
        _check(job);
        _release(job);
        _sessions.remove(request.pluginId);
        session = await _sessionFor(request.pluginId, request.pluginId);
        _bind(job, session, exclusive: true);
        await _platform.show(session.sessionId);
      }
    }
    _check(job);
    await _navigate(job, session, request.url, expectedOrigin: request.origin);
    _check(job);
    if (request.operation == 'interaction') return _interact(job, session);
    if (request.transport == 'html') return _pageHtml(job, session);
    return _webViewFetch(job, session);
  }

  void _bind(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session, {
    required bool exclusive,
  }) {
    _check(job);
    if (!identical(_sessions[session.pluginId], session)) {
      throw const WindowsBrowserSessionException('cancelled');
    }
    if (exclusive && session.activeJobId != null) {
      throw const WindowsBrowserSessionException('overloaded');
    }
    if (exclusive) session.activeJobId = job.id;
    session.lastUsedAt = _clock();
    job.session = session;
  }

  Future<void> _guardBackground(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
  ) async {
    if (job.background &&
        (_debugPinnedPlugins.contains(session.pluginId) ||
            await _platform.isVisible(session.sessionId))) {
      throw const WindowsBrowserSessionException('interaction_required');
    }
    _check(job);
  }

  void _release(_WindowsBrowserJob job) {
    final session = job.session;
    if (session != null && session.activeJobId == job.id) {
      if (job.navigating) _platform.stop(session.sessionId).ignore();
      if (job.scriptStarted) _expirePageScriptResult(session, job.id).ignore();
      session.activeJobId = null;
    }
    job.session = null;
  }

  void _abort(_WindowsBrowserJob job, String code) {
    if (job.abort.isCompleted) return;
    job.error = code;
    job.abort.complete(code);
    final token = job.pendingInput;
    if (token != null) _platform.cancelHiddenInput(token).ignore();
    job.client?.close(force: true);
    final pluginId = job.request.pluginId;
    if (!_hasWork(pluginId)) _creating[pluginId]?.abandoned = true;
    _release(job);
  }

  @override
  Future<void> cancel(String jobId) async {
    final job = _jobs[jobId];
    if (job != null) _abort(job, 'cancelled');
  }

  // Logout has already revoked this random profile. WebView2 can hold its
  // files briefly after disposal, so retry only this exact account directory.
  Future<void> _removeAccountProfile(String pluginId) async {
    if (!RegExp(r'^mgaccount_[a-f0-9]{32}$').hasMatch(pluginId)) return;
    final directory = Directory.fromUri(
      _dataRoot.uri.resolve('browser-profiles/$pluginId/'),
    );
    for (final delay in [0, 150, 350, 800, 1500]) {
      if (delay > 0) await Future<void>.delayed(Duration(milliseconds: delay));
      try {
        if (await directory.exists()) await directory.delete(recursive: true);
        return;
      } on FileSystemException {
        // A failed cleanup never grants access to this profile again.
      }
    }
  }

  Future<void> _closePage(String pluginId, {String? except}) async {
    _creating[pluginId]?.abandoned = true;
    _debugPinnedPlugins.remove(pluginId);
    for (final job in _jobs.values) {
      if (job.request.pluginId == pluginId && job.id != except)
        _abort(job, 'cancelled');
    }
    final session = _sessions.remove(pluginId);
    if (session != null) await _platform.dispose(session.sessionId);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final job in _jobs.values) {
      _abort(job, 'cancelled');
    }
    for (final pending in _creating.values) {
      pending.abandoned = true;
    }
    final sessions = _sessions.values.toList();
    _sessions.clear();
    _debugPinnedPlugins.clear();
    await Future.wait([
      for (final session in sessions) _platform.dispose(session.sessionId),
    ]);
  }

  bool _hasWork(String pluginId) =>
      _cookieEditors.contains(pluginId) ||
      _jobs.values.any(
        (job) => job.request.pluginId == pluginId && job.error == null,
      );

  bool _canEvict(_WindowsBrowserSession session) =>
      !_hasWork(session.pluginId) &&
      !_debugPinnedPlugins.contains(session.pluginId) &&
      (session.reservation == null ||
          session.reservedUntil <= _clock().millisecondsSinceEpoch);

  // A release can free an idle reservation without completing any of the
  // jobs that were active when a creator started waiting.
  void _wakePool() {
    final waiters = _poolChanged;
    _poolChanged = null;
    waiters?.complete();
  }

  Future<_WindowsBrowserSession> _sessionFor(
    String pluginId,
    String pluginName,
  ) async {
    final existing = _sessions[pluginId];
    if (existing != null) return existing;
    final pending = _creating[pluginId];
    if (pending != null && !pending.abandoned) return pending.result;

    final creation = _WindowsCreation();
    _creating[pluginId] = creation;
    // Native create may reuse a plugin's existing HWND. Wait for disposal
    // of an abandoned creation for this plugin only, never another source.
    creation.result = _createSession(creation, pluginId, pluginName, pending)
        .whenComplete(() {
          if (identical(_creating[pluginId], creation))
            _creating.remove(pluginId);
        });
    return creation.result;
  }

  Future<_WindowsBrowserSession> _createSession(
    _WindowsCreation creation,
    String pluginId,
    String pluginName,
    _WindowsCreation? previous,
  ) async {
    if (previous != null) {
      try {
        await previous.result;
      } on Object {
        /* previous owner failed */
      }
    }
    _checkCreation(creation);
    // Reserve before yielding to native creation, so a burst cannot exceed
    // the resident cap. A full pool waits only for an existing owner.
    while (_sessions.length + _reserved >= _maximumResidentWebViews) {
      // Subscribe before asynchronous visibility checks to avoid losing a
      // release between taking the candidate snapshot and starting to wait.
      final changed = _poolChanged ??= Completer<void>();
      final now = _clock().millisecondsSinceEpoch;
      int? nextExpiry;
      for (final session in _sessions.values) {
        if (session.reservation != null &&
            session.reservedUntil > now &&
            (nextExpiry == null || session.reservedUntil < nextExpiry)) {
          nextExpiry = session.reservedUntil;
        }
      }
      final idle = _sessions.values.where(_canEvict).toList()
        ..sort((a, b) => a.lastUsedAt.compareTo(b.lastUsedAt));
      bool reclaimed = false;
      for (final session in idle) {
        final visible = await _platform.isVisible(session.sessionId);
        _checkCreation(creation);
        if (visible ||
            !_canEvict(session) ||
            !identical(_sessions[session.pluginId], session))
          continue;
        _sessions.remove(session.pluginId);
        _reserved++;
        try {
          await _platform.dispose(session.sessionId);
        } finally {
          _reserved--;
          _wakePool();
        }
        reclaimed = true;
        break;
      }
      if (!reclaimed) {
        if (_sessions.length + _reserved < _maximumResidentWebViews) break;
        if (changed.isCompleted) continue;
        final hasOwner = _jobs.values.any(
          (j) =>
              j.session != null ||
              _creating[j.request.pluginId]?.reserved == true,
        );
        if (!hasOwner) throw const WindowsBrowserSessionException('overloaded');
        // No host call is required between withPage commands. Expiry must
        // wake a waiting source even if a different page stays busy.
        final timer = nextExpiry == null
            ? null
            : Timer(
                Duration(
                  milliseconds: nextExpiry - _clock().millisecondsSinceEpoch,
                ),
                _wakePool,
              );
        try {
          await changed.future;
        } finally {
          timer?.cancel();
        }
      }
      _checkCreation(creation);
    }
    _checkCreation(creation);
    _reserved++;
    creation.reserved = true;
    try {
      final profile = Directory(
        '${_dataRoot.path}${Platform.pathSeparator}browser-profiles${Platform.pathSeparator}$pluginId',
      );
      await profile.create(recursive: true);
      _checkCreation(creation);
      final sessionId = await _platform.create(
        pluginId: pluginId,
        pluginName: pluginName,
        profilePath: profile.path,
      );
      try {
        _checkCreation(creation);
        if (pluginId == _mobileSource) {
          // Set the phone profile before publishing the session, including
          // sessions created for a cookie import before the first navigation.
          await _platform.callDevToolsProtocolMethod(
            sessionId,
            method: 'Emulation.setUserAgentOverride',
            paramsJson: jsonEncode({
              'userAgent': _mobileAgent,
              'userAgentMetadata': {
                'platform': 'Android',
                'platformVersion': '10.0.0',
                'architecture': '',
                'model': '',
                'mobile': true,
              },
            }),
          );
          _checkCreation(creation);
          await _platform.callDevToolsProtocolMethod(
            sessionId,
            method: 'Emulation.setDeviceMetricsOverride',
            paramsJson: jsonEncode({
              'width': 390,
              'height': 0,
              'deviceScaleFactor': 1,
              'mobile': true,
              'screenWidth': 390,
            }),
          );
          _checkCreation(creation);
        }
      } catch (_) {
        await _platform.dispose(sessionId);
        rethrow;
      }
      final session = _WindowsBrowserSession(
        pluginId,
        pluginName,
        sessionId,
        _clock(),
      );
      _sessions[pluginId] = session;
      return session;
    } finally {
      creation.reserved = false;
      _reserved--;
      _wakePool();
    }
  }

  void _checkCreation(_WindowsCreation creation) {
    if (_disposed || creation.abandoned)
      throw const WindowsBrowserSessionException('cancelled');
  }

  Future<Map<String, Object?>> _webViewFetch(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
  ) async {
    final response = await _runPageScript(job, session, _fetchScript(job));
    return <String, Object?>{...response, 'version': 1};
  }

  Future<Map<String, Object?>> _interact(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
  ) async {
    _check(job);
    final raw = await _platform.executeScript(
      session.sessionId,
      _interactionTargetScript(job.request),
    );
    _check(job);
    final result = _decodeScriptObject(raw);
    if (result == null ||
        result['accepted'] != true ||
        result['action'] != job.request.action) {
      throw const WindowsBrowserSessionException('plugin_execution_failed');
    }
    if (job.request.action == 'coordinates') {
      return <String, Object?>{...result, 'version': 1};
    }
    final x = _finiteNumber(result['x']);
    final y = _finiteNumber(result['y']);
    final devicePixelRatio = _finiteNumber(result['devicePixelRatio']);
    if (x == null ||
        y == null ||
        devicePixelRatio == null ||
        devicePixelRatio <= 0) {
      throw const WindowsBrowserSessionException('plugin_execution_failed');
    }
    await _platform.dispatchMouseInput(
      session.sessionId,
      x: x,
      y: y,
      devicePixelRatio: devicePixelRatio,
    );
    _check(job);
    if (job.request.action == 'native-input') {
      await _platform.insertText(session.sessionId, job.request.text!);
      _check(job);
    }
    return <String, Object?>{
      'accepted': true,
      'action': job.request.action,
      'version': 1,
    };
  }

  Future<Map<String, Object?>> _httpFetch(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
  ) async {
    final request = job.request;
    final cookieValues = await _platform.getCookies(
      session.sessionId,
      request.url,
    );
    _check(job);
    final cookie = cookieValues
        .where((value) => value['name'] is String && value['value'] is String)
        .map((value) => '${value['name']}=${value['value']}')
        .join('; ');
    final userAgentRaw = await _platform.executeScript(
      session.sessionId,
      'navigator.userAgent',
    );
    _check(job);
    final decodedUserAgent = jsonDecode(userAgentRaw);
    if (decodedUserAgent is! String || decodedUserAgent.isEmpty) {
      throw const WindowsBrowserSessionException('plugin_execution_failed');
    }
    var url = Uri.parse(request.url);
    var method = request.method;
    var body = request.body;
    final client = _httpClientFactory()
      ..connectionTimeout = Duration(milliseconds: _remaining(job))
      ..autoUncompress = true;
    job.client = client;
    for (var redirect = 0; redirect <= 5; redirect += 1) {
      _check(job);
      final outbound = await client
          .openUrl(method, url)
          .timeout(Duration(milliseconds: _remaining(job)));
      _check(job);
      outbound.followRedirects = false;
      outbound.headers.set(HttpHeaders.userAgentHeader, decodedUserAgent);
      if (cookie.isNotEmpty)
        outbound.headers.set(HttpHeaders.cookieHeader, cookie);
      for (final entry in request.headers.entries) {
        outbound.headers.set(entry.key, entry.value);
      }
      if (method == 'POST') outbound.write(body ?? '');
      final response = await outbound.close().timeout(
        Duration(milliseconds: _remaining(job)),
      );
      for (final value
          in response.headers[HttpHeaders.setCookieHeader] ??
              const <String>[]) {
        _check(job);
        await _storeCookie(session, url, value);
      }
      if (<int>{301, 302, 303, 307, 308}.contains(response.statusCode) &&
          redirect < 5) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null) {
          return _finishHttpResponse(job, response, url, decodedUserAgent);
        }
        final next = url.resolve(location);
        if (_origin(next.toString()) != request.origin) {
          throw const WindowsBrowserSessionException('plugin_execution_failed');
        }
        url = next;
        if (response.statusCode == 303 ||
            ((response.statusCode == 301 || response.statusCode == 302) &&
                method == 'POST')) {
          method = 'GET';
          body = null;
        }
        await response.drain<void>();
        continue;
      }
      return _finishHttpResponse(job, response, url, decodedUserAgent);
    }
    throw const WindowsBrowserSessionException('plugin_execution_failed');
  }

  Future<Map<String, Object?>> _pageHtml(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
  ) async {
    _log(
      'browser_session_fetch_start plugin_id=${job.request.pluginId} phase=html',
    );
    final value = _decodeScriptObject(
      await _platform.executeScript(session.sessionId, _pageHtmlScript(job)),
    );
    if (value == null || value['ok'] != true) {
      final code = value?['code'];
      throw WindowsBrowserSessionException(
        code is String ? code : 'plugin_execution_failed',
      );
    }
    final response = _stringMap(value['response']);
    _log(
      'browser_session_fetch_complete plugin_id=${job.request.pluginId} phase=html',
    );
    return <String, Object?>{...response, 'version': 1};
  }

  Future<Map<String, Object?>> _finishHttpResponse(
    _WindowsBrowserJob job,
    HttpClientResponse response,
    Uri finalUrl,
    String sessionUserAgent,
  ) async {
    final result = await _httpResponse(
      job,
      response,
      finalUrl,
      sessionUserAgent,
    );
    return result;
  }

  Future<Map<String, Object?>> _httpResponse(
    _WindowsBrowserJob job,
    HttpClientResponse response,
    Uri finalUrl,
    String sessionUserAgent,
  ) async {
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > job.request.maxResponseBytes) {
        throw const WindowsBrowserSessionException('overloaded');
      }
      _check(job);
    }
    final contentType = response.headers.contentType;
    final body = contentType?.charset?.toLowerCase() == 'iso-8859-1'
        ? latin1.decode(bytes)
        : utf8.decode(bytes, allowMalformed: true);
    final headers = <String, String>{};
    for (final name in const <String>[
      'cache-control',
      'content-type',
      'etag',
      'expires',
      'last-modified',
    ]) {
      final value = response.headers.value(name);
      if (value != null && value.length <= 1024) headers[name] = value;
    }
    return <String, Object?>{
      'version': 1,
      'status': response.statusCode,
      'finalUrl': finalUrl.toString(),
      'headers': headers,
      'body': body,
      // This is intentionally the only session identity value made available
      // to a source. It lets a resource proxy retain the exact WebView UA;
      // cookies and verification credentials never leave this host.
      'sessionUserAgent': sessionUserAgent,
    };
  }

  Future<void> _storeCookie(
    _WindowsBrowserSession session,
    Uri url,
    String raw,
  ) async {
    try {
      final cookie = Cookie.fromSetCookieValue(raw);
      await _platform.setCookie(session.sessionId, <String, Object?>{
        'name': cookie.name,
        'value': cookie.value,
        'domain': cookie.domain ?? url.host,
        'path': cookie.path ?? '/',
        'expires': cookie.expires?.millisecondsSinceEpoch,
        'httpOnly': cookie.httpOnly,
        'secure': cookie.secure,
      });
    } on Object {
      // An invalid Set-Cookie does not invalidate an otherwise valid response.
    }
  }

  void _check(_WindowsBrowserJob job) {
    final error = job.error;
    if (error != null) throw WindowsBrowserSessionException(error);
    if (_remaining(job) <= 0) {
      _abort(job, 'timeout');
      throw const WindowsBrowserSessionException('timeout');
    }
    final session = job.session;
    if (session != null && !identical(_sessions[session.pluginId], session)) {
      throw const WindowsBrowserSessionException('cancelled');
    }
  }

  int _remaining(_WindowsBrowserJob job) =>
      job.deadlineUnixMs - _clock().millisecondsSinceEpoch;

  void _log(String message) =>
      developer.log(message, name: 'MgReadWindowsBrowser');
}

final class _WindowsBrowserRequest {
  const _WindowsBrowserRequest({
    required this.action,
    required this.body,
    required this.headers,
    required this.interaction,
    required this.maxResponseBytes,
    required this.method,
    required this.pluginId,
    required this.presentation,
    required this.sessionKey,
    required this.timeoutMs,
    required this.transport,
    required this.url,
    required this.origin,
    required this.operation,
    required this.selector,
    required this.text,
  });

  final String action;
  final String? body;
  final Map<String, String> headers;
  final String interaction;
  final int maxResponseBytes;
  final String method;
  final String pluginId;
  final String presentation;
  final String sessionKey;
  final int timeoutMs;
  final String transport;
  final String url;
  final String origin;
  final String operation;
  final String selector;
  final String? text;

  factory _WindowsBrowserRequest.pagePlaceholder(_WindowsPageRequest request) =>
      _WindowsBrowserRequest(
        action: '',
        body: null,
        headers: const <String, String>{},
        interaction: 'silent',
        maxResponseBytes: _maximumResponseBytes,
        method: 'GET',
        pluginId: request.pluginId,
        presentation: 'hidden',
        sessionKey: '',
        timeoutMs: request.timeoutMs,
        transport: 'webview',
        url: request.url ?? 'https://invalid.example/',
        origin: 'https://invalid.example',
        operation: request.operation,
        selector: '',
        text: request.text,
      );

  static _WindowsBrowserRequest parse(Map<String, Object?> value) {
    if (utf8.encode(jsonEncode(value)).length > _maximumRequestBytes ||
        value['version'] != 1)
      _invalid();
    final pluginId = _required(value, 'pluginId', 160);
    final sessionKey = _required(value, 'sessionKey', 64);
    if (!RegExp(r'^[a-z0-9]+(?:[._-][a-z0-9]+)+$').hasMatch(pluginId) ||
        !RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(sessionKey))
      _invalid();
    final url = _required(
      value,
      'url',
      RuntimeContentLimits.upstreamUrlCharacters,
    );
    final origin = _origin(url);
    final operation = value['operation'] is String
        ? value['operation']! as String
        : 'request';
    if (operation == 'interaction') {
      final action = _required(value, 'action', 16);
      final presentation = _required(value, 'presentation', 7);
      final timeoutMs = value['timeoutMs'];
      final selector = _required(value, 'selector', 512);
      final text = value['text'];
      if (!const <String>{
            'coordinates',
            'native-input',
            'control-click',
          }.contains(action) ||
          !const <String>{'hidden', 'visible'}.contains(presentation) ||
          timeoutMs is! int ||
          timeoutMs < 1 ||
          timeoutMs > _maximumTimeoutMs ||
          (action == 'native-input' &&
              (text is! String || text.length > 16 * 1024)) ||
          (action != 'native-input' && text != null))
        _invalid();
      return _WindowsBrowserRequest(
        action: action,
        body: null,
        headers: <String, String>{},
        interaction: 'allow',
        maxResponseBytes: 1,
        method: 'GET',
        operation: operation,
        pluginId: pluginId,
        presentation: presentation,
        selector: selector,
        sessionKey: sessionKey,
        text: text as String?,
        timeoutMs: timeoutMs,
        transport: 'webview',
        url: url,
        origin: origin,
      );
    }
    if (operation != 'request') _invalid();
    final method = _required(value, 'method', 4);
    final interaction = _required(value, 'interaction', 8);
    final presentation = _required(value, 'presentation', 7);
    final transport = _required(value, 'transport', 7);
    final timeoutMs = value['timeoutMs'];
    final maxResponseBytes = value['maxResponseBytes'];
    final body = value['body'];
    if (!const <String>{'GET', 'POST'}.contains(method) ||
        !const <String>{'allow', 'silent'}.contains(interaction) ||
        !const <String>{'hidden', 'visible'}.contains(presentation) ||
        !const <String>{'html', 'http', 'webview'}.contains(transport) ||
        timeoutMs is! int ||
        timeoutMs < 1 ||
        timeoutMs > _maximumTimeoutMs ||
        maxResponseBytes is! int ||
        maxResponseBytes < 1 ||
        maxResponseBytes > _maximumResponseBytes ||
        (body != null && body is! String) ||
        (method == 'GET' && body != null))
      _invalid();
    final headers = _headers(value['headers'], origin);
    return _WindowsBrowserRequest(
      action: '',
      body: body as String?,
      headers: headers,
      interaction: interaction,
      maxResponseBytes: maxResponseBytes,
      method: method,
      pluginId: pluginId,
      presentation: presentation,
      sessionKey: sessionKey,
      timeoutMs: timeoutMs,
      transport: transport,
      url: url,
      origin: origin,
      operation: operation,
      selector: '',
      text: null,
    );
  }

  static Map<String, String> _headers(Object? raw, String origin) {
    if (raw is! Map<Object?, Object?> || raw.length > 16) _invalid();
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final name = entry.key is String
          ? (entry.key! as String).toLowerCase()
          : '';
      final value = entry.value;
      if (!const <String>{
            'accept',
            'accept-language',
            'content-type',
            'origin',
            'referer',
          }.contains(name) ||
          value is! String ||
          value.length > 1024)
        _invalid();
      if ((name == 'origin' || name == 'referer') &&
          _origin(Uri.parse(origin).resolve(value).toString()) != origin)
        _invalid();
      result[name] = value;
    }
    return result;
  }
}

final class _WindowsBrowserSession {
  _WindowsBrowserSession(
    this.pluginId,
    this.pluginName,
    this.sessionId,
    this.lastUsedAt,
  );

  final String pluginId;
  final String pluginName;
  final String sessionId;
  String? activeJobId;
  DateTime lastUsedAt;
  bool pageOpened = false;
  int visibilityRevision = 0;
  // withPage also owns the page between host calls. A lost release is
  // bounded by the original deadline, never extended by another operation.
  String? reservation;
  int reservedUntil = 0;
  // Revoked on presentation changes, even if the user hides the window again.
  bool headless = false;
  int nextTargetId = 0;
  int nextInputId = 0;
  int? hiddenTarget;
  bool tapDelivered = false;
}

final class _WindowsCreation {
  late final Future<_WindowsBrowserSession> result;
  bool abandoned = false;
  bool reserved = false;
}

final class _WindowsBrowserJob {
  _WindowsBrowserJob(
    this.id,
    this.deadlineUnixMs,
    this.request,
    this.background,
  );

  final String id;
  final int deadlineUnixMs;
  final _WindowsBrowserRequest request;
  final bool background;
  final Completer<String> abort = Completer<String>();
  _WindowsBrowserSession? session;
  bool navigating = false;
  String? pageReservation;
  String? pendingInput;
  bool scriptStarted = false;
  String? error;
  HttpClient? client;
}
