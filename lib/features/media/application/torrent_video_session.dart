/// Playback and queued offline transfers share one worker and piece cache.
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
    this.knownPeers,
    this.connectedSeeds,
    this.firstPieceReady = false,
    this.downloadedBytes = 0,
    this.writtenBytes = 0,
    this.memoryBytes = 0,
    this.bufferedBytes = 0,
    this.targetBytes = 0,
    this.requestingPeers = 0,
    this.uploadedBytes = 0,
    this.uploadBytesPerSecond = 0,
  });
  final int bytesPerSecond;
  final int peers;
  // The peer list includes connected peers and unreachable candidates.
  final int? knownPeers;
  final int? connectedSeeds;
  final bool firstPieceReady;
  final int downloadedBytes;
  final int writtenBytes;
  final int memoryBytes;
  final int bufferedBytes;
  final int targetBytes;
  final int requestingPeers;
  final int uploadedBytes;
  final int uploadBytesPerSecond;
}

typedef TorrentFileSaver =
    Future<void> Function(
      int index,
      File destination,
      void Function(int) progress,
      Future<void> cancellation,
      Future<Directory> Function() createWorkspace,
    );

abstract interface class TorrentVideoSession {
  factory TorrentVideoSession() = _Session;
  factory TorrentVideoSession.withPublicTrackers({String trackers}) = _Session.withPublicTrackers;
  @visibleForTesting
  factory TorrentVideoSession.loopback() = _Session.loopback;
  String get id;
  String get title;
  List<TorrentVideoFile> get files;
  ValueListenable<TorrentVideoStats> get stats;
  Future<void> openMagnet(String magnet);
  Future<void> openTorrent(Uint8List bytes);
  bool get publicTrackers;
  Future<Uint8List> restartMetadata();
  Future<void> openRestartMetadata(Uint8List data);
  void configureNetwork({required int downKiB, required int upKiB, required int peers});
  void stopForProxy();
  Future<void> withPlayback(Future<void> Function() play);
  Future<Uri> play(int fileIndex);

  /// Retains the worker while the download is queued, writing or publishing.
  Future<void> withDownload(Future<void> Function(TorrentFileSaver save) run);
  void updatePlayback({required int fileIndex, required Duration duration, required double rate});
  Future<void> close();

  /// Resolves only when the last player and queued transfer have released IO.
  Future<void> get stopped;
}

