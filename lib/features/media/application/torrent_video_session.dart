/// A single user-initiated playback. The import route owns the session, even
/// while the player is on top. Native IO and media reads live in a worker.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import '../data/torrent_worker.dart';
import 'torrent_cache_budget.dart';

class TorrentVideoException implements Exception {
  const TorrentVideoException(this.message);
  final String message;
}

class TorrentVideoFile {
  const TorrentVideoFile({required this.index, required this.path, required this.size});
  final int index;
  final String path;
  final int size;
  String get name => path.split('/').last;
}

class TorrentVideoStats {
  const TorrentVideoStats({
    this.bytesPerSecond = 0,
    this.peers = 0,
    this.downloadedBytes = 0,
    this.writtenBytes = 0,
    this.memoryBytes = 0,
    this.bufferedBytes = 0,
    this.targetBytes = 0,
    this.requestingPeers = 0,
  });
  final int bytesPerSecond;
  final int peers;
  final int downloadedBytes;
  final int writtenBytes;
  final int memoryBytes;
  final int bufferedBytes;
  final int targetBytes;
  final int requestingPeers;
}

abstract interface class TorrentVideoSession {
  factory TorrentVideoSession() = _Session;
  factory TorrentVideoSession.withPublicTrackers() = _Session.withPublicTrackers;
  @visibleForTesting
  factory TorrentVideoSession.loopback() = _Session.loopback;
  String get id;
  String get title;
  List<TorrentVideoFile> get files;
  ValueListenable<TorrentVideoStats> get stats;
  Future<void> openMagnet(String magnet);
  Future<void> openTorrent(Uint8List bytes);
  Future<Uri> play(int fileIndex);
  void updatePlayback({required int fileIndex, required Duration duration, required double rate});
  Future<void> close();
}

const _cancelled = TorrentVideoException('已取消 BT 播放。');
const _failed = TorrentVideoException('BT 引擎无法启动，请检查设备存储空间和应用安装。');

Future<void> _loopbackWorker(TorrentStart input) => serveTorrent(input, loopbackOnly: true);

// The worker and sockets are always closed. Only the last session's verified
// resident pieces may outlive it, for a short replay on capable devices.
final class _IdlePages with WidgetsBindingObserver {
  static final instance = _IdlePages();
  Timer? _expiry;

  void schedule() {
    if (_expiry == null) WidgetsBinding.instance.addObserver(this);
    _expiry?.cancel();
    _expiry = Timer(const Duration(minutes: 2), didHaveMemoryPressure);
  }

  @override
  void didHaveMemoryPressure() {
    _expiry?.cancel();
    _expiry = null;
    WidgetsBinding.instance.removeObserver(this);
    clearIdleTorrentPages();
  }
}

final class _Session with WidgetsBindingObserver implements TorrentVideoSession {
  _Session() : _worker = runTorrentWorker;
  _Session.withPublicTrackers() : _worker = runTrackerWorker;
  _Session.loopback() : _worker = _loopbackWorker;
  final Future<void> Function(TorrentStart) _worker;
  @override
  late final String id;
  @override
  late final String title;
  @override
  late final List<TorrentVideoFile> files;
  @override
  final ValueNotifier<TorrentVideoStats> stats = ValueNotifier(const TorrentVideoStats());
  final _started = Completer<void>();
  final _stopped = Completer<void>();
  final _pending = <int, Completer<Uri>>{};
  SendPort? _commands;
  int _sequence = 0;
  bool _opening = false;
  bool _closed = false;
  bool _pressured = false;
  late final TorrentCacheBudget _budget;
  TorrentVideoFile? _active;
  int _target = 0;

  @override
  Future<void> openMagnet(String magnet) {
    final text = magnet.trim();
    if (text.length > 16384 || !text.toLowerCase().startsWith('magnet:?') || text.contains(RegExp(r'[\x00-\x1F]'))) {
      throw const TorrentVideoException('请输入有效的磁力链接。');
    }
    return _open(text);
  }

