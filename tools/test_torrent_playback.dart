/// Windows integration check for the real torrent worker, storage and HTTP
/// bridge. Build mg_torrent and mg_torrent_seed first, then from the repo root
/// run: dart run tools/test_torrent_playback.dart
/// To isolate one scenario append a version and optional source, e.g. v2 torrent.
/// Append `parallel` to test three independent seeds and paced playback.
/// Append `save` for persistent playback, seek, detach and byte comparison.
/// Append `bulk` for a three-peer predownload without a player or Range reads.
/// Use `-DMG_TORRENT_TEST_BIN=<folder>` before the script name for A/B runs.
/// Append `large [magnet|torrent]` to time verified 64 KiB reads with 16 MiB
/// pieces and three rate-limited peers. These timings exclude video decoding.
/// For device playback append `serve <absolute_path.mp4>` to seed a copy of
/// that video and publish both fixture inputs on the loopback tracker.
///
/// The seed, tracker and native client in this test use only IPv4 loopback.
/// Each client gets a fresh cache, so a magnet must retrieve its own metadata.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mg_read/features/media/data/torrent_worker.dart';

const _mib = 1024 * 1024;
const _videoSize = 48 * _mib;
const _largeSize = 127 * _mib;
const _largePiece = 16 * _mib;
const _piece = 256 * 1024;
const _timeout = Duration(seconds: 30);

void _check(bool valid, String reason) {
  if (!valid) throw StateError(reason);
}

Future<void> main(List<String> arguments) async {
  const versions = ['v1', 'v2', 'hybrid'];
  final parallel = arguments.length == 1 && arguments.first == 'parallel';
  final bulk = arguments.length == 1 && arguments.first == 'bulk';
  final large = arguments.firstOrNull == 'large';
  final save = arguments.firstOrNull == 'save';
  File? movie;
  String? source;
  if (arguments.firstOrNull == 'serve') {
    _check(arguments.length == 2, 'Expected serve <absolute_path.mp4>');
    movie = File(arguments.last);
    _check(movie.isAbsolute && movie.path.toLowerCase().endsWith('.mp4') && movie.existsSync(), 'Expected an existing absolute MP4 path');
  } else if (!parallel && !bulk) {
    source = arguments.length == 2 ? arguments[1] : null;
    _check(
      arguments.length <= 2 && (large || save || arguments.isEmpty || versions.contains(arguments.first)),
      'Expected v1, v2, hybrid, parallel, bulk, save or large',
    );
    _check(source == null || source == 'magnet' || source == 'torrent', 'Expected magnet or torrent');
  }
  final bin = Directory(const String.fromEnvironment('MG_TORRENT_TEST_BIN', defaultValue: 'build/torrent-win/Release')).absolute;
  final dll = File('${bin.path}/mg_torrent.dll');
  final seed = File('${bin.path}/mg_torrent_seed.exe');
  _check(Platform.isWindows && (movie != null || dll.existsSync()) && seed.existsSync(), 'Build the Windows targets in ${bin.path} first.');
  final parent = await bin.parent.resolveSymbolicLinks();
  final work = await Directory(parent).createTemp('playback-');
  try {
    if (parallel || bulk) {
      await _withSeed('v1', seed.path, dll.path, work, arguments.first, save: bulk);
      return;
    }
    if (movie != null) {
      await _withSeed('hybrid', seed.path, dll.path, work, 'serve', movie: movie);
      return;
    }
    for (final version in arguments.isEmpty ? versions : [large || save ? 'v1' : arguments.first]) {
      String? identity;
      // Use a fresh peer for each session to avoid short reconnect delays
      // affecting the next request from the same loopback address.
      for (final kind in source == null ? ['magnet', 'torrent'] : [source]) {
        final dir = await Directory('${work.path}/$version-$kind').create();
        final id = await _withSeed(version, seed.path, dll.path, dir, kind, large: large, save: save);
        _check(identity == null || identity == id, 'Different identities for the two $version inputs');
        identity = id;
      }
    }
    if (arguments.isEmpty) stdout.writeln('PASS all 6 torrent playback cases');
  } finally {
    final resolved = Directory(await work.resolveSymbolicLinks());
    _check(resolved.parent.path == parent && resolved.path == work.path, 'Unexpected test directory');
    await resolved.delete(recursive: true);
  }
}

