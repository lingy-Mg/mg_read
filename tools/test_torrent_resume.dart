/// Windows loopback crash/restart check for predownloads. Run after building
/// mg_torrent and mg_torrent_seed: dart run tools/test_torrent_resume.dart
/// Optional arguments select a version and input, e.g. v2 magnet.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mg_read/features/media/data/torrent_worker.dart';

const _mib = 1024 * 1024;
const _deadline = Duration(seconds: 75);

void _check(bool condition, String reason) {
  if (!condition) throw StateError(reason);
}

Future<void> _worker((TorrentStart, String) args) => serveTorrent(args.$1, libraryPath: args.$2, loopbackOnly: true);

/// Each invocation runs in a different OS process. The original process
/// never gets a close command, so destructors cannot flush its RAM pages.
Future<({int restored, int payload})> _transfer(Directory dir, String library, Object input, {required bool resume}) async {
  final scratch = await dir.createTemp('volatile-');
  final plan = File('${dir.path}/plan');
  final output = File('${dir.path}/movie.mp4');
  final events = ReceivePort();
  final exited = ReceivePort();
  SendPort? commands;
  int? selected;
  int? restored;
  final TorrentStart start = (events.sendPort, input, scratch.path, (resume ? 8 : 128) * _mib, 24 * _mib, 512 * _mib, null);
  final worker = await Isolate.spawn(_worker, (start, library), onExit: exited.sendPort, onError: events.sendPort);
  final clock = Stopwatch()..start();
  final stopped = exited.first;
  void save() => commands!.send(('save', selected, output.path, dir.path));
  try {
    await for (final event in events.timeout(_deadline)) {
      _check(clock.elapsed < _deadline, 'Worker stalled after ${clock.elapsed}');
      switch (event) {
        case SendPort port:
          commands = port;
        case (Uint8List _, String _, List<TorrentEntry> files):
          selected = files.singleWhere((entry) => entry.$2.endsWith('video.mp4')).$1;
          if (resume) {
            // Restore before network creation. This is a predownload and
            // neither side may fake player reads to drive the transfer.
            save();
          } else {
            commands!.send('plan');
          }
        case ('plan', TransferableTypedData data):
          final bytes = data.materialize().asUint8List();
          _check(bytes.isNotEmpty, 'No restart plan');
          await plan.writeAsBytes(bytes, flush: true);
          save();
        case ('progress', int index, int bytes):
          _check(index == selected, 'Wrong file index');
          restored ??= bytes;
          if (!resume && bytes >= 12 * _mib) {
            stdout.writeln('PERSISTED $bytes');
            await stdout.flush();
            await Completer<void>().future;
          }
        case ('saved', int index, String copy):
          _check(resume && selected == index && copy.isEmpty, 'Unexpected publication');
          commands!.send('payload');
        case ('payload', int bytes):
          _check(restored != null && restored > 0, 'Restart did not restore pieces');
          return (restored: restored!, payload: bytes);
        case ('saveError', int _, String message):
          throw StateError(message);
        case String message:
          throw StateError(message);
        case List<Object?> error:
          throw StateError(error.toString());
      }
    }
    throw StateError('Worker exited before publication');
  } finally {
    commands?.send('close');
    try {
      await stopped.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      worker.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      exited.close();
      events.close();
    }
  }
}

Future<void> _startChild(Directory dir, String library, String source, int port) async {
  final tracker = 'http://127.0.0.1:$port/announce';
  final Object input;
  if (source == 'magnet') {
    final uri = await File('${dir.path}/magnet.txt').readAsString();
    input = '$uri&tr=${Uri.encodeComponent(tracker)}';
  } else {
    const original = 'http://127.0.0.1:38789/announce';
    final data = latin1.decode(await File('${dir.path}/test.torrent').readAsBytes());
    final index = data.indexOf(original);
    _check(index > 0 && index < data.indexOf('4:infod'), 'Unexpected torrent fixture');
    final encoded = data.replaceFirst('${original.length}:$original', '${tracker.length}:$tracker');
    input = TransferableTypedData.fromList([latin1.encode(encoded)]);
  }
  await _transfer(dir, library, input, resume: false);
}

