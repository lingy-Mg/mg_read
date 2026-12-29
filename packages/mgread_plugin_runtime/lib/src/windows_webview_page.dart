part of 'windows_browser_session_host.dart';

/// Single-page ctx.webview state machine kept separate from legacy v1 HTTP flow.
/// Async page jobs use revocable realm tokens so late promises cannot leak results.
extension on WindowsBrowserSessionHost {
  Future<Map<String, Object?>> _requestPage(
    _WindowsBrowserJob job,
    _WindowsPageRequest request,
  ) async {
    final pluginId = request.pluginId;
    final operation = request.operation;
    final debug = operation == 'debug';
    final existing = _sessions[pluginId];
    if (operation == 'page.release') {
      // The release can overtake open, before a session even exists. Match
      // the explicit reservation, never unrelated HTTP or a newer owner.
      for (final pending in _jobs.values) {
        if (pending.request.pluginId == pluginId &&
            pending.pageReservation != null &&
            pending.pageReservation == request.reservation) {
          _abort(pending, 'cancelled');
        }
      }
      if (existing != null && existing.reservation == request.reservation) {
        _endHiddenPage(existing);
        existing.reservation = null;
      }
      return {};
    }
    job.pageReservation = request.reservation;
    if (job.background &&
        (request.visible ||
            operation == 'page.show' ||
            debug ||
            _debugPinnedPlugins.contains(pluginId))) {
      throw const WindowsBrowserSessionException('interaction_required');
    }
    if (operation == 'page.close') {
      if (existing != null) await _guardBackground(job, existing);
      _check(job);
      await _closePage(pluginId, except: job.id);
      if (request.clearAccount) await _removeAccountProfile(pluginId);
      return {};
    }
    if (debug && request.action == 'exit') {
      _debugPinnedPlugins.remove(pluginId);
      if (existing != null) {
        _endHiddenPage(existing);
        existing.visibilityRevision++;
        await _platform.hide(existing.sessionId);
      }
      return {'accepted': true, 'version': 1, 'action': request.action};
    }
    final opening = operation == 'page.open' || debug;
    if (!opening && (existing == null || !existing.pageOpened)) {
      throw const WindowsBrowserSessionException('unsupported');
    }
    final session = existing ?? await _sessionFor(pluginId, request.pluginName);
    final control =
        opening || operation == 'page.show' || operation == 'page.hide';
    _bind(job, session, exclusive: !control);
    final previousRevision = session.visibilityRevision;
    await _guardBackground(job, session);
    _check(job);
    if (request.headless) {
      // A hidden task never hides or takes over an existing foreground window.
      if (previousRevision != session.visibilityRevision ||
          _debugPinnedPlugins.contains(pluginId)) {
        throw const WindowsBrowserSessionException('interaction_required');
      }
      if (opening) {
        if (session.activeJobId != null) {
          throw const WindowsBrowserSessionException('overloaded');
        }
        _forgetHiddenTarget(session);
        session.visibilityRevision++;
        session.pageOpened = true;
        session.reservation = request.reservation;
        session.reservedUntil = job.deadlineUnixMs;
        session.headless = true;
        return {'input': 'headless'};
      }
      _checkHiddenOwner(job, session, request);
    }
    if (control) {
      // A refresh is also a foreground invocation. It must not take over
      // this source's visible login/verification page while the user types.
      if (pluginId == WindowsBrowserSessionHost._mobileSource &&
          operation == 'page.open' &&
          !request.visible &&
          !_debugPinnedPlugins.contains(pluginId)) {
        final visible = await _platform.isVisible(session.sessionId);
        _check(job);
        if (visible || previousRevision != session.visibilityRevision) {
          throw const WindowsBrowserSessionException('interaction_required');
        }
      }
      final revision = ++session.visibilityRevision;
      final pinned = _debugPinnedPlugins.contains(pluginId);
      final presenting =
          request.visible ||
          debug ||
          operation == 'page.show' ||
          (opening && pinned);
      _endHiddenPage(session, presenting: presenting);
      if (presenting) {
        final active = _jobs[session.activeJobId];
        if (active != null && active.background)
          _abort(active, 'interaction_required');
        final action = debug && request.action == 'enter'
            ? 'WebView 调试'
            : opening
            ? '已打开'
            : '已显示';
        await _platform.updateStatus(
          session.sessionId,
          '${request.pluginName}正在进行探测 - $action',
        );
        _check(job);
        if (revision != session.visibilityRevision)
          throw const WindowsBrowserSessionException('cancelled');
        await _platform.show(session.sessionId);
        _check(job);
        if (debug && request.action == 'enter')
          _debugPinnedPlugins.add(pluginId);
      } else if (!pinned &&
          (!opening || await _platform.isVisible(session.sessionId))) {
        _check(job);
        if (revision == session.visibilityRevision)
          await _platform.hide(session.sessionId);
      }
      _check(job);
      if (opening) session.pageOpened = true;
      if (operation == 'page.open') {
        session.reservation = request.reservation;
        session.reservedUntil = job.deadlineUnixMs;
      }
      return debug
          ? {'accepted': true, 'version': 1, 'action': request.action}
          : {};
    }
    await _platform.updateStatus(
      session.sessionId,
      '${request.pluginName}正在进行探测 - ${_pageOperationLabel(operation)}',
    );
    _check(job);
    if (request.headless) {
      _checkHiddenOwner(job, session, request);
      if (operation == 'page.click' ||
          operation == 'page.input' ||
          operation == 'page.key') {
        return _hiddenInput(job, session, request);
      }
    }
    switch (operation) {
      case 'page.navigate':
        _forgetHiddenTarget(session);
        await _navigate(job, session, request.url!);
        return {};
      case 'page.evaluate':
        return await _runPageScript(
          job,
          session,
          "const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;"
          "const value=await new AsyncFunction(${jsonEncode(request.code)}).call(window);return {value};",
        );
      case 'page.cdp':
        final raw = await _platform.callDevToolsProtocolMethod(
          session.sessionId,
          method: request.cdpMethod!,
          paramsJson: jsonEncode(request.cdpParams),
        );
        _check(job);
        _limitUtf8(raw);
        final value = jsonDecode(raw);
        if (!_isJsonValue(value)) _invalid();
        return {'value': value};
      case 'page.html':
        final result = _decodeScriptObject(
          await _platform.executeScript(
            session.sessionId,
            """(() => {const html=document.documentElement?.outerHTML??'';
              return JSON.stringify(new TextEncoder().encode(html).byteLength>$_maximumResponseBytes
                ? {error:'overloaded'} : {html});})()""",
          ),
        );
        if (result?['error'] == 'overloaded')
          throw const WindowsBrowserSessionException('overloaded');
        final html = result?['html'];
        if (html is! String) _invalid();
        _limitUtf8(html);
        return {'html': html};
      case 'page.fetch':
        return await _runPageScript(job, session, _pageFetchBody(request));
      case 'page.click':
        await _requireVisible(job, session);
        _check(job);
        await _platform.dispatchMouseInput(
          session.sessionId,
          x: request.x!,
          y: request.y!,
          // Native DPI and controller zoom are authoritative, not page script.
          devicePixelRatio: 0,
        );
        return <String, Object?>{};
      case 'page.input':
        await _requireVisible(job, session);
        _check(job);
        await _platform.insertText(session.sessionId, request.text!);
        return <String, Object?>{};
      case 'page.key':
        await _requireVisible(job, session);
        _check(job);
        await _platform.dispatchKey(
          session.sessionId,
          key: request.key!,
          modifiers: request.modifiers,
        );
        return <String, Object?>{};
      case 'page.waitText':
        final expression = request.scope == 'html'
            ? "document.documentElement?.outerHTML??''"
            : "document.documentElement?.innerText??''";
        while (true) {
          _check(job);
          final matched = jsonDecode(
            await _platform.executeScript(
              session.sessionId,
              "(() => ($expression).includes(${jsonEncode(request.text)}))()",
            ),
          );
          if (matched == true) {
            _check(job);
            final url = jsonDecode(
              await _platform.executeScript(session.sessionId, 'location.href'),
            );
            return <String, Object?>{'url': url is String ? url : ''};
          }
          await Future<void>.delayed(_pollDelay);
        }
      case 'page.getUrl':
        final url = jsonDecode(
          await _platform.executeScript(session.sessionId, 'location.href'),
        );
        return <String, Object?>{'url': url is String ? url : ''};
    }
    throw const WindowsBrowserSessionException('unsupported');
  }

