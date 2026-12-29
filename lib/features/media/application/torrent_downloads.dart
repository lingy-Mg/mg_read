/// A BT job owns its metadata, verified ranges and staging file. Only the
/// completed video and the normal download manifest enter the offline index.
part of 'source_video_cache.dart';

final class _TorrentTask {
  _TorrentTask(this.directory, this.key, this.title, this.label, this.size, this.trackers, this.digest);
  final Directory directory;
  final SourceVideoCacheKey key;
  final String title;
  final String label;
  final int size;
  final bool trackers;
  final String digest;
  int get index => int.parse(key.episodeId);
  File get manifest => File('${directory.path}/job.json');
  File get metadata => File('${directory.path}/metadata.bt');
  File get pausedFile => File('${directory.path}/paused');
  Directory get stage => Directory('${directory.path}/publish');
  bool paused = false;
  TorrentVideoSession? session;
  Future<void>? _whenStopped;
  Completer<TorrentVideoSession?> playable = Completer<TorrentVideoSession?>();

  void finish() {
    if (Platform.isWindows && session != null) {
      _whenStopped = session!.stopped;
    }
    session = null;
    if (!playable.isCompleted) playable.complete(null);
  }

  Future<void> discard({bool published = false}) async {
    // Retire the descriptor before deleting data. A Windows player may
    // retain a handle to the movie until the final playback lease ends.
    try {
      if (await manifest.exists()) await manifest.delete();
    } on FileSystemException {
      if (!published) rethrow;
    }
    await SourceVideoCache._discard(directory);
    if (_whenStopped case final stopped? when await directory.exists()) {
      unawaited(stopped.then((_) => SourceVideoCache._discard(directory)));
    }
  }

  SourceVideoCacheEntry entry({int received = 0}) => SourceVideoCacheEntry._(
    key: key,
    title: title,
    episodeTitle: label,
    status: SourceVideoCacheStatus.queued,
    receivedBytes: received,
    totalBytes: size,
    paused: paused,
    updatedAt: DateTime.now(),
  );

  static Future<_TorrentTask> create(
    Directory root,
    SourceVideoCacheKey key,
    TorrentVideoSession session,
    TorrentVideoFile file,
    String label,
  ) async {
    final data = await session.restartMetadata();
    final directory = await root.createTemp('.bt-job-');
    try {
      final task = _TorrentTask(directory, key, session.title, label, file.size, session.publicTrackers, sha256.convert(data).toString());
      await task.metadata.writeAsBytes(data, flush: true);
      final pending = File('${directory.path}/pending');
      await pending.writeAsString(
        jsonEncode({
          'version': 1,
          'id': key.contentId,
          'index': file.index,
          'title': task.title,
          'label': label,
          'size': file.size,
          'publicTrackers': task.trackers,
          'digest': task.digest,
        }),
        flush: true,
      );
      await pending.rename(task.manifest.path);
      return task;
    } on Object {
      await SourceVideoCache._discard(directory);
      rethrow;
    }
  }

  static Future<_TorrentTask?> read(Directory directory) async {
    final manifest = File('${directory.path}/job.json');
    if (!await manifest.exists()) return null;
    if (await manifest.length() > 65536) throw const FormatException();
    final data = jsonDecode(await manifest.readAsString()) as Map<String, dynamic>;
    final id = data['id'] as String;
    final index = data['index'] as int;
    final size = data['size'] as int;
    if (data['version'] != 1 || !RegExp(r'^bt-[0-9a-f]{64}$').hasMatch(id) || index < 0 || index >= 10000 || size <= 0) {
      throw const FormatException();
    }
    final key = (pluginId: torrentVideoDownloadSource, contentId: id, groupId: 'files', episodeId: '$index');
    final task = _TorrentTask(
      directory,
      key,
      data['title'] as String,
      data['label'] as String,
      size,
      data['publicTrackers'] as bool,
      data['digest'] as String,
    );
    task.paused = await task.pausedFile.exists();
    return task;
  }

  Future<Uint8List> readMetadata() async {
    if (await metadata.length() > 32 * 1024 * 1024) throw const FormatException();
    final bytes = await metadata.readAsBytes();
    if (sha256.convert(bytes).toString() != digest) throw const SourceVideoCacheException('种子信息损坏，请重新导入。');
    return bytes;
  }
}

extension TorrentDownloads on SourceVideoCache {
  TorrentVideoStats? torrentStats(SourceVideoCacheKey key) => _torrents[key]?.session?.stats.value;

