/// Worker-only FFI. Commands, range reads and teardown are serialized by
/// this isolate. No torrent path is ever used as a local filename.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'torrent_metadata_cache.dart';
import 'torrent_range_server.dart';

typedef TorrentEntry = (int, String, int);
typedef TorrentLimits = (int downKiB, int upKiB, int peers);
typedef TorrentStart = (SendPort, Object, String, int, int, int?, TorrentLimits?);

class _Native {
  _Native(this.lib);
  final DynamicLibrary lib;
  late final trackers = lib
      .lookupFunction<Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32), int Function(Pointer<Void>, Pointer<Utf8>, int)>(
        'mg_bt_trackers',
      );
  late final create = lib
      .lookupFunction<
        Pointer<Void> Function(Pointer<Uint8>, Int32, Pointer<Utf8>, Int32, Int32, Int64, Int32),
        Pointer<Void> Function(Pointer<Uint8>, int, Pointer<Utf8>, int, int, int, int)
      >('mg_bt_create');
  late final hasSwarmStats = lib.providesSymbol('mg_bt_poll_v2');
  late final poll = lib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Int64>), int Function(Pointer<Void>, Pointer<Int64>)>(
    hasSwarmStats ? 'mg_bt_poll_v2' : 'mg_bt_poll',
  );
  late final name = lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>, Int32), Pointer<Utf8> Function(Pointer<Void>, int)>(
    'mg_bt_name',
  );
  late final size = lib.lookupFunction<Int64 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>('mg_bt_size');
  late final plan = lib
      .lookupFunction<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32), int Function(Pointer<Void>, Pointer<Uint8>, int)>('mg_bt_plan');
  late final limits = lib.lookupFunction<Void Function(Pointer<Void>, Int32, Int32, Int32), void Function(Pointer<Void>, int, int, int)>(
    'mg_bt_limits',
  );
  late final uploaded = lib.lookupFunction<Int64 Function(Pointer<Void>), int Function(Pointer<Void>)>('mg_bt_uploaded');
  late final payload = lib.lookupFunction<Int64 Function(Pointer<Void>), int Function(Pointer<Void>)>('mg_bt_payload');
  late final uploadRate = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('mg_bt_up_rate');
  late final restore = lib
      .lookupFunction<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32), int Function(Pointer<Void>, Pointer<Uint8>, int)>(
        'mg_bt_restore',
      );
  late final info = lib
      .lookupFunction<Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32), int Function(Pointer<Void>, Pointer<Uint8>, int)>('mg_bt_info');
  late final select = lib.lookupFunction<Int32 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>('mg_bt_select');
  late final save = lib
      .lookupFunction<Int32 Function(Pointer<Void>, Int32, Pointer<Utf8>), int Function(Pointer<Void>, int, Pointer<Utf8>)>('mg_bt_save');
  late final saveProgress = lib.lookupFunction<Int64 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>(
    'mg_bt_save_progress',
  );
  late final saveLink = lib
      .lookupFunction<Int32 Function(Pointer<Void>, Int32, Pointer<Utf8>), int Function(Pointer<Void>, int, Pointer<Utf8>)>(
        'mg_bt_save_link',
      );
  late final saveStop = lib.lookupFunction<Void Function(Pointer<Void>, Int32), void Function(Pointer<Void>, int)>('mg_bt_save_stop');
  late final read = lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Int32, Int64, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, int, int, Pointer<Uint8>, int)
      >('mg_bt_read');
  late final cancel = lib.lookupFunction<Void Function(Pointer<Void>, Int32), void Function(Pointer<Void>, int)>('mg_bt_cancel');
  late final pressure = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('mg_bt_pressure');
  late final window = lib.lookupFunction<Void Function(Pointer<Void>, Int32), void Function(Pointer<Void>, int)>('mg_bt_window');
  late final close = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('mg_bt_close');
}

Future<void> runTorrentWorker((TorrentStart, String?, bool) request) =>
    serveTorrent(request.$1, publicTrackers: request.$2 != null, trackerList: request.$2 ?? '', loopbackOnly: request.$3);

String get _libraryPath => Platform.isWindows ? '${File(Platform.resolvedExecutable).parent.path}/mg_torrent.dll' : 'libmg_torrent.so';

/// The playback isolate has already exited. This entry point only drops the
/// dormant RAM pages, never touches a live torrent or waits on network IO.
void clearIdleTorrentPages() {
  DynamicLibrary.open(_libraryPath).lookupFunction<Void Function(), void Function()>('mg_bt_clear_idle')();
}

