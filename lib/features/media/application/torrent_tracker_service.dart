/// Device-local public tracker preferences and the last usable measured list.
/// Playback only takes a synchronous copy. Subscription URLs never enter a
/// torrent, download descriptor, general settings export or diagnostic.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/settings/settings.dart';
import '../../network_proxy/application/network_proxy_settings.dart';
import '../data/torrent_tracker_network.dart';
import '../data/torrent_tracker_ranking.dart';

final torrentTrackerServiceProvider = Provider<TorrentTrackerService>((ref) {
  final settings = ref.read(appSettingsProvider);
  bool blocked() =>
      NetworkProxySettings.fromSettingValue(settings.get(AppSettingKeys.networkProxyPreferences)).isEnabled(NetworkProxyTraffic.video);
  final service = TorrentTrackerService(videoProxyEnabled: blocked);
  final subscription = settings.changes.listen((_) {
    if (service.updating && blocked()) service.stopForProxy();
  });
  ref.onDispose(() {
    unawaited(subscription.cancel());
    service.dispose();
  });
  return service;
});

List<String> _lines(String value) => const LineSplitter().convert(value).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

String? validateTrackerSubscriptions(String value) {
  if (value.length > 5 * 2048 + 10) return '订阅地址过长，每行最多 2048 个字符。';
  final lines = _lines(value);
  if (lines.length > 5) return '最多添加 5 个订阅地址。';
  for (final url in lines) {
    if (url.length > 2048 || parseTrackerSubscription(url) == null) return '请每行填写一个有效的公网 HTTPS 地址，不能包含账号密码或片段。';
  }
  return null;
}