  void configureTorrentSession(TorrentVideoSession session) {
    final settings = _settings?.call();
    if (settings != null) {
      _checkTorrentNetwork();
      if (_directSessions.add(session)) {
        unawaited(session.stopped.then<void>((_) => _directSessions.remove(session)));
      }
      session.configureNetwork(
        downKiB: settings.get(AppSettingKeys.torrentDownKiB),
        upKiB: settings.get(AppSettingKeys.torrentUpKiB),
        peers: settings.get(AppSettingKeys.torrentPeers),
      );
    }
  }

  void applyTorrentNetworkSettings() {
    if (_videoProxyEnabled?.call() == true) {
      _stopDirectConnections();
      return;
    }
    for (final session in _directSessions) {
      configureTorrentSession(session);
    }
    _drain();
  }

  void _stopDirectConnections() {
    for (final session in _directSessions.toList()) {
      session.stopForProxy();
    }
  }

  void _checkTorrentNetwork() {
    if (_disposed) throw const SourceVideoCacheException('视频下载已关闭。');
    if (_videoProxyEnabled?.call() == true) throw const SourceVideoCacheException('已启用视频代理，BT 直连已停止，请关闭视频代理后重试。');
  }

  // Acknowledgement means the restart descriptor has been committed. The
  // session lease itself stays with the queue, independent of route teardown.
  Future<void> enqueueTorrent(TorrentVideoSession session, TorrentVideoFile file, String label, {bool foreground = false}) {
    final key = (pluginId: torrentVideoDownloadSource, contentId: session.id, groupId: 'files', episodeId: '${file.index}');
    final readyToSave = _registerTorrent(key, session, file, label);
    if (!foreground) return readyToSave;
    return readyToSave.then((_) => _promoteTorrent(key));
  }

  Future<void> _registerTorrent(SourceVideoCacheKey key, TorrentVideoSession session, TorrentVideoFile file, String label) {
    final registering = _registering[key];
    if (registering != null) return registering;
    final receipt = Completer<void>();
    _registering[key] = receipt.future;
    unawaited(
      session
          .withDownload((save) async {
            await ready;
            _checkTorrentNetwork();
            await _removals[key];
            if (_jobs.containsKey(key) || await findPlaybackUri(key) != null) return;
            if (_torrents.containsKey(key)) {
              await retryTorrent(key);
              return;
            }
            final task = await _TorrentTask.create(_root, key, session, file, label);
            if (_disposed) return;
            _torrents[key] = task;
            final job = _scheduleTorrent(task, original: session, save: save);
            receipt.complete();
            await job.result.future;
          })
          .then(
            (_) {
              if (!receipt.isCompleted) receipt.complete();
            },
            onError: (Object e, StackTrace st) {
              if (!receipt.isCompleted) receipt.completeError(e, st);
            },
          ),
    );
    return receipt.future.whenComplete(() => _registering.remove(key));
  }

  Future<void> _restoreTorrents(List<Directory> pending) async {
    for (final directory in pending) {
      if (_disposed) return;
      try {
        final task = await _TorrentTask.read(directory);
        if (task == null || _entries[task.key]?.status == SourceVideoCacheStatus.completed) {
          await SourceVideoCache._discard(directory);
          continue;
        }
        if (_torrents.containsKey(task.key)) continue;
        _torrents[task.key] = task;
        if (task.paused) {
          final bytes = int.tryParse(await task.pausedFile.readAsString()) ?? 0;
          _entries[task.key] = task.entry(received: bytes.clamp(0, task.size));
        } else if (!_disposed) {
          _scheduleTorrent(task);
        }
      } on Object {
        // Never discard an unreadable job on a transient filesystem error.
        // A damaged entry must not prevent unrelated jobs from resuming.
      }
    }
  }