Future<void> serveTorrent(
  TorrentStart input, {
  String? libraryPath,
  bool loopbackOnly = false,
  bool publicTrackers = false,
  String trackerList = '',
}) async {
  final (events, source, directory, memory, window, free, limits) = input;
  final commands = ReceivePort();
  events.send(commands.sendPort);
  TorrentRangeServer? server;
  Timer? timer;
  Timer? startup;
  final saves = <int, Timer>{};
  int? pending;
  final arena = Arena();
  late final _Native api;
  Pointer<Void> handle = nullptr;
  try {
    api = _Native(DynamicLibrary.open(libraryPath ?? _libraryPath));
    final disk = free == null ? -1 : (free - 128 * 1024 * 1024).clamp(0, free);
    final mode = loopbackOnly
        ? 1
        : publicTrackers
        ? 2
        : 0;
    handle = using((temp) {
      final path = directory.toNativeUtf8(allocator: temp);
      if (source is String) {
        return api.create(source.toNativeUtf8(allocator: temp).cast(), 0, path, memory, window, disk, mode);
      }
      final resume = source is (String, TransferableTypedData);
      final bytes = (resume ? source.$2 : source as TransferableTypedData).materialize().asUint8List();
      final buffer = temp<Uint8>(bytes.length);
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      return api.create(buffer, resume ? -bytes.length : bytes.length, path, memory, window, disk, mode);
    });
    if (handle == nullptr) {
      events.send(source is String ? '磁力链接无效，请检查链接是否完整。' : '种子损坏或超出安全限制。');
      return;
    }
    // The first metadata poll can open the network before the command
    // port round-trip completes. Apply the user's budgets before that poll.
    if (limits != null) api.limits(handle, limits.$1, limits.$2, limits.$3);
    TorrentMetadataCache? metadata;
    if (source is String && !loopbackOnly) {
      final cache = TorrentMetadataCache(Directory(directory).parent, api.name(handle, -2).toDartString());
      final data = cache.read();
      final restored =
          data != null &&
          using((temp) {
            final buffer = temp<Uint8>(data.length);
            buffer.asTypedList(data.length).setAll(0, data);
            return api.restore(handle, buffer, data.length) == 1;
          });
      if (!restored && disk != 0) metadata = cache;
    }
    // Allow native metadata/privacy checks before providing the in-memory
    // snapshot. Older libraries and rejected snapshots retain their defaults.
    if (mode == 2 &&
        trackerList.isNotEmpty &&
        trackerList.length <= 8192 &&
        trackerList.codeUnits.every((c) => c < 128) &&
        api.lib.providesSymbol('mg_bt_trackers')) {
      using((temp) => api.trackers(handle, trackerList.toNativeUtf8(allocator: temp), trackerList.length));
    }
    final stats = arena<Int64>(13);
    const chunk = 128 * 1024;
    final scratch = arena<Uint8>(chunk);
    final names = <int, String>{};
    final elapsed = Stopwatch()..start();
    bool ready = false;
    bool reportTraffic = limits != null;
    bool foundPeers = false;
    int? selected;
    void stopSave(int index) {
      if (saves.remove(index) case final timer?) {
        timer.cancel();
        api.saveStop(handle, index);
      }
    }

    void startSave(int index, String destination, String workspace) {
      final temporary = '$workspace${Platform.pathSeparator}save-$index.tmp';
      final result = using((temp) => api.save(handle, index, temporary.toNativeUtf8(allocator: temp)));
      if (result != 1) {
        events.send(('saveError', index, result < 0 ? '磁盘空间不足，无法保存完整视频。' : '无法启动 BT 下载。'));
        return;
      }
      final size = api.size(handle, index);
      var previous = -1;
      var intervalMs = 500;
      void step() {
        final count = api.saveProgress(handle, index);
        if (count == -3) {
          // Existing pieces are being rechecked by the disk worker. Do not
          // publish a playable session before its verified map is installed.
          saves[index] = Timer(const Duration(milliseconds: 40), step);
          return;
        }
        if (count == -2) {
          // Flush a bounded batch of resident pages between range requests.
          saves[index] = Timer(const Duration(milliseconds: 2), step);
          return;
        }
        if (count >= 0 && count < size) {
          // Check promptly near completion. A stalled last piece must not
          // turn into a permanent high-frequency poll on mobile.
          final nearEnd = count > 0 && size - count <= stats[0].clamp(1024 * 1024, 64 * 1024 * 1024);
          intervalMs = !nearEnd
              ? 500
              : previous != count
              ? 60
              : (intervalMs * 2).clamp(60, 500);
          if (previous != count) events.send(('progress', index, count));
          previous = count;
          saves[index] = Timer(Duration(milliseconds: intervalMs), step);
          return;
        }
        final link = count == size ? using((temp) => api.saveLink(handle, index, destination.toNativeUtf8(allocator: temp))) : -1;
        stopSave(index);
        if (link < 0) {
          events.send(('saveError', index, '无法保存 BT 视频，请检查剩余空间。'));
        } else {
          // A different volume or a filesystem without hard links needs a copy.
          events.send(('saved', index, link == 1 ? '' : temporary));
        }
      }

      saves[index] = Timer(Duration.zero, step);
    }

    void poll() {
      final n = api.poll(handle, stats);
      // Cold DHT lookups can use most of the initial timeout. Give a
      // connected peer time to send metadata without restarting discovery.
      foundPeers |= stats[1] > 0;
      final timeout = foundPeers ? const Duration(seconds: 150) : const Duration(seconds: 90);
      if (n < 0 || (n == 0 && elapsed.elapsed > timeout)) {
        events.send(
          n == -2
              ? '磁盘空间不足，无法继续缓存。'
              : n < 0
              ? '无法读取 BT 数据，请检查种子和网络。'
              : stats[8] == 0 && stats[9] == 0 && stats[1] == 0
              ? '未收到 DHT 响应，请检查网络是否允许 UDP，或尝试打开种子文件。'
              : stats[1] == 0
              ? '未找到可用节点，请稍后重试。'
              : '获取种子信息超时，请重试。',
        );
        commands.close();
        return;
      }
      if (!ready && n > 0) {
        final files = <TorrentEntry>[];
        for (var i = 0; i < n; i++) {
          final size = api.size(handle, i);
          if (size <= 0) continue;
          final path = api.name(handle, i).toDartString();
          names[i] = path;
          files.add((i, path, size));
        }
        events.send((utf8.encode(api.name(handle, -2).toDartString()), api.name(handle, -1).toDartString(), files));
        ready = true;
        if (metadata case final cache?) {
          final size = api.info(handle, nullptr, 0);
          if (size > 0 && size <= TorrentMetadataCache.maxBytes) {
            using((temp) {
              final buffer = temp<Uint8>(size);
              if (api.info(handle, buffer, size) == size) cache.save(buffer.asTypedList(size));
            });
          }
        }
      }
      if (api.hasSwarmStats) events.send(('swarm', stats[11], stats[12]));
      if (reportTraffic) events.send(('traffic', api.uploaded(handle), api.uploadRate(handle)));
      events.send((stats[0], stats[1], stats[2], stats[3], stats[4], stats[5], stats[6], stats[7]));
      // A restored magnet usually becomes ready on the next network tick.
      // Keep ordinary playback statistics at two samples per second.
      timer = Timer(
        !ready && elapsed.elapsedMilliseconds < 2000
            ? const Duration(milliseconds: 75)
            : saves.isNotEmpty
            ? const Duration(milliseconds: 180)
            : const Duration(milliseconds: 500),
        poll,
      );
    }

    poll();
    await for (final command in commands) {
      if (command == 'close') break;
      if (command == 'pressure') api.pressure(handle);
      if (command == 'payload' && loopbackOnly) events.send(('payload', api.payload(handle)));
      if (command == 'plan') {
        final size = api.plan(handle, nullptr, 0);
        using((temp) {
          final buffer = temp<Uint8>(size > 0 ? size : 1);
          final valid = size > 0 && api.plan(handle, buffer, size) == size;
          events.send(('plan', TransferableTypedData.fromList([buffer.asTypedList(valid ? size : 0)])));
        });
      }
      if (command case ('limits', int down, int up, int peers)) {
        api.limits(handle, down, up, peers);
        reportTraffic = true;
      }
      if (command == 'detach') {
        startup?.cancel();
        pending = null;
        api.cancel(handle, 0);
        await server?.close();
        server = null;
      }
      if (command case ('save', int index, String destination, String workspace)) startSave(index, destination, workspace);
      if (command case ('cancelSave', int index) when saves.containsKey(index)) {
        stopSave(index);
        events.send(('saveError', index, '已取消 BT 下载。'));
      }
      if (command case ('window', int index, int bytes) when index == selected) api.window(handle, bytes);
      if (command case (int request, int index)) {
        final name = names[index];
        if (name == null || api.select(handle, index) != 1) {
          events.send((request, ''));
          continue;
        }
        startup?.cancel();
        if (pending != null) events.send((pending, ''));
        pending = request;
        selected = index;
        server ??= await TorrentRangeServer.bind();
        var priming = true;
        final url = server.select(
          name: name,
          size: api.size(handle, index),
          read: (id, offset, target) {
            final count = api.read(handle, id, offset, scratch, target.length.clamp(0, chunk));
            if (priming) {
              // Range IDs start at 1. Hand off reader 0 only after the real
              // reader has registered so the index prefetch keeps running.
              priming = false;
              api.cancel(handle, 0);
            }
            if (count > 0) target.setRange(0, count, scratch.asTypedList(count));
            return count;
          },
          cancel: (id) => api.cancel(handle, id),
        );
        // mpv can time out its initial HTTP connection before a large first
        // piece is verified. Wait here without blocking cancel or selection.
        final waiting = Stopwatch()..start();
        void prime() {
          final first = api.read(handle, 0, 0, scratch, 1);
          if (first == 0 && waiting.elapsed < const Duration(seconds: 90)) return;
          startup?.cancel();
          pending = null;
          if (first <= 0) api.cancel(handle, 0);
          events.send((request, first > 0 ? url.toString() : ''));
        }

        startup = Timer.periodic(const Duration(milliseconds: 40), (_) => prime());
        prime();
      }
    }
  } on Object {
    events.send('BT 播放服务不可用，请检查设备空间和应用版本。');
  } finally {
    for (final save in saves.values) {
      save.cancel();
    }
    startup?.cancel();
    timer?.cancel();
    commands.close();
    try {
      await server?.close();
    } finally {
      if (handle != nullptr) api.close(handle);
      arena.releaseAll();
    }
  }
}