Future<String> _withSeed(
  String version,
  String executable,
  String dll,
  Directory dir,
  String source, {
  File? movie,
  bool large = false,
  bool save = false,
}) async {
  final seeds = <Process>[];
  Future<(int, String)> start(Directory cwd) async {
    final seed = await Process.start(executable, [
      version,
      if (movie != null) movie.path,
      if (large) '--large',
    ], workingDirectory: cwd.path);
    seeds.add(seed);
    seed.stderr.listen(stderr.add);
    final line = await seed.stdout.transform(utf8.decoder).transform(const LineSplitter()).first.timeout(const Duration(seconds: 75));
    _check(line.startsWith('READY '), 'Unexpected seed response');
    final port = int.parse(line.substring(6));
    _check(port > 0 && port <= 65535, 'Invalid seed port');
    return (port, (await File('${cwd.path}/magnet.txt').readAsString()).trim());
  }

  HttpServer? tracker;
  try {
    final (port, magnet) = await start(dir);
    final ports = {port};
    final parallel = source == 'parallel' || source == 'bulk';
    if (parallel || large) {
      for (var i = 2; i <= 3; i++) {
        final (otherPort, otherMagnet) = await start(await Directory('${dir.path}/seed-$i').create());
        _check(otherMagnet.split('&x.pe=').first == magnet.split('&x.pe=').first, 'Seed $i generated different content');
        _check(ports.add(otherPort), 'Repeated seed endpoint');
      }
    }
    final metadata = await File('${dir.path}/test.torrent').readAsBytes();
    final peers = [
      ...ascii.encode('d8:intervali30e5:peers${ports.length * 6}:'),
      for (final endpoint in ports) ...[127, 0, 0, 1, endpoint >> 8, endpoint & 255],
      101,
    ];
    var announces = 0;
    // Reserve the fixed port for real-device QA. Generated fixtures may run
    // in parallel. Only replace the outer announce URL, never the info bytes.
    tracker = await HttpServer.bind(InternetAddress.loopbackIPv4, movie == null ? 0 : 38789);
    if (movie == null) {
      const url = 'http://127.0.0.1:38789/announce';
      final replacement = ascii.encode('http://127.0.0.1:${tracker.port}/announce');
      final outer = latin1.decode(metadata);
      final start = outer.indexOf(url);
      _check(start >= 0 && start + url.length <= outer.indexOf('4:infod') && replacement.length == url.length, 'Unexpected fixture layout');
      metadata.setRange(start, start + url.length, replacement);
    }
    tracker.listen((request) async {
      try {
        final path = request.uri.path;
        if (path == '/announce' && request.method == 'GET') {
          ++announces;
          if (announces == 1) stdout.writeln('Tracker received first announce.');
          request.response
            ..contentLength = peers.length
            ..add(peers);
        } else if (movie != null &&
            (request.method == 'GET' || request.method == 'HEAD') &&
            (path == '/magnet.txt' || path == '/test.torrent')) {
          final bytes = path == '/magnet.txt' ? utf8.encode(magnet) : metadata;
          final response = request.response;
          response.headers.contentType = path == '/magnet.txt' ? ContentType.text : ContentType('application', 'x-bittorrent');
          response.contentLength = bytes.length;
          if (request.method == 'GET') response.add(bytes);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      } on IOException {
        // A closing client may disconnect during a stopped announce.
      }
    });
    if (movie != null) {
      stdout.writeln('READY tracker=${tracker.port} seed=$port');
      stdout.writeln('http://127.0.0.1:${tracker.port}/magnet.txt  http://127.0.0.1:${tracker.port}/test.torrent');
      stdout.writeln('Press Enter to stop. The fixture expires in 8 minutes.');
      final stop = Completer<void>();
      final input = stdin.listen((bytes) {
        if (!stop.isCompleted && (bytes.contains(10) || bytes.contains(13))) stop.complete();
      });
      try {
        await stop.future.timeout(const Duration(minutes: 8), onTimeout: () {});
      } finally {
        await input.cancel();
      }
      return '';
    }
    if (source == 'magnet') {
      final peers = ports.skip(1).map((p) => '&x.pe=127.0.0.1:$p').join();
      return await _exercise('$version magnet', dll, dir, '$magnet$peers', 128, large: large, save: save);
    }
    final fileId = await _exercise(
      parallel ? 'three local seeds' : '$version .torrent',
      dll,
      dir,
      TransferableTypedData.fromList([metadata]),
      parallel || large ? 128 : 8,
      parallel: parallel,
      large: large,
      save: save,
    );
    _check(announces > 0, '$version did not reach the fixture tracker');
    return fileId;
  } finally {
    await tracker?.close(force: true);
    await Future.wait(
      seeds.map((seed) async {
        try {
          seed.stdin.writeln('stop');
          await seed.stdin.flush();
        } on IOException {
          // It may already have exited while starting one of the other seeds.
        }
        final status = await seed.exitCode.timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            seed.kill();
            return seed.exitCode;
          },
        );
        _check(status == 0, '$version seed exited with $status');
      }),
    );
  }
}