  _DownloadJob _scheduleTorrent(_TorrentTask task, {TorrentVideoSession? original, TorrentFileSaver? save}) {
    final key = task.key;
    task.playable = Completer<TorrentVideoSession?>();
    final job = _DownloadJob(
      entry: task.entry(received: _entries[key]?.receivedBytes ?? 0),
      torrent: task,
      transfer: (stage, progress, cancellation) async {
        _checkTorrentNetwork();
        final session =
            original ??
            _createTorrent?.call(task.trackers) ??
            (task.trackers ? TorrentVideoSession.withPublicTrackers() : TorrentVideoSession());
        var cancelled = false;
        unawaited(
          cancellation.then((_) {
            cancelled = true;
          }),
        );
        var lastNotice = DateTime.now();
        void update() {
          final now = DateTime.now();
          if (!_disposed && !cancelled && now.difference(lastNotice).inMilliseconds >= 950) {
            lastNotice = now;
            _notifyTransfers();
          }
        }

        try {
          configureTorrentSession(session);
          if (original == null) {
            final metadata = await task.readMetadata();
            if (cancelled) throw const SourceVideoCacheException('下载已取消。');
            await session.openRestartMetadata(metadata);
          }
          if (session.id != key.contentId || !session.files.any((f) => f.index == task.index && f.size == task.size)) {
            throw const SourceVideoCacheException('种子与原下载的文件信息不符。');
          }
          final file = session.files.firstWhere((f) => f.index == task.index);
          final extension = file.name.split('.').last.toLowerCase();
          final mimeType = torrentVideoMimeTypes[extension];
          if (mimeType == null) throw const SourceVideoTransferException('不支持此视频格式。');
          final directory = await stage();
          final target = File('${directory.path}/video.$extension');
          // A crash between native rename and manifest publication can leave
          // the only copy in publish/. Return it to the journal for recheck.
          if (await target.exists()) {
            final temporary = File('${task.directory.path}/save-${task.index}.tmp');
            if (!await temporary.exists()) {
              await target.rename(temporary.path);
            } else {
              await target.delete();
            }
          }
          task.session = session;
          session.stats.addListener(update);
          Future<void> write(TorrentFileSaver writer) async {
            if (cancelled) throw const SourceVideoCacheException('下载已取消。');
            await writer(
              task.index,
              target,
              (bytes) {
                if (!task.playable.isCompleted) task.playable.complete(session);
                progress(bytes, task.size);
              },
              cancellation,
              () async => task.directory,
            );
          }

          if (save != null) {
            await write(save);
          } else {
            await session.withDownload(write);
          }
          if (await target.length() != task.size) throw const SourceVideoTransferException('BT 视频文件不完整。');
          return SourceVideoTransferResult(file: target, extension: extension, mimeType: mimeType);
        } on TorrentVideoException catch (e) {
          throw SourceVideoTransferException(e.message);
        } finally {
          if (task.session != null) session.stats.removeListener(update);
          if (original == null) await session.close();
        }
      },
    );
    job.total = task.size;
    job.received = job.entry.receivedBytes;
    _jobs[key] = job;
    _queue.add(job);
    _publish(job.entry);
    _drain();
    return job;
  }

  Future<void> pauseTorrent(SourceVideoCacheKey key) async {
    await ready;
    final task = _torrents[key];
    final job = _jobs[key];
    if (task == null || job == null || task.paused) return;
    await task.pausedFile.writeAsString('${job.received}', flush: true);
    if (_jobs[key] != job) return;
    task.paused = true;
    job.cancel();
    if (_queue.remove(job)) {
      _jobs.remove(key);
      task.finish();
      final paused = task.entry(received: job.received);
      _publish(paused);
      job.result.complete(paused);
    }
    await job.result.future;
  }

  Future<void> retryTorrent(SourceVideoCacheKey key) async {
    await ready;
    _checkTorrentNetwork();
    final task = _torrents[key];
    if (task == null || _jobs.containsKey(key) || _removals.containsKey(key)) return;
    if (await task.pausedFile.exists()) await task.pausedFile.delete();
    if (_torrents[key] != task || _jobs.containsKey(key) || _removals.containsKey(key) || _disposed) return;
    task.paused = false;
    _scheduleTorrent(task);
  }

  /// A queued item explicitly opened by the user may use one foreground
  /// slot. Its existing worker is retained through the player exit animation.
  void _promoteTorrent(SourceVideoCacheKey key) {
    final job = _jobs[key];
    if (!_disposed && job != null && _queue.remove(job)) unawaited(_run(job));
  }

  Future<TorrentVideoSession?> playableTorrent(SourceVideoCacheKey key) async {
    await ready;
    await _registering[key];
    if (!_torrents.containsKey(key)) return null;
    _checkTorrentNetwork();
    if (!_jobs.containsKey(key)) await retryTorrent(key);
    final task = _torrents[key];
    final job = _jobs[key];
    if (task == null || job == null) return null;
    _promoteTorrent(key);
    final session = await task.playable.future;
    if (session == null || task.session != session) {
      // A fully verified restart may publish without a progress event.
      // Let the caller reopen the local file after the index is visible.
      await job.result.future;
      return null;
    }
    return !_disposed && !_removals.containsKey(key) ? session : null;
  }

  Future<bool> watchTorrent(SourceVideoCacheKey key, Future<void> Function(TorrentVideoSession, TorrentVideoFile) play) async {
    final session = await playableTorrent(key);
    if (session == null) return false;
    await session.withPlayback(() => play(session, session.files.firstWhere((f) => '${f.index}' == key.episodeId)));
    return true;
  }
}