  @override
  Future<void> openTorrent(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) throw const TorrentVideoException('种子文件为空或超过 8 MB。');
    return _open(TransferableTypedData.fromList([bytes]));
  }

  Future<void> _open(Object input) {
    if (_closed || _opening) throw _cancelled;
    _opening = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start(input));
    return _started.future;
  }

  Future<void> _start(Object input) async {
    final events = ReceivePort();
    Directory? directory;
    try {
      final root = await getTemporaryDirectory();
      if (_closed) return;
      directory = await root.createTemp('mg-bt-');
      final budget = _budget = await TorrentCacheBudget.detect(directory.path);
      if (_closed) return;
      await Isolate.spawn(
        _worker,
        (events.sendPort, input, directory.path, budget.memoryBytes, budget.readAheadBytes, budget.freeDiskBytes),
        onError: events.sendPort,
        onExit: events.sendPort,
        debugName: 'torrent-stream',
      );
      await for (final event in events) {
        if (event == null) break;
        if (event is SendPort) {
          _commands = event;
          if (_closed) {
            event.send('close');
          } else if (_pressured) {
            event.send('pressure');
          }
        } else if (!_closed) {
          switch (event) {
            case (Uint8List hash, String name, List<TorrentEntry> entries):
              id = 'bt-${sha256.convert(hash)}';
              files = torrentVideoFiles(entries);
              if (files.isEmpty) {
                _started.completeError(const TorrentVideoException('种子里没有可以播放的视频文件。'));
                _commands?.send('close');
                continue;
              }
              title = name.isEmpty ? files.first.name : name;
              _started.complete();
            case (int request, String url):
              final pending = _pending.remove(request);
              if (url.isEmpty) {
                pending?.completeError(const TorrentVideoException('无法取得视频首片，请检查可用节点、网络和剩余空间后重试。'));
              } else {
                pending?.complete(Uri.parse(url));
              }
            case (int speed, int peers, int downloaded, int written, int memory, int buffered, int target, int requesting):
              stats.value = TorrentVideoStats(
                bytesPerSecond: speed,
                peers: peers,
                downloadedBytes: downloaded,
                writtenBytes: written,
                memoryBytes: memory,
                bufferedBytes: buffered,
                targetBytes: target,
                requestingPeers: requesting,
              );
            case String message:
              final error = TorrentVideoException(message);
              _failure = error;
              _finish(error);
          }
        }
      }
    } on Object {
      _commands?.send('close');
    } finally {
      events.close();
      if (_active != null && !_pressured && _budget.memoryBytes >= 64 * 1024 * 1024 && _worker != _loopbackWorker) {
        _IdlePages.instance.schedule();
      }
      _commands = null;
      _finish(_closed ? _cancelled : _failed);
      if (directory != null) {
        try {
          await directory.delete(recursive: true);
        } on FileSystemException {
          // Android may already have reclaimed the app-private cache.
        }
      }
      _stopped.complete();
    }
  }

  void _finish(TorrentVideoException error) {
    if (!_started.isCompleted) _started.completeError(error);
    for (final pending in _pending.values) {
      pending.completeError(error);
    }
    _pending.clear();
  }

  TorrentVideoException? _failure;

  @override
  Future<Uri> play(int fileIndex) {
    if (_failure != null) throw _failure!;
    if (_closed || _commands == null || !files.any((file) => file.index == fileIndex)) throw _cancelled;
    _active = files.firstWhere((file) => file.index == fileIndex);
    _target = 0;
    final request = ++_sequence;
    final result = _pending[request] = Completer<Uri>();
    _commands!.send((request, fileIndex));
    return result.future;
  }

  @override
  void updatePlayback({required int fileIndex, required Duration duration, required double rate}) {
    final active = _active;
    if (_closed || _pressured || active == null || active.index != fileIndex || duration <= Duration.zero) return;
    final bytes = _budget.targetBytes(fileBytes: active.size, duration: duration, rate: rate);
    if (bytes == _target) return;
    _target = bytes;
    _commands?.send(('window', fileIndex, bytes));
  }

  @override
  void didHaveMemoryPressure() {
    _pressured = true;
    _commands?.send('pressure');
  }

  @override
  Future<void> close() async {
    if (!_closed) {
      _closed = true;
      if (_opening) {
        WidgetsBinding.instance.removeObserver(this);
        _finish(_cancelled);
        _commands?.send('close');
      }
      stats.dispose();
    }
    if (_opening) await _stopped.future;
  }
}

List<TorrentVideoFile> torrentVideoFiles(List<TorrentEntry> entries) {
  final playable = RegExp(r'\.(mp4|m4v|mkv|webm|mov|avi|ts|m2ts|flv|wmv|mpg|mpeg|vob|3gp|ogv|rmvb)$', caseSensitive: false);
  final numbers = RegExp(r'\d+');
  final sorted = <({String key, TorrentVideoFile file})>[];
  for (final (index, rawPath, size) in entries) {
    final path = rawPath.replaceAll('\\', '/').replaceAll(RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]'), '');
    if (size <= 0 || !playable.hasMatch(path) || path.split('/').any((part) => part.isEmpty || part == '.' || part == '..')) continue;
    final key = path.toLowerCase().replaceAllMapped(numbers, (m) => m[0]!.padLeft(16, '0'));
    sorted.add((key: key, file: TorrentVideoFile(index: index, path: path, size: size)));
  }
  sorted.sort((a, b) => a.key.compareTo(b.key));
  return List.unmodifiable(sorted.map((entry) => entry.file));
}