Future<void> _exercise(Directory dir, String seed, String library, String version, String source) async {
  final origin = await Process.start(seed, [version], workingDirectory: dir.path);
  HttpServer? tracker;
  Process? child;
  origin.stderr.listen(stderr.add);
  try {
    final ready = await origin.stdout.transform(utf8.decoder).transform(const LineSplitter()).first.timeout(_deadline);
    _check(ready.startsWith('READY '), 'Loopback seed did not start');
    final port = int.parse(ready.substring(6));
    final peers = [...ascii.encode('d8:intervali60e5:peers6:'), 127, 0, 0, 1, port >> 8, port & 255, 101];
    var announces = 0;
    tracker = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    tracker.listen((request) async {
      try {
        if (request.uri.path == '/announce') {
          announces++;
          request.response
            ..contentLength = peers.length
            ..add(peers);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      } on IOException {
        // The original client is killed without notifying the tracker.
      }
    });
    child = await Process.start(Platform.resolvedExecutable, [
      '--packages=.dart_tool/package_config.json',
      Platform.script.toFilePath(),
      '--before-stop',
      dir.path,
      library,
      source,
      '${tracker.port}',
    ]);
    child.stderr.listen(stderr.add);
    final line = await child.stdout.transform(utf8.decoder).transform(const LineSplitter()).first.timeout(_deadline);
    _check(line.startsWith('PERSISTED '), 'Child failed to checkpoint');
    final persisted = int.parse(line.substring(10));
    _check(child.kill(ProcessSignal.sigkill), 'Failed to terminate predownload process');
    final code = await child.exitCode.timeout(const Duration(seconds: 10));
    _check(code != 0, 'Expected abrupt process termination');
    child = null;
    final movie = File('${dir.path}/movie.mp4');
    _check(!await movie.exists(), 'Partial movie was published');
    final initialAnnounces = announces;
    stdout.writeln('KILLED $version $source persisted=$persisted');
    final plan = await File('${dir.path}/plan').readAsBytes();
    final result = await _transfer(dir, library, ('resume', TransferableTypedData.fromList([plan])), resume: true);
    final original = File('${dir.path}/fixture/video.mp4');
    final size = await original.length();
    _check(announces > initialAnnounces, 'Restored job did not use its tracker');
    _check(result.restored >= persisted && result.restored < size, 'Lost checkpoint $persisted on restart: $result');
    final missing = size - result.restored;
    // v1 piece zero can also contain the 49-byte neighbouring text file.
    final boundary = version == 'v1' ? await File('${dir.path}/fixture/a.txt').length() : 0;
    _check(result.payload >= missing && result.payload <= missing + boundary, 'Expected $missing missing bytes: $result');
    _check(
      await movie.length() == size && await sha256.bind(movie.openRead()).first == await sha256.bind(original.openRead()).first,
      'Wrong movie after restart',
    );
    stdout.writeln('PASS $version $source restored=${result.restored} network=${result.payload} verified=$size');
  } finally {
    if (child != null) {
      child.kill(ProcessSignal.sigkill);
      await child.exitCode;
    }
    await tracker?.close(force: true);
    origin.stdin.writeln('stop');
    await origin.stdin.flush();
    await origin.exitCode.timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        origin.kill();
        return origin.exitCode;
      },
    );
  }
}

Future<void> main(List<String> args) async {
  if (args.length == 5 && args.first == '--before-stop') {
    return _startChild(Directory(args[1]), args[2], args[3], int.parse(args[4]));
  }
  final bin = Directory(const String.fromEnvironment('MG_TORRENT_TEST_BIN', defaultValue: 'build/torrent-win/Release')).absolute;
  final library = '${bin.path}/mg_torrent.dll';
  final seed = '${bin.path}/mg_torrent_seed.exe';
  _check(Platform.isWindows && File(library).existsSync() && File(seed).existsSync(), 'Build Windows BT targets first');
  _check(
    args.isEmpty || (args.length == 2 && const ['v1', 'v2', 'hybrid'].contains(args[0]) && const ['torrent', 'magnet'].contains(args[1])),
    'Expected v1, v2 or hybrid followed by torrent or magnet',
  );
  final root = Directory(await bin.parent.resolveSymbolicLinks());
  final work = await root.createTemp('resume-test-');
  try {
    final cases = args.isEmpty ? [('v1', 'torrent'), ('hybrid', 'magnet')] : [(args[0], args[1])];
    for (final (version, source) in cases) {
      await _exercise(await work.createTemp('sample-'), seed, library, version, source);
    }
  } finally {
    final resolved = Directory(await work.resolveSymbolicLinks());
    _check(resolved.parent.path == root.path && resolved.path == work.path, 'Unexpected test directory');
    await resolved.delete(recursive: true);
  }
}
