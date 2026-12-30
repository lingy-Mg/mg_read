/// 账号归当前源所有。一次激活独占一组可撤销调用，切源时先撤销再关闭旧窗口。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/application/active_source.dart';
import 'package:mg_read/features/discovery/application/discovery_page_controller.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/plugins/application/plugin_runtime_connection.dart';

typedef AccountInvoke = Future<PluginAccountResult> Function(SourceAccountInvocation, PluginInvocationCancellation);

final accountInvokeProvider = Provider<AccountInvoke>((ref) {
  final runtime = ref.watch(pluginRuntimeFacadeProvider);
  return (request, cancel) => runtime.invoke(request, cancellation: cancel);
});

final sourceAccountProvider = NotifierProvider<SourceAccountController, SourceAccountState?>(SourceAccountController.new);

final class SourceAccountState {
  const SourceAccountState(
    this.source, {
    this.status = PluginAccountStatus.unknown,
    this.document,
    this.busy = false,
    this.waiting = false,
    this.message,
  });

  final PluginSourceDescriptor source;
  final PluginAccountStatus status;
  final PluginDiscoveryDocumentResult? document;
  final bool busy;
  final bool waiting;
  final String? message;
  bool get signedIn => status == PluginAccountStatus.signedIn;

  /// The first check runs in a microtask. A signed-in tab must survive the
  /// frame before busy becomes true, including after switching form accounts.
  bool get checkingIdentity => busy || (status == PluginAccountStatus.unknown && message == null);

  Iterable<PluginDiscoveryComponent> get components => document?.document.components ?? const [];
  PluginDiscoveryProfileCardComponent? get profile => components.whereType<PluginDiscoveryProfileCardComponent>().firstOrNull;
  Iterable<PluginAccountDestination> get destinations => source.account!.bottom.where((item) => !item.requiresSignIn || signedIn);

  // A profile shortcut can refer to a tab or to a profile-only child page.
  // Match by target, never by the displayed title or position in the bar.
  Iterable<AccountShortcut> get shortcuts sync* {
    if (!signedIn) return;
    final groups = components.whereType<PluginDiscoveryCategoryCollectionComponent>();
    if (groups.isEmpty) {
      for (final tab in destinations) {
        yield AccountShortcut(tab.id, tab.label, tab.icon, tab.target);
      }
      return;
    }
    final seen = <String>{};
    for (final link in groups.expand((group) => group.categories)) {
      final tab = destinations.where((tab) => tab.target == link.target).firstOrNull;
      final id = tab?.id ?? AccountShortcut.childId(link.id);
      if (!seen.add(id)) continue;
      yield AccountShortcut(id, link.title, link.icon?.code ?? tab?.icon ?? 'books', link.target, count: link.count);
    }
  }

  AccountShortcut? resolve(String id) {
    if (AccountShortcut.isChild(id)) return shortcuts.where((item) => item.id == id).firstOrNull;
    final tab = destinations.where((item) => item.id == id).firstOrNull;
    return tab == null ? null : AccountShortcut(tab.id, tab.label, tab.icon, tab.target);
  }
}

final class AccountShortcut {
  const AccountShortcut(this.id, this.label, this.icon, this.target, {this.count});
  final String id;
  final String label;
  final String icon;
  final String target;
  final int? count;
  // Dots are outside the bottom item id grammar, so tab and child ids cannot collide.
  static const _prefix = 'my.';
  static String childId(String id) => '$_prefix$id';
  static bool isChild(String id) => id.startsWith(_prefix);
  bool get profileOnly => isChild(id);
}

class SourceAccountController extends Notifier<SourceAccountState?> {
  late PluginInvocationCancellation _activation;
  late AccountInvoke _invoke;
  Timer? _timer;
  DateTime? _expires;
  bool _open = false;
  _ForegroundAccountTask? _foreground;
  int _settingsRevision = 0;

  void _stopForeground() {
    _foreground?.dispose();
    _foreground = null;
  }

  void _setForeground(PluginSourceDescriptor source, PluginAccountResult result) {
    final interval = source.account!.usesForm && result.status == PluginAccountStatus.signedIn ? result.foregroundInterval : null;
    if (interval == _foreground?.interval) return;
    _stopForeground();
    if (interval != null) _foreground = _ForegroundAccountTask(source.id, interval, _invoke);
  }