  void _checkHiddenOwner(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
    _WindowsPageRequest request,
  ) {
    _check(job);
    if (!session.headless ||
        session.reservation != request.reservation ||
        session.activeJobId != job.id) {
      throw const WindowsBrowserSessionException('cancelled');
    }
    if (_clock().millisecondsSinceEpoch >= session.reservedUntil) {
      throw const WindowsBrowserSessionException('timeout');
    }
  }

  // A visibility change can end a hidden reservation between two awaits in
  // navigation, fetch or evaluation. Revoke its job before changing the view.
  void _endHiddenPage(
    _WindowsBrowserSession session, {
    bool presenting = false,
  }) {
    if (!session.headless) return;
    final active = _jobs[session.activeJobId];
    if (active != null && active.pageReservation == session.reservation) {
      _abort(active, presenting ? 'interaction_required' : 'cancelled');
    }
    _forgetHiddenTarget(session);
    session.headless = false;
    session.reservation = null;
  }

  void _forgetHiddenTarget(_WindowsBrowserSession session) {
    final id = session.hiddenTarget;
    if (id == null) return;
    session.hiddenTarget = null;
    session.tapDelivered = false;
    // Compare IDs in the document too. Late cleanup cannot erase a later tap.
    _platform
        .checkHiddenTarget(session.sessionId, targetId: id, action: 'clear')
        .ignore();
  }