const _cancelled = TorrentVideoException('已取消 BT 播放。');
const _failed = TorrentVideoException('BT 引擎无法启动，请检查设备存储空间和应用安装。');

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
  _Session() : _trackers = null, _loopback = false;
  _Session.withPublicTrackers({String trackers = ''}) : _trackers = trackers, _loopback = false;
  _Session.loopback() : _trackers = null, _loopback = true;
  // null disables public discovery, an empty string selects the native fallback.
  final String? _trackers;
  final bool _loopback;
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
  @override
  Future<void> get stopped => _stopped.future;
  final _pending = <int, Completer<Uri>>{};
  final _saves = <int, ({Completer<String> result, void Function(int) progress})>{};
  int _viewers = 0;
  int _uploaded = 0;
  int _uploadRate = 0;
  int? _knownPeers;
  int? _connectedSeeds;
  Completer<Uint8List>? _plan;
  int _downloads = 0;
  bool _detached = false;
  SendPort? _commands;
  int _sequence = 0;
  int? _primedRequest;
  bool _opening = false;
  bool _closed = false;
  bool _pressured = false;
  late final TorrentCacheBudget _budget;
  TorrentVideoFile? _active;
  int _target = 0;
  @override
  bool get publicTrackers => _trackers != null;
  TorrentLimits _limits = (0, 0, 0);

  @override
  void configureNetwork({required int downKiB, required int upKiB, required int peers}) {
    if (_limits == (downKiB, upKiB, peers)) return;
    _limits = (downKiB, upKiB, peers);
    _commands?.send(('limits', downKiB, upKiB, peers));
  }

  @override
  Future<void> openRestartMetadata(Uint8List data) {
    if (data.isEmpty || data.length > 32 * 1024 * 1024) throw const TorrentVideoException('下载任务元数据无效。');
    return _open(('resume', TransferableTypedData.fromList([data])));
  }

  @override
  Future<Uint8List> restartMetadata() {
    if (_closed || _commands == null) throw _cancelled;
    if (_plan == null) {
      _plan = Completer<Uint8List>();
      _commands!.send('plan');
    }
    return _plan!.future;
  }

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
      final initialLimits = _limits;
      final TorrentStart start = (
        events.sendPort,
        input,
        directory.path,
        budget.memoryBytes,
        budget.readAheadBytes,
        budget.freeDiskBytes,
        initialLimits,
      );
      await Isolate.spawn(
        runTorrentWorker,
        (start, _trackers, _loopback),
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
          } else {
            if (_limits != initialLimits) event.send(('limits', _limits.$1, _limits.$2, _limits.$3));
            if (_pressured) event.send('pressure');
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
                _primedRequest = request;
                pending?.complete(Uri.parse(url));
              }
            case ('plan', TransferableTypedData data):
              final bytes = data.materialize().asUint8List();
              if (bytes.isEmpty) {
                _plan?.completeError(const TorrentVideoException('无法保存种子信息。'));
              } else {
                _plan?.complete(bytes);
              }
              _plan = null;
            case ('swarm', int known, int seeds):
              _knownPeers = known;
              _connectedSeeds = seeds;
            case ('traffic', int total, int speed):
              _uploaded = total;
              _uploadRate = speed;
            case ('progress', int index, int bytes):
              _saves[index]?.progress(bytes);
            case ('saved', int index, String copyFrom):
              _saves.remove(index)?.result.complete(copyFrom);
            case ('saveError', int index, String message):
              _saves.remove(index)?.result.completeError(TorrentVideoException(message));
            case (int speed, int peers, int downloaded, int written, int memory, int buffered, int target, int requesting):
              stats.value = TorrentVideoStats(
                bytesPerSecond: speed,
                peers: peers,
                knownPeers: _knownPeers,
                connectedSeeds: _connectedSeeds,
                // The worker hands the URL to the player only after a verified read.
                firstPieceReady: _primedRequest == _sequence,
                downloadedBytes: downloaded,
                writtenBytes: written,
                memoryBytes: memory,
                bufferedBytes: buffered,
                targetBytes: target,
                requestingPeers: requesting,
                uploadedBytes: _uploaded,
                uploadBytesPerSecond: _uploadRate,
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
      if (_active != null && !_pressured && _budget.memoryBytes >= 64 * 1024 * 1024 && !_loopback) {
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
    _plan?.completeError(error);
    _plan = null;
    for (final save in _saves.values) {
      save.result.completeError(error);
    }
    _saves.clear();
    _finishPlayback(error);
  }

  void _finishPlayback(TorrentVideoException error) {
    for (final pending in _pending.values) {
      pending.completeError(error);
    }
    _pending.clear();
  }

  TorrentVideoException? _failure;

  @override
  Future<Uri> play(int fileIndex) {
    if (_failure != null) throw _failure!;
    if ((_detached && _viewers == 0) || _closed || _commands == null || !files.any((file) => file.index == fileIndex)) throw _cancelled;
    _active = files.firstWhere((file) => file.index == fileIndex);
    _target = 0;
    final request = ++_sequence;
    final result = _pending[request] = Completer<Uri>();
    _commands!.send((request, fileIndex));
    return result.future;
  }

  @override
  Future<void> withPlayback(Future<void> Function() play) async {
    if (_closed || _commands == null) throw _cancelled;
    _viewers++;
    try {
      await play();
    } finally {
      _viewers--;
      if (_detached && _viewers == 0) await close();
    }
  }

  @override
  Future<void> withDownload(Future<void> Function(TorrentFileSaver save) run) async {
    if (_closed || (_detached && _viewers == 0) || _commands == null) throw _cancelled;
    _downloads++;
    try {
      await run(_save);
    } finally {
      _downloads--;
      if (_detached && _downloads == 0 && _viewers == 0) await _shutdown();
    }
  }

  Future<void> _save(
    int index,
    File destination,
    void Function(int) progress,
    Future<void> cancellation,
    Future<Directory> Function() createWorkspace,
  ) async {
    if (_failure != null) throw _failure!;
    if (_closed || _commands == null) throw _cancelled;
    // Keep the worker's file on the download volume for rename or hard link,
    // even when the OS cache lives on another disk. Reuse this path on retry.
    final workspace = await createWorkspace();
    if (_closed || _commands == null || _saves.containsKey(index)) throw _cancelled;
    final result = Completer<String>();
    _saves[index] = (result: result, progress: progress);
    _commands!.send(('save', index, destination.path, workspace.path));
    var cancelled = false;
    unawaited(
      cancellation.then((_) {
        cancelled = true;
        if (_saves[index]?.result == result) _commands?.send(('cancelSave', index));
      }),
    );
    // Wait for the worker to release the staging path before allowing removal.
    final copyFrom = await result.future;
    if (copyFrom.isNotEmpty && !cancelled) {
      await File(copyFrom).openRead().takeWhile((_) => !cancelled).pipe(destination.openWrite());
    }
    if (cancelled) throw _cancelled;
  }

  @override
  void updatePlayback({required int fileIndex, required Duration duration, required double rate}) {
    final active = _active;
    if (_closed || (_detached && _viewers == 0) || _pressured || active == null || active.index != fileIndex || duration <= Duration.zero) {
      return;
    }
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
  void stopForProxy() {
    if (_closed) return;
    const error = TorrentVideoException('已启用视频代理，BT 直连已停止，请关闭视频代理后重试。');
    _failure = error;
    if (_opening) _finish(error);
    unawaited(_shutdown());
  }

  @override
  Future<void> close() async {
    _detached = true;
    if (_viewers > 0) return;
    if (_downloads > 0) {
      _finishPlayback(_cancelled);
      _commands?.send('detach');
      return;
    }
    await _shutdown();
  }

  Future<void> _shutdown() async {
    if (!_closed) {
      _closed = true;
      if (_opening) {
        WidgetsBinding.instance.removeObserver(this);
        _finish(_cancelled);
        _commands?.send('close');
      } else {
        _stopped.complete();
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