  /// A toggle may change the foreground schedule. A refused private page can
  /// also mean a verification challenge, so recover the source's current form.
  /// Keeping a valid identity stable avoids an endless retry of the same page.
  Future<void> recheckForm(String pluginId) async {
    final previous = state;
    if (previous == null || previous.source.id != pluginId || !previous.signedIn || !previous.source.account!.usesForm) return;
    final revision = ++_settingsRevision;
    final token = _activation;
    bool current() => !token.isCancelled && revision == _settingsRevision && identical(state, previous);
    _stopForeground();
    try {
      final result = await _invoke(SourceAccountInvocation(pluginId: pluginId, action: PluginAccountAction.state), token);
      if (!current()) return;
      if (result.status != PluginAccountStatus.signedIn) {
        final document = result.content;
        state = SourceAccountState(
          previous.source,
          status: result.status,
          document: document is PluginDiscoveryDocumentResult ? document : null,
          message: result.status == PluginAccountStatus.unknown ? '暂时无法确认登录状态，请重试。' : '登录已过期，请重新登录。',
        );
        return;
      }
      _setForeground(previous.source, result);
    } on Object {
      if (current()) state = SourceAccountState(previous.source, message: '暂时无法确认登录状态，请重试。');
    }
  }

  @override
  SourceAccountState? build() {
    final source = ref.watch(activeSourceProvider);
    if (source == null || source.account == null) return null;
    final invoke = _invoke = ref.watch(accountInvokeProvider);
    final activation = _activation = PluginInvocationCancellation();
    _open = false;
    _expires = null;
    ref.onDispose(() {
      _timer?.cancel();
      _stopForeground();
      activation.cancel();
      if (_open) {
        invoke(SourceAccountInvocation(pluginId: source.id, action: PluginAccountAction.close), PluginInvocationCancellation()).ignore();
      }
    });
    scheduleMicrotask(() {
      if (!activation.isCancelled) unawaited(refresh());
    });
    return SourceAccountState(source);
  }

  Future<void> refresh() async {
    final before = state;
    if (before == null || before.busy) return;
    final token = _activation;
    await _act(PluginAccountAction.state);
    if (token.isCancelled || !before.source.account!.usesForm || before.checkingIdentity) return;
    if (!before.waiting && before.signedIn == state?.signedIn) return;
    if (ref.read(discoveryPageControllerProvider.exists) &&
        ref.read(discoveryPageControllerProvider).selectedSourceId == before.source.id) {
      await ref.read(discoveryPageControllerProvider.notifier).reloadAfterAccountChange(before.source.id);
    }
  }

  /// A "stay" reply can leave the ordinary website open. Unlike host login,
  /// this must not start polling, navigate the page or send a website close.
  bool waitForForm(String pluginId, String message) {
    final before = state;
    if (before == null || before.source.id != pluginId || !before.source.account!.usesForm || before.busy) return false;
    _stopForeground();
    state = SourceAccountState(before.source, waiting: true, message: message, document: before.signedIn ? null : before.document);
    return true;
  }

  Future<void> login() => _act(PluginAccountAction.login);
  Future<void> logout() => _act(PluginAccountAction.logout);
  Future<void> cancel() async {
    final before = state;
    if (before != null && before.source.account!.usesForm) {
      if (before.waiting) state = SourceAccountState(before.source, document: before.document, message: '关闭网页登录窗口后可刷新账号。');
      return;
    }
    await _act(PluginAccountAction.close);
  }

  void expired() {
    _stopForeground();
    final previous = state;
    if (previous == null) return;
    if (previous.source.account!.usesForm) {
      unawaited(recheckForm(previous.source.id));
      return;
    }
    state = SourceAccountState(previous.source, status: PluginAccountStatus.signedOut, message: '登录已过期，请重新登录。');
  }

  Future<void> _act(PluginAccountAction action, {bool polling = false}) async {
    final previous = state;
    if (previous == null || previous.busy) return;
    final source = previous.source;
    final token = _activation;
    final invoke = _invoke;
    Future<PluginAccountResult> send(PluginAccountAction op) => invoke(SourceAccountInvocation(pluginId: source.id, action: op), token);
    _timer?.cancel();
    if (action == PluginAccountAction.login) {
      _open = true;
      _expires = DateTime.now().add(const Duration(minutes: 3));
    }
    state = SourceAccountState(source, busy: true, waiting: _open, status: previous.status, document: previous.document);
    try {
      var result = await send(action);
      if (token.isCancelled) return;
      if (action == PluginAccountAction.close) {
        _open = false;
        result = await send(PluginAccountAction.state);
      } else if (result.status == PluginAccountStatus.signedIn && _open) {
        await send(PluginAccountAction.close);
        if (token.isCancelled) return;
        _open = false;
      }
      if (token.isCancelled) return;
      final document = result.content;
      _setForeground(source, result);
      state = SourceAccountState(
        source,
        status: result.status,
        waiting: _open,
        document: document is PluginDiscoveryDocumentResult ? document : null,
        message: _open
            ? '请在网站中完成登录，返回后可手动确认。'
            : result.status == PluginAccountStatus.unknown
            ? '暂时无法确认登录状态，请重试。'
            : null,
      );
    } on Object catch (error) {
      if (token.isCancelled) return;
      _stopForeground();
      if (action == PluginAccountAction.login || action == PluginAccountAction.close) _open = false;
      final unsupported = error is PluginRuntimeException && error.code == 'unsupported';
      state = SourceAccountState(
        source,
        waiting: _open,
        message: unsupported
            ? '此设备暂不支持独立网页登录。'
            : action == PluginAccountAction.logout
            ? '本机退出未完成，请重试。'
            : polling
            ? '正在等待网站确认登录…'
            : '暂时无法连接网站，请重试。',
      );
    }
    if (_open && !token.isCancelled) {
      _timer = Timer(const Duration(seconds: 4), () {
        if (token.isCancelled) return;
        if (DateTime.now().isAfter(_expires!)) {
          unawaited(cancel());
        } else {
          unawaited(_act(PluginAccountAction.state, polling: true));
        }
      });
    }
  }
}