  Future<void> _verifyHiddenFocus(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
    _WindowsPageRequest request,
  ) async {
    final id = session.hiddenTarget;
    if (id == null) return;
    if (!session.tapDelivered) {
      throw const WindowsBrowserSessionException('interaction_required');
    }
    // Retry observation only, never an edit. A renderer may still be
    // processing the default action of a native click.
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsedMilliseconds < 1500) {
      _checkHiddenOwner(job, session, request);
      final matched = await _platform.checkHiddenTarget(
        session.sessionId,
        targetId: id,
        action: request.operation == 'page.input' ? 'text' : 'key',
      );
      _checkHiddenOwner(job, session, request);
      if (session.hiddenTarget != id || elapsed.elapsedMilliseconds >= 1500)
        break;
      if (matched) return;
      await Future<void>.delayed(const Duration(milliseconds: 32));
    }
    throw const WindowsBrowserSessionException('interaction_required');
  }

  Future<Map<String, Object?>> _hiddenInput(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
    _WindowsPageRequest request,
  ) async {
    final String method;
    final Map<String, Object?> press;
    Map<String, Object?>? release;
    if (request.operation != 'page.click') {
      await _verifyHiddenFocus(job, session, request);
    }
    switch (request.operation) {
      case 'page.click':
        // Even failed viewport checks revoke the previous editor.
        _forgetHiddenTarget(session);
        final id = session.hiddenTarget = ++session.nextTargetId;
        final raw = await _platform.callDevToolsProtocolMethod(
          session.sessionId,
          method: 'Page.getLayoutMetrics',
          paramsJson: '{}',
        );
        _checkHiddenOwner(job, session, request);
        final metrics = jsonDecode(raw);
        final viewport = metrics is Map ? metrics['cssVisualViewport'] : null;
        if (viewport is! Map)
          throw const WindowsBrowserSessionException('unsupported');
        final width = viewport['clientWidth'];
        final height = viewport['clientHeight'];
        if (width is! num ||
            height is! num ||
            !width.isFinite ||
            !height.isFinite ||
            request.x! >= width ||
            request.y! >= height)
          _invalid();
        final captured = await _platform.checkHiddenTarget(
          session.sessionId,
          targetId: id,
          action: 'capture',
          x: request.x,
          y: request.y,
        );
        _checkHiddenOwner(job, session, request);
        if (!captured) {
          throw const WindowsBrowserSessionException('interaction_required');
        }
        method = 'Input.dispatchMouseEvent';
        final point = {
          'x': request.x,
          'y': request.y,
          'button': 'left',
          'clickCount': 1,
        };
        press = {'type': 'mousePressed', ...point, 'buttons': 1};
        release = {'type': 'mouseReleased', ...point, 'buttons': 0};
      case 'page.input':
        method = 'Input.insertText';
        press = {'text': request.text!};
      case 'page.key':
        method = 'Input.dispatchKeyEvent';
        final key = request.key!;
        final modifiers = request.modifiers;
        final event = {
          'key': key,
          'code': key,
          'windowsVirtualKeyCode': _virtualKeys[key]!,
          'modifiers':
              (modifiers.contains('alt') ? 1 : 0) |
              (modifiers.contains('control') ? 2 : 0) |
              (modifiers.contains('shift') ? 8 : 0),
        };
        press = {
          'type': key == 'Enter' ? 'keyDown' : 'rawKeyDown',
          ...event,
          if (key == 'Enter') 'text': '\r',
        };
        release = {'type': 'keyUp', ...event};
      default:
        _invalid();
    }
    // The native side checks the target HWND again and always pairs down/up.
    // No async gap in Dart between validating ownership and queuing the action.
    _checkHiddenOwner(job, session, request);
    final token = '${session.sessionId}:${++session.nextInputId}';
    job.pendingInput = token;
    try {
      await _platform.dispatchHiddenInput(
        session.sessionId,
        inputToken: token,
        deadlineUnixMs: job.deadlineUnixMs < session.reservedUntil
            ? job.deadlineUnixMs
            : session.reservedUntil,
        method: method,
        paramsJson: jsonEncode(press),
        releaseParamsJson: release == null ? null : jsonEncode(release),
      );
    } finally {
      job.pendingInput = null;
    }
    _checkHiddenOwner(job, session, request);
    if (request.operation == 'page.click') session.tapDelivered = true;
    if (request.operation == 'page.key' && request.key == 'Tab') {
      _forgetHiddenTarget(session);
    }
    return {};
  }

  Future<void> _requireVisible(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
  ) async {
    if (!await _platform.isVisible(session.sessionId)) {
      throw const WindowsBrowserSessionException('interaction_required');
    }
    _check(job);
  }

  Future<void> _navigate(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
    String url, {
    String? expectedOrigin,
  }) async {
    // WebView2 Navigate only enqueues navigation. The previous document may
    // already be complete. Accept a changed document, or a same-document
    // fragment navigation once the target URL actually changed.
    final nonce = '${job.id}:${_clock().microsecondsSinceEpoch}';
    final before = jsonDecode(
      await _platform.executeScript(
        session.sessionId,
        'window.__mgreadNavigationNonce=${jsonEncode(nonce)};location.href',
      ),
    );
    _check(job);
    job.navigating = true;
    await _platform.load(session.sessionId, url);
    while (true) {
      _check(job);
      final state = _decodeScriptObject(
        await _platform.executeScript(
          session.sessionId,
          'JSON.stringify({readyState:document.readyState,nonce:window.__mgreadNavigationNonce??null,href:location.href})',
        ),
      );
      _check(job);
      final href = state?['href'];
      if (state != null &&
          href is String &&
          (href.startsWith('https://') || href.startsWith('http://')) &&
          (state['nonce'] != nonce ||
              (before != href && href == url && Uri.parse(url).hasFragment)) &&
          (state['readyState'] == 'complete' ||
              state['readyState'] == 'interactive')) {
        job.navigating = false;
        if (expectedOrigin != null && _origin(href) != expectedOrigin)
          _invalid();
        return;
      }
      await Future<void>.delayed(_pollDelay);
    }
  }

  Future<Map<String, Object?>> _runPageScript(
    _WindowsBrowserJob job,
    _WindowsBrowserSession session,
    String body,
  ) async {
    final key = jsonEncode(job.id);
    final limit = job.request.maxResponseBytes;
    final evaluating = job.request.operation == 'page.evaluate';
    job.scriptStarted = true;
    await _platform.executeScript(session.sessionId, """(() => {
        globalThis.__mgreadPageResults??=Object.create(null);
        globalThis.__mgreadPageJobs??=Object.create(null);
        const key=$key;
        const token=new AbortController();
        globalThis.__mgreadPageJobs[key]=token;
        (async()=>{
          let json;
          const overloaded={};
          const checkSize=value=>{
            if(value.length>$limit || new TextEncoder().encode(value).byteLength>$limit) throw overloaded;
            return value;
          };
          try {
            const response=await(async()=>{$body})();
            const field='${evaluating ? 'value' : 'body'}';
            const payload=response[field];
            const textBody=!$evaluating && typeof payload==='string';
            if(textBody) checkSize(payload);
            const encoded=JSON.stringify(payload, $_strictJsonReplacer);
            if(!textBody) checkSize(encoded);
            // Reuse the exact validated JSON. Only the host creates metadata.
            delete response[field];
            const meta=JSON.stringify(response).slice(1,-1);
            json='{"ok":true,"response":{'+(meta?meta+',':'')+'"'+field+'":'+encoded+'}}';
          } catch(error) {
            json=JSON.stringify({ok:false,code:error===overloaded?'overloaded':'plugin_execution_failed'});
          }
          if(globalThis.__mgreadPageJobs?.[key]===token) {
            globalThis.__mgreadPageResults[key]=json;
          }
        })();
        return true;
      })()""");
    while (true) {
      _check(job);
      final raw = await _platform.executeScript(session.sessionId, """(() => {
          if(!globalThis.__mgreadPageJobs?.[$key])return JSON.stringify({ok:false,code:'cancelled'});
          const r=globalThis.__mgreadPageResults?.[$key];
          if(r===undefined)return null;
          delete globalThis.__mgreadPageResults[$key];
          delete globalThis.__mgreadPageJobs?.[$key];
          return r;
        })()""");
      final encoded = jsonDecode(raw);
      if (encoded is String) {
        final result = jsonDecode(encoded);
        if (result is! Map<Object?, Object?> || result['ok'] != true) {
          throw WindowsBrowserSessionException(
            result is Map<Object?, Object?> && result['code'] is String
                ? result['code']! as String
                : 'plugin_execution_failed',
          );
        }
        job.scriptStarted = false;
        final response = _stringMap(result['response']);
        final field = evaluating ? 'value' : 'body';
        final payload = response[field];
        if (!response.containsKey(field) || !_isJsonValue(payload)) _invalid();
        _limitUtf8(
          !evaluating && payload is String ? payload : jsonEncode(payload),
          limit,
        );
        return response;
      }
      await Future<void>.delayed(_pollDelay);
    }
  }

  Future<void> _expirePageScriptResult(
    _WindowsBrowserSession session,
    String jobId,
  ) async {
    final key = jsonEncode(jobId);
    try {
      await _platform.executeScript(
        session.sessionId,
        "(() => {globalThis.__mgreadPageJobs?.[$key]?.abort();delete globalThis.__mgreadPageJobs?.[$key];delete globalThis.__mgreadPageResults?.[$key];return true;})()",
      );
    } on Object {
      // A concurrently closed or crashed page has already discarded its realm.
    }
  }
}