class TorrentTrackerService extends ChangeNotifier {
  TorrentTrackerService({
    Future<Directory> Function()? supportDirectory,
    TorrentTrackerNetwork Function()? createNetwork,
    DateTime Function()? clock,
    bool Function()? videoProxyEnabled,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       _createNetwork = createNetwork ?? TorrentTrackerNetwork.new,
       _clock = clock ?? DateTime.now,
       _videoProxyEnabled = videoProxyEnabled;

  final Future<Directory> Function() _supportDirectory;
  final TorrentTrackerNetwork Function() _createNetwork;
  final DateTime Function() _clock;
  final bool Function()? _videoProxyEnabled;
  File? _file;
  Future<void>? _opening;
  Future<void> _writes = Future.value();
  TorrentTrackerNetwork? _network;
  Future<void>? _inFlight;
  bool _automatic = false;
  bool _disposed = false;
  bool _auto = true;
  String _sources = '';
  List<MeasuredTracker> _selected = const [];
  String? _message;
  DateTime? _lastSuccess;
  DateTime? _lastFailure;
  DateTime? _lastStart;

  Future<void> get ready => _opening ??= _load();
  bool get autoUpdate => _auto;
  String get subscriptions => _sources;
  bool get updating => _network != null;
  DateTime? get lastSuccess => _lastSuccess;
  String? get message => _message;
  List<MeasuredTracker> get selected => _selected;

  Future<void> _load() async {
    try {
      final root = await _supportDirectory();
      final file = _file = File('${root.path}/bt-trackers.json');
      if (!await file.exists() || await file.length() > 64 * 1024) return;
      final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      if (data['version'] != 1) return;
      final sources = data['sources'] as String;
      if (validateTrackerSubscriptions(sources) != null) return;
      _auto = data['auto'] as bool;
      _sources = sources;
      _lastFailure = DateTime.tryParse(data['failure'] as String? ?? '');
      final success = DateTime.tryParse(data['success'] as String? ?? '');
      final nodes = data['nodes'] as List;
      if (success == null || nodes.isEmpty || nodes.length > trackerLimit) return;
      final restored = <MeasuredTracker>[];
      final hosts = <String>{};
      for (final item in nodes) {
        final uri = parsePublicTracker(item['url'] as String);
        final ms = item['ms'] as int;
        if (uri == null || !hosts.add(uri.host) || ms < 0 || ms > 60000) return;
        restored.add((url: uri.toString(), milliseconds: ms));
      }
      _selected = List.unmodifiable(restored);
      _lastSuccess = success;
    } on Object {
      // A missing platform directory or damaged snapshot cannot block playback.
      _message = '无法读取本机 Tracker 缓存，暂用内置列表。';
    }
  }

  // Serialize replacements so a just-completed refresh cannot overwrite an
  // edit made while the previous file was being flushed.
  Future<void> _persist() {
    final file = _file;
    if (file == null) return Future.error(StateError('无法访问 Tracker 存储目录。'));
    final json = jsonEncode({
      'version': 1,
      'auto': _auto,
      'sources': _sources,
      'success': _lastSuccess?.toUtc().toIso8601String(),
      'failure': _lastFailure?.toUtc().toIso8601String(),
      'nodes': [
        for (final node in _selected) {'url': node.url, 'ms': node.milliseconds},
      ],
    });
    final write = _writes.then((_) async {
      await file.parent.create(recursive: true);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(json, flush: true);
      await temp.rename(file.path);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> configure({required bool autoUpdate, required String subscriptions}) async {
    final invalid = validateTrackerSubscriptions(subscriptions);
    if (invalid != null) throw FormatException(invalid);
    await ready;
    final next = _lines(subscriptions).toSet().join('\n');
    final changed = _sources != next;
    if (_disposed || (!changed && _auto == autoUpdate)) return;
    _cancel();
    final previous = (_auto, _sources, _selected, _lastSuccess, _lastFailure);
    _auto = autoUpdate;
    _sources = next;
    _message = null;
    if (changed) {
      // Removing a subscription also revokes its cached endpoints for all
      // future sessions, even when the replacement feed is offline.
      _selected = const [];
      _lastSuccess = _lastFailure = null;
    }
    try {
      await _persist();
    } on Object {
      _auto = previous.$1;
      _sources = previous.$2;
      _selected = previous.$3;
      _lastSuccess = previous.$4;
      _lastFailure = previous.$5;
      rethrow;
    }
    if (_disposed) return;
    notifyListeners();
    if (_auto) unawaited(refreshIfDue());
  }

  /// Called for each new BT worker, including resumed downloads. Do not wait
  /// for disk, DNS or measurement, even on the very first launch.
  String snapshotForSession() {
    _lastStart = _clock();
    if (_automatic && updating) {
      _cancel();
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
    return _selected.map((item) => item.url).join('\n');
  }

  void stopForProxy() {
    _cancel();
    _message = '已启用视频代理，暂停直接连接 Tracker。';
    if (!_disposed) notifyListeners();
  }

  void _cancel() {
    final network = _network;
    _network = null;
    _inFlight = null;
    network?.close();
  }

  Future<void> refreshIfDue() => _refresh(automatic: true);
  Future<void> refresh() => _refresh(automatic: false);

  Future<void> _refresh({required bool automatic}) async {
    await ready;
    if (_disposed) return;
    if (_inFlight case final pending?) return pending;
    if (automatic) {
      final now = _clock();
      bool recent(DateTime? stamp, Duration window) => stamp != null && !stamp.isAfter(now) && now.difference(stamp) < window;
      if (!_auto ||
          _file == null ||
          recent(_lastStart, const Duration(seconds: 45)) ||
          recent(_lastSuccess, const Duration(days: 1)) ||
          recent(_lastFailure, const Duration(hours: 1)))
        return;
    }
    if (_videoProxyEnabled?.call() == true) {
      if (!automatic) stopForProxy();
      return;
    }
    final network = _network = _createNetwork();
    _automatic = automatic;
    _message = null;
    _inFlight = _update(network);
    notifyListeners();
    return _inFlight;
  }

  Future<void> _update(TorrentTrackerNetwork network) async {
    bool current() => identical(_network, network) && !_disposed;
    try {
      final result = await measureTrackers(
        network,
        sources: _lines(_sources).map(Uri.parse).toList(),
        previous: _selected,
        now: _clock(),
        active: current,
      );
      if (!current()) return;
      if (result.isEmpty) throw const FormatException();
      _selected = result;
      _lastSuccess = _clock();
      _lastFailure = null;
      _message = '已更新，优选 ${result.length} 个可用节点。';
    } on Object {
      if (!current()) return;
      _lastFailure = _clock();
      _message = _selected.isEmpty ? '更新或测速失败，继续使用内置列表。' : '更新或测速失败，保留上次可用列表。';
    } finally {
      if (current()) {
        try {
          await _persist();
        } on Object {
          if (current()) _message = '无法保存更新结果，本次仅在内存中使用。';
        }
        if (current()) {
          _cancel();
          notifyListeners();
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    super.dispose();
  }
}
