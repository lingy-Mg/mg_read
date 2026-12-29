/// A daily sample bounds radio use even for multi-thousand-line subscriptions.
/// Only public protocol endpoints, never torrent identifiers, enter this file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'torrent_tracker_network.dart';

typedef MeasuredTracker = ({String url, int milliseconds});
const trackerLimit = 10;
const _probeLimit = 64;
const _mirrors = ['https://trackerslist.com/best.txt', 'https://raw.githubusercontent.com/XIU2/TrackersListCollection/master/best.txt'];

// Language/region labels and operators commonly used on mainland networks
// are hints, not IP geolocation. A noticeably faster route always wins.
bool _regional(Uri uri) =>
    uri.host.split('.').contains('cn') ||
    const {'tracker.dler.com', 'tracker.dler.org', 'tracker2.dler.org', 'tracker.renfei.net'}.contains(uri.host);

List<Uri> _parse(String body) {
  final unique = <Uri>{};
  for (final raw in const LineSplitter().convert(body)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) continue;
    if (parsePublicTracker(line) case final uri?) unique.add(uri);
    if (unique.length >= 2048) break;
  }
  return unique.toList();
}

Future<List<Uri>> _read(TorrentTrackerNetwork network, Uri url, bool Function() active) async {
  try {
    final text = await network.download(url);
    if (!active()) return const [];
    // Large custom lists are untrusted. Keep their parsing off the UI isolate.
    return text.length < 8192 ? _parse(text) : await Isolate.run(() => _parse(text));
  } on Object {
    return const [];
  }
}

// Avoid serial timeouts on networks where just one of the two mirrors works.
// Neither an empty response nor the faster error may mask a valid other copy.
Future<List<Uri>> _defaultFeed(TorrentTrackerNetwork network, bool Function() active) async {
  final primary = _read(network, Uri.parse(_mirrors.first), active);
  final early = await primary.timeout(const Duration(seconds: 2), onTimeout: () => const []);
  if (early.isNotEmpty || !active()) return early;
  final secondary = _read(network, Uri.parse(_mirrors.last), active);
  final first = await Future.any([primary, secondary]);
  if (first.isNotEmpty || !active()) return first;
  final results = await Future.wait([primary, secondary]);
  return results.firstWhere((list) => list.isNotEmpty, orElse: () => const []);
}

List<Uri> _candidates(List<List<Uri>> lists, List<MeasuredTracker> previous, DateTime now) {
  // Recheck old winners while they are still published. Interleave different
  // subscriptions and rotate the rest daily instead of always testing line 1.
  final old = previous.map((item) => item.url).toSet();
  final pending = <Uri>{};
  final random = Random(now.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay);
  for (final list in lists) {
    pending.addAll(list.where((uri) => old.contains(uri.toString())));
    if (list.length > _probeLimit ~/ lists.length) list.shuffle(random);
  }
  final sample = <Uri>{};
  for (var i = 0; lists.any((list) => i < list.length); i++) {
    for (final list in lists) {
      if (i < list.length) sample.add(list[i]);
    }
  }
  pending.addAll(sample.where(_regional).take(16));
  pending.addAll(sample.take(_probeLimit));
  return pending.take(_probeLimit).toList();
}

Future<List<MeasuredTracker>> measureTrackers(
  TorrentTrackerNetwork network, {
  required List<Uri> sources,
  required List<MeasuredTracker> previous,
  required DateTime now,
  required bool Function() active,
}) async {
  final lists = sources.isEmpty
      ? [await _defaultFeed(network, active)]
      : await Future.wait([for (final uri in sources) _read(network, uri, active)]);
  if (!active()) return const [];
  final queue = lists.fold<int>(0, (sum, list) => sum + list.length) <= 256
      ? _candidates(lists, previous, now)
      : await _largeSample(lists, previous, now);
  final successes = <({Uri uri, int ms, int score})>[];
  var next = 0;
  Future<void> probe() async {
    while (active() && next < queue.length) {
      final uri = queue[next++];
      final ms = await network.probe(uri);
      if (ms == null || ms < 0 || ms > 60000) continue;
      successes.add((uri: uri, ms: ms, score: ms - (_regional(uri) ? 25 : 0)));
    }
  }

  await Future.wait(List.generate(min(4, queue.length), (_) => probe()));
  if (!active()) return const [];
  successes.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    return byScore != 0 ? byScore : a.uri.toString().compareTo(b.uri.toString());
  });
  final hosts = <String>{};
  return List<MeasuredTracker>.unmodifiable(
    successes.where((node) => hosts.add(node.uri.host)).take(trackerLimit).map((node) => (url: node.uri.toString(), milliseconds: node.ms)),
  );
}

// Keep the isolate closure separate from the live sockets and cancellation token.
Future<List<Uri>> _largeSample(List<List<Uri>> lists, List<MeasuredTracker> previous, DateTime now) =>
    Isolate.run(() => _candidates(lists, previous, now));