Future<void> _worker((TorrentStart, String) args) => serveTorrent(args.$1, libraryPath: args.$2, loopbackOnly: true);

typedef _Stats = ({int downloaded, int written, int memory});

Future<String> _exercise(
  String label,
  String dll,
  Directory dir,
  Object input,
  int ramMiB, {
  bool parallel = false,
  bool large = false,
  bool save = false,
}) async {
  final size = large ? _largeSize : _videoSize;
  final bulk = parallel && save;
  stdout.writeln('START $label RAM=$ramMiB MiB');
  final cache = await dir.createTemp('cache-');
  // The restart journal outlives the worker. As in SourceVideoCache, it
  // belongs to the persistent job directory, not the disposable page cache.
  final job = save ? await dir.createTemp('download-') : null;
  final events = ReceivePort();
  final ready = Completer<Uri>();
  final stopped = Completer<void>();
  final saved = Completer<String>();
  final staging = Directory('${dir.path}/staging');
  final destination = File('${staging.path}/video.mp4');
  if (save) await staging.create();
  int received = -1;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  final clock = Stopwatch();
  late int catalogMs;
  SendPort? commands;
  String? failure;
  String? identity;
  var closing = false;
  var peakMemory = 0;
  var connected = 0;
  var peakSeeds = 0;
  var peakSpeed = 0;
  var peakActive = 0;
  var transferring = 0;
  var parallelSpeed = 0;
  var bestWindow = (buffered: 0, target: 0);
  late int selected;
  var samples = 0;
  var stats = (downloaded: 0, written: 0, memory: 0);

  events.listen((event) {
    switch (event) {
      case SendPort port:
        commands = port;
      case (Uint8List id, String _, List<TorrentEntry> entries):
        identity = utf8.decode(id);
        final videos = entries.where((f) => f.$2.endsWith('video.mp4') && f.$3 == size);
        if (videos.length != 1) {
          failure = 'Expected one video, got ${videos.length}';
        } else {
          selected = videos.single.$1;
          catalogMs = clock.elapsedMilliseconds;
          if (!bulk) commands!.send((1, selected));
          if (job != null) commands!.send(('save', selected, destination.path, job.path));
        }
      case ('progress', int index, int bytes):
        if (index != selected || bytes < received || bytes >= size) failure = 'Bad progress $bytes';
        received = bytes;
      case ('saved', int _, String copyFrom):
        saved.complete(copyFrom);
      case ('saveError', int _, String message):
        failure = message;
        saved.complete('error');
      case (1, String url):
        if (url.isEmpty) {
          failure = 'Native selection failed';
        } else {
          ready.complete(Uri.parse(url));
        }
      case ('swarm', int known, int seeds):
        if (known < seeds || seeds < 0) failure = 'Invalid swarm counts: $seeds/$known';
        if (seeds > peakSeeds) peakSeeds = seeds;
      case (int speed, int peers, int downloaded, int written, int memory, int buffered, int target, int active):
        stats = (downloaded: downloaded, written: written, memory: memory);
        ++samples;
        connected = peers;
        transferring = active;
        if (speed > peakSpeed) peakSpeed = speed;
        if (memory > peakMemory) peakMemory = memory;
        if (active > peakActive) peakActive = active;
        if (active >= 2 && speed > parallelSpeed) parallelSpeed = speed;
        if (buffered > bestWindow.buffered) bestWindow = (buffered: buffered, target: target);
      case null:
        if (!closing) failure ??= 'Worker stopped unexpectedly';
        stopped.complete();
      default:
        failure = event.toString();
    }
    if (failure != null && !ready.isCompleted) ready.completeError(StateError('$label: $failure'));
  });

  // Wait for a fresh sample after each seek. For spill checks also allow
  // outstanding prefetched pieces to settle before counting extra writes.
  Future<_Stats> sample({bool settle = false}) async {
    final deadline = Stopwatch()..start();
    var last = samples;
    var stableSamples = 0;
    _Stats? previous;
    while (deadline.elapsed < _timeout) {
      _check(failure == null, '$label: $failure');
      if (samples != last) {
        stableSamples = stats == previous && transferring == 0 ? stableSamples + 1 : 0;
        if (stats.downloaded > 0 && (!settle || stableSamples >= 2)) return stats;
        last = samples;
        previous = stats;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw StateError('$label unstable stats $stats');
  }

  final TorrentStart start = (events.sendPort, input, cache.path, ramMiB * _mib, (ramMiB == 8 ? 24 : 64) * _mib, 512 * _mib, null);
  Isolate? worker;
  try {
    clock.start();
    worker = await Isolate.spawn(_worker, (start, dll), onError: events.sendPort, onExit: events.sendPort);
    if (bulk) {
      final result = await Future.any([saved.future, ready.future.then((_) => 'unexpected playback')]).timeout(_timeout);
      final elapsed = clock.elapsedMilliseconds;
      _check(failure == null && result.isEmpty && received > 0, '$label prefetch failed: $failure $result');
      _check(peakMemory <= ramMiB * _mib && peakActive >= 2 && parallelSpeed > 0, 'Expected bounded concurrent prefetch');
      final state = await sample();
      _check(state.written >= size && state.written <= size + 3 * _piece, 'Repeated disk writes: $state');
      closing = true;
      commands!.send('close');
      await stopped.future.timeout(_timeout);
      await File('${job!.path}/save-$selected.tmp').delete();
      _check(
        await destination.length() == size &&
            await sha256.bind(destination.openRead()).first == await sha256.bind(File('${dir.path}/fixture/video.mp4').openRead()).first,
        'Prefetched video did not match the original',
      );
      stdout.writeln(
        'PASS $label prefetchMs=$elapsed avgMiBs=${(size * 1000 / elapsed / _mib).toStringAsFixed(2)} '
        'active=$peakActive verified=$size written=${state.written} peakRAM=$peakMemory',
      );
      return identity!;
    }
    final uri = await ready.future.timeout(_timeout);
    _check(identity?.isNotEmpty == true && uri.host == '127.0.0.1', '$label missing identity or local playback URL');
    final head = await (await client.headUrl(uri)).close().timeout(_timeout);
    _check(head.statusCode == 200 && head.contentLength == size && head.headers.value('accept-ranges') == 'bytes', 'Bad HEAD');
    await head.drain<void>();
    if (save) {
      await _verifyBytes(client, uri, 0, 64 * 1024).timeout(_timeout);
      final firstMs = clock.elapsedMilliseconds;
      await _verifyBytes(client, uri, size * 7 ~/ 10, _piece + 17).timeout(_timeout);
      final seekMs = clock.elapsedMilliseconds - firstMs;
      _check(!saved.isCompleted && !await destination.exists(), 'Premature publication after seek');
      if (ramMiB == 8) commands!.send('detach');
      final result = await saved.future.timeout(_timeout);
      final completeMs = clock.elapsedMilliseconds;
      _check(failure == null && result.isEmpty && received > 0, '$label save failed: $failure $result');
      final published = await staging.rename('${dir.path}/published');
      if (ramMiB > 8) await _verifyBytes(client, uri, size ~/ 2, _piece).timeout(_timeout);
      final finalStats = await sample();
      _check(finalStats.written >= size && finalStats.written <= size + 3 * _piece, 'Unexpected disk writes $finalStats');
      _check(peakMemory <= ramMiB * _mib, 'Memory budget exceeded');
      closing = true;
      commands!.send('close');
      await stopped.future.timeout(_timeout);
      await File('${job!.path}/save-$selected.tmp').delete();
      final video = File('${published.path}/video.mp4');
      final original = File('${dir.path}/fixture/video.mp4');
      _check(
        await video.length() == size && await sha256.bind(video.openRead()).first == await sha256.bind(original.openRead()).first,
        'Offline bytes differ from selected file',
      );
      stdout.writeln(
        'PASS $label firstMs=$firstMs seek70Ms=$seekMs completeMs=$completeMs detached=${ramMiB == 8} '
        'verified=$size written=${finalStats.written} peakRAM=$peakMemory',
      );
      return identity!;
    }
    if (large) {
      const length = 64 * 1024;
      Future<int> timedRead(int offset) async {
        final start = clock.elapsedMilliseconds;
        await _verifyBytes(client, uri, offset, length, size: size).timeout(_timeout);
        return clock.elapsedMilliseconds - start;
      }

      await timedRead(0);
      final firstMs = clock.elapsedMilliseconds;
      final tailMs = await timedRead(size - length);
      // Account for both verified pieces before timing an uncached seek.
      // The leading text file shifts the video's first byte within piece 0.
      final initial = await sample(settle: true);
      _check(initial.downloaded >= _largePiece && initial.downloaded <= 2 * _largePiece, 'Expected only the header and index: $initial');
      final jump = size * 7 ~/ 10;
      final seekMs = await timedRead(jump);
      final sought = await sample(settle: true);
      _check(sought.downloaded >= initial.downloaded + _largePiece && sought.downloaded < size, 'Expected a new piece at 70%: $sought');
      final replayMs = await timedRead(jump);
      final replayed = await sample();
      _check(replayed.downloaded == sought.downloaded && replayed.written == 0, 'Cache miss or unexpected disk writes: $replayed');
      _check(peakMemory <= ramMiB * _mib && peakActive >= 2 && parallelSpeed > 0, 'Expected concurrent transfer within RAM budget');
      stdout.writeln(
        'PASS $label 16MiB pieces catalogMs=$catalogMs firstMs=$firstMs tailMs=$tailMs headersMs=${firstMs + tailMs} '
        'seek70Ms=$seekMs replayMs=$replayMs '
        'active=$peakActive peakBytesPerSecond=$peakSpeed verified=${replayed.downloaded}/$size written=${replayed.written}',
      );
      return identity!;
    }
    if (parallel) {
      // Simulate a decoder consuming the stream more slowly than its peers.
      // The player can advance its verified forward buffer under backpressure.
      commands!.send(('window', selected, 24 * _mib));
      await _verifyBytes(client, uri, 0, 32 * _mib, bytesPerSecond: 3 * _mib).timeout(_timeout);
      final after = await sample(settle: true);
      _check(peakActive >= 2 && peakActive <= 3 && parallelSpeed > 0, 'No simultaneous payload transfer from distinct peers');
      _check(peakSeeds >= 2, 'Expected multiple connected seeds, got $peakSeeds');
      _check(bestWindow.buffered > 2 * _mib && bestWindow.target > 0, 'Forward buffer did not grow beyond a header probe');
      _check(after.downloaded >= 32 * _mib && peakMemory <= ramMiB * _mib && after.written == 0, 'Invalid transfer or cache totals');
      stdout.writeln('PASS $label active=$peakActive parallelPeakBytesPerSecond=$parallelSpeed peakBytesPerSecond=$peakSpeed $bestWindow');
      return identity!;
    }
    Future<void> verify(int start, int length, {String? range}) => _verifyBytes(client, uri, start, length, range: range).timeout(_timeout);
    await verify(0, 64 * 1024);
    final jump = _videoSize * 7 ~/ 10;
    final initial = await sample();
    _check(initial.downloaded < jump, '$label cannot exercise an early seek');
    await verify(jump, _piece + 17);
    final sought = await sample();
    _check(sought.downloaded < _videoSize, '$label fetched the full file before seeking');
    stdout.writeln('Seek 70% at byte $jump, downloaded ${initial.downloaded} -> ${sought.downloaded} of $_videoSize bytes');
    await verify(_videoSize - _piece - 73, _piece + 73, range: 'bytes=-${_piece + 73}');
    await verify(_videoSize ~/ 2 - 70, 141);
    await verify(_piece - 128, 256);
    await verify(0, 12 * _mib);
    final before = await sample(settle: true);
    _check(before.downloaded >= 12 * _mib && before.memory > 0, '$label missing download stats $before');
    _check(ramMiB == 8 ? before.written > 0 : before.written == 0, '$label wrong spill behavior $before');
    // Replaying the same 2 MiB opens a new forward window and may download
    // additional pieces. Bound writes by those arrivals plus two pages of
    // alignment and queue slack, then require a completely stable reread.
    await verify(0, 2 * _mib);
    final replayed = await sample(settle: true);
    final fetched = replayed.downloaded - before.downloaded;
    final written = replayed.written - before.written;
    _check(written <= fetched + 2 * _piece, '$label rewrote cached pages: $before -> $replayed');
    // Keep the next 2 MiB replay plus its entire 8 MiB of forward lookahead
    // inside the verified 12 MiB prefix, even on the high-memory profile.
    commands!.send(('window', selected, 8 * _mib));
    final cached = await sample(settle: true);
    await verify(0, 2 * _mib);
    final reread = await sample(settle: true);
    _check(
      cached.downloaded == reread.downloaded && cached.written == reread.written,
      '$label fetched or rewrote the verified window: $cached -> $reread',
    );
    // These short backward probes remain inside the verified prefix.
    for (var offset = 0; offset < 2 * _mib; offset += _piece) {
      await verify(offset, _piece);
    }
    final after = await sample(settle: true);
    _check(
      cached.downloaded == after.downloaded && cached.written == after.written,
      '$label fetched or rewrote cached pages: $cached -> $after',
    );
    _check(peakMemory <= ramMiB * _mib, '$label exceeded its RAM budget');
    stdout.writeln('PASS $label bytes=${after.downloaded} sampledPeakRAM=$peakMemory written=${after.written}');
    return identity!;
  } on Object {
    stderr.writeln(
      '$label failed with $stats peers=$connected peakSpeed=$peakSpeed active=$peakActive $bestWindow samples=$samples'
      '${failure == null ? '' : ' ($failure)'}',
    );
    rethrow;
  } finally {
    closing = true;
    client.close(force: true);
    commands?.send('close');
    try {
      if (worker != null) await stopped.future.timeout(const Duration(seconds: 10));
    } finally {
      events.close();
      if (!stopped.isCompleted) worker?.kill(priority: Isolate.immediate);
    }
    _check((await cache.list().toList()).isEmpty, '$label cache files remained after close');
  }
}

Future<void> _verifyBytes(
  HttpClient client,
  Uri uri,
  int start,
  int length, {
  String? range,
  int? bytesPerSecond,
  int size = _videoSize,
}) async {
  final end = start + length - 1;
  final request = await client.getUrl(uri);
  request.headers.set('range', range ?? 'bytes=$start-$end');
  final response = await request.close();
  _check(response.statusCode == 206, 'At byte $start expected HTTP 206, got ${response.statusCode}');
  _check(response.contentLength == length, 'Wrong length at $start');
  _check(response.headers.value('content-range') == 'bytes $start-$end/$size', 'Wrong range at $start');
  var position = start;
  final clock = Stopwatch()..start();
  var nextCheck = _piece;
  await for (final bytes in response) {
    for (final byte in bytes) {
      // Corresponds to the generated fixture in native/torrent/test/seed.cpp.
      final expected = (position * 31 + position ~/ 65536) % 251;
      if (byte != expected) throw StateError('Wrong byte at $position: expected $expected, got $byte');
      ++position;
    }
    if (bytesPerSecond != null && position - start >= nextCheck) {
      final waitMs = (position - start) * 1000 ~/ bytesPerSecond - clock.elapsedMilliseconds;
      if (waitMs > 0) await Future<void>.delayed(Duration(milliseconds: waitMs));
      nextCheck = position - start + _piece;
    }
  }
  _check(position == end + 1, 'Short read at $position');
}
