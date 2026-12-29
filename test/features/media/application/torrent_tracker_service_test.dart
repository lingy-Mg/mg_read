/// Exercise the app-owned subscription, refresh and playback boundary offline.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/media/application/torrent_tracker_service.dart';
import 'package:mg_read/features/media/data/torrent_tracker_network.dart';

const _a = 'udp://a.example.org:80/announce';
const _b = 'http://b.example.cn/announce';
const _url = 'https://lists.example.org/nodes?key=abc';

class _Network implements TorrentTrackerNetwork {
  final List<Uri> downloads = [];
  final List<Uri> probes = [];
  final times = <String, int?>{_a: 70, _b: 84};
  Future<String> Function(Uri) feed = (_) async => '$_a\n$_b';
  bool closed = false;
  int concurrent = 0;
  int peak = 0;
  @override
  Future<String> download(Uri url) {
    downloads.add(url);
    return feed(url);
  }

  @override
  Future<int?> probe(Uri url) async {
    probes.add(url);
    if (++concurrent > peak) peak = concurrent;
    await Future<void>.delayed(Duration.zero);
    concurrent--;
    return times[url.toString()];
  }

  @override
  void close() => closed = true;
}

void main() {
  late Directory root;
  late DateTime now;
  late List<_Network> requests;
  late _Network next;
  late bool proxy;

  TorrentTrackerService open() {
    final service = TorrentTrackerService(
      supportDirectory: () async => root,
      clock: () => now,
      createNetwork: () {
        requests.add(next);
        next = _Network();
        return requests.last;
      },
      videoProxyEnabled: () => proxy,
    );
    addTearDown(service.dispose);
    return service;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mg-tracker-test');
    now = DateTime.utc(2026, 10, 1);
    requests = [];
    next = _Network();
    proxy = false;
    addTearDown(() => root.delete(recursive: true));
  });

  test('reading the snapshot never waits for startup IO or triggers discovery', () async {
    final disk = Completer<Directory>();
    final service = TorrentTrackerService(supportDirectory: () => disk.future, createNetwork: () => throw StateError('no network'));
    addTearDown(service.dispose);
    final loading = service.ready;
    expect(service.snapshotForSession(), isEmpty);
    disk.complete(root);
    await loading;
    expect(service.selected, isEmpty);
  });

  test('real latency dominates regional hints, dead endpoints disappear and a new day rotates the list', () async {
    final service = open();
    next.feed = (_) async => '\uFEFF$_a\n# comment\n$_a\n$_b\nudp://x.example.org:80\nhttp://localhost/announce\nbad';
    await Future.wait([service.refreshIfDue(), service.refreshIfDue(), service.refresh()]);
    expect(requests, hasLength(1));
    expect(requests.single.probes, hasLength(3));
    expect(service.snapshotForSession(), '$_b\n$_a');
    expect(requests.single.closed, isTrue);
    final restored = open();
    await restored.ready;
    expect(restored.selected, service.selected);
    now = now.add(const Duration(hours: 23, minutes: 59));
    await restored.refreshIfDue();
    expect(requests, hasLength(1));
    now = now.add(const Duration(minutes: 1));
    next.times[_b] = 350;
    await restored.refreshIfDue();
    expect(restored.snapshotForSession(), '$_a\n$_b');
    next.times[_a] = null;
    await restored.refresh();
    expect(restored.snapshotForSession(), _b);
    expect(restored.lastSuccess, now);
  });

  test('empty primary falls back, complete failure retains last good across restart with backoff', () async {
    final service = open();
    next.feed = (url) async => url.host == 'trackerslist.com' ? '<html>challenge</html>' : _a;
    await service.refreshIfDue();
    expect(requests.single.downloads.map((url) => url.host), ['trackerslist.com', 'raw.githubusercontent.com']);
    final success = service.lastSuccess;
    now = now.add(const Duration(days: 2));
    next.times.clear();
    await service.refreshIfDue();
    expect(service.message, contains('保留'));
    expect(service.lastSuccess, success);
    final again = open();
    await again.refreshIfDue();
    expect(again.selected.single.url, _a);
    expect(requests, hasLength(2));
    now = now.add(const Duration(hours: 1));
    await again.refreshIfDue();
    expect(requests, hasLength(3));
  });

  test('a new session cancels background probes, never waits for a hung feed or installs a stale reply', () async {
    final service = open();
    await service.refresh();
    final pending = Completer<String>();
    next.feed = (_) => pending.future;
    now = now.add(const Duration(days: 1));
    final updating = service.refreshIfDue();
    await Future<void>.delayed(Duration.zero);
    expect(service.updating, isTrue);
    expect(service.snapshotForSession(), '$_b\n$_a');
    expect(requests.last.closed, isTrue);
    expect(service.updating, isFalse);
    await service.refreshIfDue();
    expect(requests, hasLength(2));
    pending.complete(_a);
    await updating;
    expect(service.selected, hasLength(2));
    now = now.add(const Duration(seconds: 45));
    await service.refreshIfDue();
    expect(requests, hasLength(3));
  });

  test('custom lists replace defaults, validate without echoing secrets, and respect manual mode', () async {
    final service = open();
    for (final invalid in ['http://bad.org/key', 'https://127.0.0.1/list', 'https://a:b@example.org', List.filled(6, _url).join('\n')]) {
      expect(validateTrackerSubscriptions(invalid), isNotNull);
      expect(validateTrackerSubscriptions(invalid), isNot(contains('abc')));
    }
    const second = 'https://lists2.example.org/f';
    await service.configure(autoUpdate: false, subscriptions: ' $_url \n\n $_url\n$second');
    await service.refreshIfDue();
    expect(requests, isEmpty);
    next.feed = (uri) async {
      if (uri.host == 'lists.example.org') throw const SocketException(_url);
      return _b;
    };
    await service.refresh();
    expect(requests.single.downloads.map((uri) => uri.toString()), [_url, second]);
    expect(service.message, isNot(contains('abc')));
    final restored = open();
    await restored.ready;
    expect(restored.autoUpdate, isFalse);
    expect(restored.subscriptions, '$_url\n$second');
    expect(restored.snapshotForSession(), _b);
    await restored.configure(autoUpdate: false, subscriptions: '');
    expect(restored.selected, isEmpty);
    expect(restored.lastSuccess, isNull);
    await restored.refresh();
    expect(requests.last.downloads.single.host, 'trackerslist.com');
  });

  test('enabling auto with a fresh feed updates once and no direct calls survive a proxy switch', () async {
    final service = open();
    final pending = Completer<String>();
    next.feed = (_) => pending.future;
    await service.configure(autoUpdate: true, subscriptions: _url);
    await Future<void>.delayed(Duration.zero);
    expect(requests.single.downloads.single.toString(), _url);
    final manual = service.refresh();
    await Future<void>.delayed(Duration.zero);
    proxy = true;
    service.stopForProxy();
    expect(requests.single.closed, isTrue);
    pending.complete(_a);
    await manual;
    await service.refresh();
    expect(requests, hasLength(1));
    expect(service.selected, isEmpty);
    expect(service.message, contains('代理'));
  });

  test('large feeds cap concurrent probes, retain host diversity and include regional entries from the tail', () async {
    final service = open();
    final lines = [for (int i = 0; i < 500; i++) 'http://tr$i.example.org/announce', _b, 'udp://b.example.cn:80/announce'];
    next.feed = (_) async => lines.join('\n');
    next.times.addEntries(lines.map((url) => MapEntry(url, 40)));
    await service.refresh();
    expect(requests.single.probes, hasLength(64));
    expect(requests.single.peak, 4);
    expect(service.selected, hasLength(10));
    expect(service.selected.first.url, _b);
    expect(service.selected.map((item) => Uri.parse(item.url).host).toSet(), hasLength(10));
  });

  test('corrupt disk cache does not supply endpoints to the next worker', () async {
    await File('${root.path}/bt-trackers.json').writeAsString('{"version":1,"nodes":[');
    final service = open();
    await service.ready;
    expect(service.snapshotForSession(), isEmpty);
    await service.refresh();
    expect(service.selected, isNotEmpty);
  });
}
