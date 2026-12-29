/// Run with dart run tools/test_torrent_upload.dart after building the Windows
/// mg_torrent and mg_torrent_seed targets. Both clients use private loopback
/// swarms. The second client can only get pieces from the first one.
/// Add "limits" to exercise startup caps and remove them during playback.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mg_read/features/media/data/torrent_worker.dart';

const _mib = 1024 * 1024;
const _timeout = Duration(seconds: 40);

void _check(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Future<void> _worker((TorrentStart, String) args) => serveTorrent(args.$1, libraryPath: args.$2, loopbackOnly: true);

final class _Client {
  final _events = ReceivePort();
  final _ready = Completer<Uri>();
  final _stopped = Completer<void>();
  SendPort? _commands;
  Isolate? _workerIsolate;
  int verified = 0;
  int peakPeers = 0;
  int parallel = 0;
  int peakSpeed = 0;
  int uploaded = 0;
  int peakUp = 0;
  String? failure;

  void removeLimits() => _commands!.send(('limits', 0, 0, 0));

  Future<Uri> open(Directory dir, String library, Uint8List metainfo, {bool restricted = false}) async {
    _events.listen((event) {
      switch (event) {
        case SendPort commands:
          _commands = commands;
        case (Uint8List _, String _, List<TorrentEntry> entries):
          final file = entries.singleWhere((entry) => entry.$2.endsWith('video.mp4'));
          _commands!.send((1, file.$1));
        case (1, String url):
          if (url.isEmpty) {
            failure = 'selection failed';
          } else {
            _ready.complete(Uri.parse(url));
          }
        case (int rate, int peers, int downloaded, int _, int _, int _, int _, int active):
          verified = downloaded;
          if (peers > peakPeers) peakPeers = peers;
          if (active > parallel) parallel = active;
          if (rate > peakSpeed) peakSpeed = rate;
        case ('swarm', int known, int seeds):
          if (seeds < 0 || known < seeds) failure = 'Invalid swarm counts: $seeds/$known';
        case ('traffic', int bytes, int rate):
          uploaded = bytes;
          if (rate > peakUp) peakUp = rate;
        case null:
          _stopped.complete();
        default:
          failure = event.toString();
      }
      if (failure != null && !_ready.isCompleted) _ready.completeError(StateError(failure!));
    });
    final TorrentStart start = (
      _events.sendPort,
      TransferableTypedData.fromList([metainfo]),
      dir.path,
      8 * _mib,
      24 * _mib,
      512 * _mib,
      restricted ? (4096, 1024, 16) : (0, 0, 0),
    );
    _workerIsolate = await Isolate.spawn(_worker, (start, library), onError: _events.sendPort, onExit: _events.sendPort);
    return _ready.future.timeout(_timeout);
  }

  Future<void> close() async {
    _commands?.send('close');
    try {
      if (_workerIsolate != null) await _stopped.future.timeout(const Duration(seconds: 10));
    } finally {
      _events.close();
      if (!_stopped.isCompleted) _workerIsolate?.kill(priority: Isolate.immediate);
    }
  }
}

Uint8List _metainfo(Uint8List data, int port, String path) {
  const original = 'http://127.0.0.1:38789/announce';
  // Loopback tracker paths must start with /announce under SSRF protection.
  final replacement = 'http://127.0.0.1:$port/announce-$path';
  final encoded = latin1.decode(data);
  final index = encoded.indexOf(original);
  _check(index > 0 && index < encoded.indexOf('4:infod'), 'Unexpected fixture metadata');
  return latin1.encode(encoded.replaceFirst('${original.length}:$original', '${replacement.length}:$replacement'));
}

Future<Digest> _fetch(HttpClient client, Uri uri, int size) async {
  _check(uri.host == '127.0.0.1', 'Unexpected Range endpoint');
  final request = await client.getUrl(uri);
  request.headers.set('range', 'bytes=0-${size - 1}');
  final response = await request.close();
  _check(response.statusCode == 206 && response.contentLength == size, 'Unexpected Range response');
  return sha256.bind(response).first;
}

Future<void> main(List<String> arguments) async {
  final restricted = arguments.length == 1 && arguments.single == 'limits';
  _check(arguments.isEmpty || restricted, 'Expected no arguments or limits');
  final bin = Directory(const String.fromEnvironment('MG_TORRENT_TEST_BIN', defaultValue: 'build/torrent-win/Release')).absolute;
  final library = '${bin.path}/mg_torrent.dll';
  final seed = '${bin.path}/mg_torrent_seed.exe';
  _check(Platform.isWindows && File(library).existsSync() && File(seed).existsSync(), 'Build Windows BT targets first');
  final root = Directory(await bin.parent.resolveSymbolicLinks());
  final work = await root.createTemp('upload-test-');
  final seeds = <Process>[];
  final origins = <int>{};
  final app = _Client();
  final downloader = _Client();
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  HttpServer? tracker;
  try {
    for (var i = 0; i < 3; i++) {
      final cwd = await Directory('${work.path}/origin-$i').create();
      final peer = await Process.start(seed, ['v1'], workingDirectory: cwd.path);
      seeds.add(peer);
      peer.stderr.listen(stderr.add);
      // The fixture has its own 60s startup deadline. Let it report the
      // failure before applying the shorter budget for the actual transfer.
      final line = await peer.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 75), onTimeout: () => throw TimeoutException('Loopback seed $i did not start'));
      _check(line.startsWith('READY ') && origins.add(int.parse(line.substring(6))), 'Seed startup failed');
    }
    final bytes = await File('${work.path}/origin-0/test.torrent').readAsBytes();
    final original = File('${work.path}/origin-0/fixture/video.mp4');
    final size = await original.length();
    tracker = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var appPort = 0;
    var downloads = 0;
    tracker.listen((request) async {
      try {
        final path = request.uri.path;
        final targets = <int>[];
        if (path == '/announce-app') {
          final port = RegExp(r'(?:^|&)port=(\d+)').firstMatch(request.uri.query);
          appPort = int.parse(port!.group(1)!);
          targets.addAll(origins);
        } else if (path == '/announce-downloader' && appPort > 0 && !origins.contains(appPort)) {
          // No DHT, PEX or LSD in loopbackOnly mode. Return the real app's
          // inbound BT port, never its HTTP server or any of the three seeds.
          targets.add(appPort);
          downloads++;
        }
        final peers = [
          ...ascii.encode('d8:intervali60e5:peers${targets.length * 6}:'),
          for (final port in targets) ...[127, 0, 0, 1, port >> 8, port & 255],
          101,
        ];
        request.response
          ..contentLength = peers.length
          ..add(peers);
        await request.response.close();
      } on IOException {
        // A client may stop during an announce.
      }
    });
    final clock = Stopwatch()..start();
    final first = await app.open(await work.createTemp('app-'), library, _metainfo(bytes, tracker.port, 'app'), restricted: restricted);
    _check(appPort > 0 && !origins.contains(appPort), 'No inbound application port');
    var overlap = false;
    Future<void> receive() async {
      final second = await downloader.open(await work.createTemp('other-'), library, _metainfo(bytes, tracker!.port, 'downloader'));
      final prefix = await _fetch(client, second, 2 * _mib);
      overlap = app.verified < size;
      _check(prefix == await sha256.bind(original.openRead(0, 2 * _mib)).first, 'Wrong upload prefix');
      if (restricted) {
        await Future<void>.delayed(const Duration(seconds: 1));
        final seconds = clock.elapsedMilliseconds / 1000;
        _check(app.uploaded > 0 && app.uploaded <= (seconds + 1) * _mib, 'Upload cap ignored');
        _check(app.verified > 0 && app.verified <= (seconds + 1) * 4 * _mib, 'Download cap ignored');
        stdout.writeln('CAPPED seconds=$seconds downloaded=${app.verified} uploaded=${app.uploaded}');
        app.removeLimits();
      }
      final result = await _fetch(client, second, size);
      _check(result == await sha256.bind(original.openRead()).first, 'Wrong uploaded movie');
    }

    await Future.wait([
      _fetch(client, first, size).then((result) async {
        _check(result == await sha256.bind(original.openRead()).first, 'Wrong source movie');
      }),
      receive(),
    ]).timeout(_timeout);
    // The worker samples traffic twice a second. Allow the final payload
    // counter to catch up to the consumer before checking it.
    for (var i = 0; i < 12 && app.uploaded < size; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _check(app.failure == null && downloader.failure == null, 'Worker error: ${app.failure ?? downloader.failure}');
    _check(app.parallel >= 2 && app.peakSpeed > 0, 'No concurrent origin transfers');
    _check(downloads > 0 && downloader.peakPeers == 1, 'Second client used ${downloader.peakPeers} peers');
    _check(app.uploaded >= size && app.peakUp > 0, 'Missing upload telemetry: ${app.uploaded} B / ${app.peakUp} B/s');
    _check(!restricted || app.peakUp > _mib, 'Live limit removal did not take effect');
    _check(overlap, 'No upload while the application was still downloading');
    stdout.writeln(
      'PASS concurrentSeeds=${app.parallel} peakDownload=${app.peakSpeed}B/s uploadedPayload=${app.uploaded} '
      'peakUpload=${app.peakUp}B/s verifiedVideoBytes=$size receiverPeers=${downloader.peakPeers} elapsedMs=${clock.elapsedMilliseconds}',
    );
  } finally {
    client.close(force: true);
    await Future.wait([app.close(), downloader.close()]);
    await tracker?.close(force: true);
    await Future.wait(
      seeds.map((seed) async {
        seed.stdin.writeln('stop');
        await seed.stdin.flush();
        await seed.exitCode.timeout(
          const Duration(seconds: 8),
          onTimeout: () {
            seed.kill();
            return seed.exitCode;
          },
        );
      }),
    );
    final resolved = Directory(await work.resolveSymbolicLinks());
    _check(resolved.parent.path == root.path && resolved.path == work.path, 'Unexpected test directory');
    await resolved.delete(recursive: true);
  }
}