void _limitUtf8(String value, [int limit = _maximumResponseBytes]) {
  if (value.length > limit || utf8.encode(value).length > limit)
    throw const WindowsBrowserSessionException('overloaded');
}

// JSON.stringify silently drops undefined properties and replaces non-finite
// numbers with null. Reject them while the original values are still available.
const _strictJsonReplacer = """
function(key,value){
  const property=Object.getOwnPropertyDescriptor(this,key);
  if (!property || !property.enumerable || !('value' in property)) throw new Error('not_json');
  const raw=property.value;
  if (raw===null || typeof raw==='boolean' || typeof raw==='string' || Number.isFinite(raw)) return value;
  if (typeof raw!=='object' || raw!==value) throw new Error('not_json');
  if (Array.isArray(raw)) {
    if(Object.getPrototypeOf(raw)!==Array.prototype || Reflect.ownKeys(raw).length!==raw.length+1) throw new Error('not_json');
  } else {
    const proto=Object.getPrototypeOf(raw);
    if ((proto!==null && proto!==Object.prototype) || Reflect.ownKeys(raw).length!==Object.keys(raw).length) throw new Error('not_json');
  }
  return value;
}
""";

const _virtualKeys = <String, int>{
  'Enter': 13,
  'Tab': 9,
  'Escape': 27,
  'ArrowUp': 38,
  'ArrowDown': 40,
  'ArrowLeft': 37,
  'ArrowRight': 39,
  'PageUp': 33,
  'PageDown': 34,
  'Home': 36,
  'End': 35,
  'Backspace': 8,
  'Delete': 46,
};