/// The currently selected form account owns this timer. A cancelled tick
/// never schedules its own successor. Resuming checks the original due time.
class _ForegroundAccountTask {
  _ForegroundAccountTask(this.pluginId, this.interval, this.invoke) {
    _listener = AppLifecycleListener(onStateChange: _change);
    _change(WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed);
  }

  final String pluginId;
  final Duration interval;
  final AccountInvoke invoke;
  late final AppLifecycleListener _listener;
  PluginInvocationCancellation? _running;
  Timer? _timer;
  DateTime? _due;

  void _change(AppLifecycleState state) {
    _timer?.cancel();
    if (state != AppLifecycleState.resumed) {
      _running?.cancel();
      _running = null;
      return;
    }
    final delay = _due?.difference(DateTime.now()) ?? Duration.zero;
    _timer = Timer(delay.isNegative ? Duration.zero : delay, _tick);
  }

  void _tick() {
    _due = DateTime.now().add(interval);
    _timer = Timer(interval, _tick);
    if (_running != null) return;
    final token = _running = PluginInvocationCancellation();
    final request = SourceAccountInvocation(pluginId: pluginId, action: PluginAccountAction.foreground);
    Future.sync(() => invoke(request, token)).whenComplete(() {
      if (identical(_running, token)) _running = null;
    }).ignore();
  }

  void dispose() {
    _listener.dispose();
    _timer?.cancel();
    _running?.cancel();
  }
}

/// 账号页面按目标复用。退出、更换身份或切源时销毁整份文档和所有在途翻页。
final accountPageProvider = NotifierProvider.family<AccountPageController, AccountPageState, (String, String)>(AccountPageController.new);

class AccountPageState {
  const AccountPageState({this.document, this.loadingId, this.busy = false, this.error});
  final PluginDiscoveryDocumentResult? document;
  final String? loadingId;
  final bool busy;
  final String? error;
}

class AccountPageController extends Notifier<AccountPageState> {
  AccountPageController(this.page);
  final (String, String) page;
  String get target => page.$2;
  late PluginInvocationCancellation _scope;
  late PluginSourceDescriptor _source;
  late AccountInvoke _invoke;
  @override
  AccountPageState build() {
    final account = ref.watch(sourceAccountProvider);
    if (account == null || account.source.id != page.$1 || !account.signedIn || account.busy) return const AccountPageState();
    _source = account.source;
    _invoke = ref.watch(accountInvokeProvider);
    final token = _scope = PluginInvocationCancellation();
    ref.onDispose(token.cancel);
    scheduleMicrotask(() {
      if (!token.isCancelled) unawaited(load());
    });
    return const AccountPageState();
  }

  Future<void> load([PluginDiscoveryContentCollectionComponent? collection]) async {
    final account = ref.read(sourceAccountProvider);
    if (state.busy || account == null || account.source.id != page.$1 || !account.signedIn || account.busy) return;
    final token = _scope;
    final previous = state.document;
    final next = collection?.continuation;
    if (collection != null && (next == null || previous == null)) return;
    state = AccountPageState(document: previous, loadingId: collection?.id, busy: true);
    try {
      final result = await _invoke(
        SourceAccountInvocation(
          pluginId: _source.id,
          action: PluginAccountAction.page,
          target: next?.target ?? target,
          cursor: next?.cursor,
          collectionId: collection?.id,
        ),
        token,
      );
      if (token.isCancelled) return;
      final content = result.content;
      if (content is PluginDiscoveryDocumentResult && collection == null) {
        state = AccountPageState(document: content);
      } else if (content is PluginDiscoveryAppendResult && previous != null && content.collectionId == collection?.id) {
        state = AccountPageState(document: appendDiscoveryCollection(previous, content));
      } else {
        throw StateError('Invalid account document');
      }
    } on Object catch (error) {
      if (token.isCancelled) return;
      if (error is PluginRuntimeException && error.code == 'interaction_required') {
        state = const AccountPageState(error: '请在「我的」确认登录或完成网站验证后重试。');
        ref.read(sourceAccountProvider.notifier).expired();
        return;
      }
      state = AccountPageState(document: previous, error: '暂时无法读取网站内容，请重试。');
    }
  }
}