final class _WindowsPageRequest {
  const _WindowsPageRequest({
    required this.clearAccount,
    this.action,
    this.reservation,
    required this.headless,
    required this.body,
    required this.cdpMethod,
    required this.cdpParams,
    required this.code,
    required this.headers,
    required this.key,
    required this.method,
    required this.modifiers,
    required this.operation,
    required this.pluginId,
    required this.pluginName,
    required this.responseType,
    required this.scope,
    required this.text,
    required this.timeoutMs,
    required this.url,
    required this.visible,
    required this.x,
    required this.y,
  });

  final bool clearAccount;
  final String? action;
  final String? reservation;
  final bool headless;
  final String? body;
  final String? cdpMethod;
  final Map<String, Object?> cdpParams;
  final String? code;
  final Map<String, String> headers;
  final String? key;
  final String method;
  final List<String> modifiers;
  final String operation;
  final String pluginId;
  final String pluginName;
  final String responseType;
  final String scope;
  final String? text;
  final int timeoutMs;
  final String? url;
  final bool visible;
  final double? x;
  final double? y;

  static _WindowsPageRequest parse(Map<String, Object?> value) {
    if (utf8.encode(jsonEncode(value)).length > _maximumRequestBytes ||
        value['version'] != 1)
      _invalid();
    final operation = _required(value, 'operation', 32);
    const operations = <String>{
      'debug',
      'page.open',
      'page.release',
      'page.show',
      'page.hide',
      'page.close',
      'page.navigate',
      'page.evaluate',
      'page.cdp',
      'page.html',
      'page.fetch',
      'page.click',
      'page.input',
      'page.key',
      'page.waitText',
      'page.getUrl',
    };
    if (!operations.contains(operation)) _invalid();
    final pluginId = _required(value, 'pluginId', 160);
    if (!RegExp(r'^[a-z0-9]+(?:[._-][a-z0-9]+)+$').hasMatch(pluginId))
      _invalid();
    final pluginName = _required(value, 'pluginName', 128);
    final timeoutMs = value['timeoutMs'];
    if (timeoutMs is! int || timeoutMs < 1 || timeoutMs > _maximumTimeoutMs)
      _invalid();
    String? url;
    String? code;
    String? cdpMethod;
    var cdpParams = <String, Object?>{};
    String? text;
    String? key;
    var visible = false;
    var method = 'GET';
    var responseType = 'text';
    var scope = 'text';
    var headers = <String, String>{};
    String? body;
    double? x;
    double? y;
    var modifiers = <String>[];
    String? action;
    final headless = value['input'] == 'headless';
    if (value.containsKey('input') &&
        (!headless ||
            const {
              'debug',
              'page.show',
              'page.hide',
              'page.close',
              'page.release',
            }.contains(operation))) {
      _invalid();
    }
    final reservation =
        headless ||
            operation == 'page.release' ||
            (operation == 'page.open' && value['reservation'] != null)
        ? _required(value, 'reservation', 64)
        : null;
    if (headless &&
        !RegExp(
          r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
        ).hasMatch(reservation!))
      _invalid();
    if (operation == 'debug') {
      action = _required(value, 'action', 8);
      if (!const {'show', 'enter', 'exit'}.contains(action)) _invalid();
    }
    if (operation == 'page.open') {
      if (value['visible'] is! bool) _invalid();
      visible = value['visible']! as bool;
      if (visible && headless) _invalid();
    } else if (operation == 'page.navigate' || operation == 'page.fetch') {
      url = _httpUrl(_required(value, 'url', 4096));
    }
    if (operation == 'page.evaluate')
      code = _required(value, 'code', 512 * 1024);
    if (operation == 'page.cdp') {
      cdpMethod = _required(value, 'method', 256);
      final rawParams = value['params'];
      if (rawParams is! Map<Object?, Object?> ||
          utf8.encode(jsonEncode(rawParams)).length > 512 * 1024)
        _invalid();
      cdpParams = _jsonObject(rawParams);
    }
    if (operation == 'page.fetch') {
      method = _required(value, 'method', 32);
      responseType = _required(value, 'responseType', 16);
      if (!RegExp(r'^[A-Z]+$').hasMatch(method) ||
          !const <String>{'text', 'json', 'base64'}.contains(responseType))
        _invalid();
      final rawHeaders = value['headers'];
      if (rawHeaders is! Map<Object?, Object?>) _invalid();
      headers = <String, String>{};
      for (final entry in rawHeaders.entries) {
        if (entry.key is! String ||
            entry.value is! String ||
            (entry.key! as String).isEmpty)
          _invalid();
        headers[entry.key! as String] = entry.value! as String;
      }
      if (value['body'] != null && value['body'] is! String) _invalid();
      body = value['body'] as String?;
    }
    if (operation == 'page.click') {
      x = _pageCoordinate(value['x']);
      y = _pageCoordinate(value['y']);
    }
    if (operation == 'page.input' || operation == 'page.waitText') {
      text = _required(value, 'text', 64 * 1024);
    }
    if (operation == 'page.waitText') {
      scope = _required(value, 'scope', 8);
      if (scope != 'text' && scope != 'html') _invalid();
    }
    if (operation == 'page.key') {
      key = _required(value, 'key', 16);
      if (!_virtualKeys.containsKey(key)) _invalid();
      final rawModifiers = value['modifiers'];
      if (rawModifiers is! List<Object?>) _invalid();
      modifiers = <String>[
        for (final item in rawModifiers)
          if (item is String &&
              const <String>{'alt', 'control', 'shift'}.contains(item))
            item
          else
            _invalid(),
      ];
      if (modifiers.toSet().length != modifiers.length) _invalid();
    }
    return _WindowsPageRequest(
      clearAccount: operation == 'page.close' && value['clearAccount'] == true,
      action: action,
      reservation: reservation,
      headless: headless,
      body: body,
      cdpMethod: cdpMethod,
      cdpParams: cdpParams,
      code: code,
      headers: headers,
      key: key,
      method: method,
      modifiers: modifiers,
      operation: operation,
      pluginId: pluginId,
      pluginName: pluginName,
      responseType: responseType,
      scope: scope,
      text: text,
      timeoutMs: timeoutMs,
      url: url,
      visible: visible,
      x: x,
      y: y,
    );
  }
}

Map<String, Object?> _jsonObject(Map<Object?, Object?> value) {
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String || !_isJsonValue(entry.value)) _invalid();
    result[entry.key! as String] = entry.value;
  }
  return result;
}

bool _isJsonValue(Object? value) {
  if (value == null || value is bool || value is String) return true;
  if (value is num) return value.isFinite;
  if (value is List<Object?>) return value.every(_isJsonValue);
  if (value is Map<Object?, Object?>) {
    return value.entries.every(
      (entry) => entry.key is String && _isJsonValue(entry.value),
    );
  }
  return false;
}

Map<String, Object?>? _decodeScriptObject(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! String) return null;
  final value = jsonDecode(decoded);
  return value is Map<Object?, Object?> ? _stringMap(value) : null;
}

Map<String, Object?> _stringMap(Object? value) {
  if (value is! Map<Object?, Object?>)
    throw const WindowsBrowserSessionException('plugin_execution_failed');
  return <String, Object?>{
    for (final entry in value.entries)
      if (entry.key is String) entry.key! as String: entry.value,
  };
}

String _required(Map<String, Object?> value, String key, int maximumLength) {
  final field = value[key];
  if (field is! String || field.isEmpty || field.length > maximumLength)
    _invalid();
  return field;
}

Never _invalid() =>
    throw const WindowsBrowserSessionException('plugin_execution_failed');

String _httpUrl(String value) {
  final uri = Uri.parse(value);
  if ((uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty)
    _invalid();
  return uri.toString();
}

double _pageCoordinate(Object? value) {
  if (value is! num || !value.isFinite || value < 0 || value > 100000)
    _invalid();
  return value.toDouble();
}

String _origin(String value) {
  final uri = Uri.parse(value);
  if (uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty)
    _invalid();
  return Uri(
    scheme: 'https',
    host: uri.host.toLowerCase(),
    port: uri.hasPort && uri.port != 443 ? uri.port : null,
  ).origin;
}

double? _finiteNumber(Object? value) {
  if (value is! num || !value.isFinite) return null;
  return value.toDouble();
}

String _fetchScript(_WindowsBrowserJob job) {
  final request = job.request;
  final url = jsonEncode(request.url);
  final method = jsonEncode(request.method);
  final headers = jsonEncode(jsonEncode(request.headers));
  final body = request.body == null ? 'null' : jsonEncode(request.body);
  final origin = jsonEncode(request.origin);
  return """
    const response=await fetch($url,{method:$method,headers:JSON.parse($headers),body:$body,
      credentials:'include',redirect:'follow',signal:token.signal});
    const finalUrl=new URL(response.url);
    if(finalUrl.origin!==$origin) throw new Error('cross_origin');
    const headers={};
    for(const name of ['cache-control','content-type','etag','expires','last-modified']){
      const value=response.headers.get(name);
      if(value!==null) headers[name]=value.slice(0,1024);
    }
    return {status:response.status,finalUrl:response.url,headers,body:await response.text()};
  """;
}

String _pageHtmlScript(_WindowsBrowserJob job) {
  final origin = jsonEncode(job.request.origin);
  return """(() => {try{const finalUrl=location.href;const currentOrigin=new URL(finalUrl).origin;if(currentOrigin!==$origin)throw new Error('cross_origin');const body=document.documentElement?.outerHTML??'';if(new TextEncoder().encode(body).byteLength>${job.request.maxResponseBytes})return JSON.stringify({ok:false,code:'overloaded'});return JSON.stringify({ok:true,response:{status:200,finalUrl,headers:{'content-type':'text/html'},body}});}catch(_){return JSON.stringify({ok:false,code:'plugin_execution_failed'});}})()""";
}

String _interactionTargetScript(_WindowsBrowserRequest request) {
  final selector = jsonEncode(request.selector);
  return """(() => { try { const e=document.querySelector($selector); if(!e) return JSON.stringify({accepted:false,action:'${request.action}'}); const r=e.getBoundingClientRect(); if(!Number.isFinite(r.x)||!Number.isFinite(r.y)||r.width<=0||r.height<=0) return JSON.stringify({accepted:false,action:'${request.action}'}); return JSON.stringify({accepted:true,action:'${request.action}',x:r.x+r.width/2,y:r.y+r.height/2,width:r.width,height:r.height,devicePixelRatio:window.devicePixelRatio||1}); } catch (_) { return JSON.stringify({accepted:false,action:'${request.action}'}); } })()""";
}

String _pageFetchBody(_WindowsPageRequest request) {
  final readBody = switch (request.responseType) {
    'json' => 'JSON.parse(checkSize(await response.text()))',
    'base64' =>
      """
      await (async()=>{
        const bytes=new Uint8Array(await response.arrayBuffer());
        if(Math.ceil(bytes.length/3)*4>$_maximumResponseBytes) throw overloaded;
        let binary='';
        for(let offset=0;offset<bytes.length;offset+=16384){
          binary+=String.fromCharCode(...bytes.subarray(offset,offset+16384));
        }
        return btoa(binary);
      })()
    """,
    _ => 'await response.text()',
  };
  return """
    const response=await fetch(${jsonEncode(request.url)},{method:${jsonEncode(request.method)},headers:JSON.parse(${jsonEncode(jsonEncode(request.headers))}),body:${request.body == null ? 'null' : jsonEncode(request.body)},credentials:'include',redirect:'follow',signal:token.signal});
    const headers={};response.headers.forEach((v,k)=>headers[k]=v);
    const body=$readBody;return {status:response.status,url:response.url,headers,body};
  """;
}

String _pageOperationLabel(String operation) => switch (operation) {
  'page.navigate' => '正在导航',
  'page.evaluate' => '正在执行脚本',
  'page.html' => '正在获取 HTML',
  'page.fetch' => '正在发送请求',
  'page.click' => '正在点击页面',
  'page.input' => '正在输入文本',
  'page.key' => '正在发送按键',
  'page.cdp' => '正在调用 CDP',
  'page.waitText' => '正在等待页面内容',
  'page.getUrl' => '正在读取地址',
  _ => '正在探测',
};
