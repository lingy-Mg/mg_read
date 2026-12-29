/// Only actual playback selects files. Queued downloads retain their worker
/// after the import and player routes close.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import 'source_video_cache.dart';
import 'torrent_video_session.dart';

const _torrentGroupId = 'files';

/// Explicit prefetch does not change the user's automatic-save preference.
Future<void> cacheTorrentVideo(SourceVideoCache cache, TorrentVideoSession session, TorrentVideoFile file) =>
    cache.enqueueTorrent(session, file, session.files.where((item) => item.name == file.name).length > 1 ? file.path : file.name);

final class TorrentVideoDataSource implements VideoEpisodeDataSource {
  TorrentVideoDataSource(this._session, {this.cache, this.autoDownload = false});

  final TorrentVideoSession _session;
  final SourceVideoCache? cache;
  final bool autoDownload;
  late final _episodes = _catalog(_session.files);
  int _selection = 0;
  bool _disposed = false;
  // A restored download can supply a different worker before play() returns.
  final _active = ValueNotifier<TorrentVideoSession?>(null);
  ValueListenable<TorrentVideoSession?> get sessionChanges => _active;
  TorrentVideoSession? get activeSession => _active.value;
  Completer<void>? _release;
  Future<void>? _lease;

  // The route owns the original session. A restored download may instead own
  // this episode's loopback server, which must outlive its final disk write.
  Future<Uri> _borrow(TorrentVideoSession worker, int index) {
    final release = _release = Completer<void>();
    final opened = Completer<Uri>();
    _lease = worker
        .withPlayback(() {
          opened.complete(worker.play(index));
          return release.future;
        })
        .catchError((Object error, StackTrace stack) {
          if (!opened.isCompleted) opened.completeError(error, stack);
        });
    return opened.future;
  }

  Future<void> _releaseEpisode() {
    _active.value = null;
    _release?.complete();
    _release = null;
    final lease = _lease;
    _lease = null;
    return lease ?? Future<void>.value();
  }

  Future<void> dispose() {
    if (_disposed) return Future<void>.value();
    _disposed = true;
    ++_selection;
    final release = _releaseEpisode();
    _active.dispose();
    return release;
  }

  SourceVideoCacheKey _key(String episodeId) =>
      (pluginId: torrentVideoDownloadSource, contentId: _session.id, groupId: _torrentGroupId, episodeId: episodeId);

  SourceVideoCacheEntry? downloadFor(String episodeId) => cache?.entryOf(_key(episodeId));

  static Map<String, VideoEpisode> _catalog(List<TorrentVideoFile> files) {
    final names = <String>{};
    final duplicates = <String>{
      for (final file in files)
        if (!names.add(file.name)) file.name,
    };
    return {
      for (final file in files)
        '${file.index}': VideoEpisode(id: '${file.index}', title: duplicates.contains(file.name) ? file.path : file.name),
    };
  }

  @override
  Future<VideoContent> load(String contentId) async {
    if (contentId != _session.id) throw _invalidSelection;
    return VideoContent(
      id: contentId,
      title: _session.title,
      groups: [VideoEpisodeGroup(id: _torrentGroupId, title: '视频文件', episodes: _episodes.values)],
    );
  }

  @override
  Future<VideoEpisode> loadEpisode(String contentId, {required String groupId, required String episodeId}) async {
    final episode = _episodes[episodeId];
    if (_disposed || contentId != _session.id || groupId != _torrentGroupId || episode == null) throw _invalidSelection;
    final selection = ++_selection;
    unawaited(_releaseEpisode());
    final key = _key(episodeId);
    final downloads = cache;
    VideoEpisode localEpisode(Uri uri) => VideoEpisode(id: episode.id, title: episode.title, uri: uri.toString());
    var opened = false;
    try {
      final local = await downloads?.findPlaybackUri(key);
      if (selection != _selection) throw _invalidSelection;
      if (local != null) return localEpisode(local);
      final worker = await downloads?.playableTorrent(key);
      if (worker == null && downloads != null && downloads.entryOf(key)?.status == SourceVideoCacheStatus.completed) {
        final completed = await downloads.findPlaybackUri(key);
        if (selection != _selection) throw _invalidSelection;
        if (completed != null) return localEpisode(completed);
      }
      if (selection != _selection) throw _invalidSelection;
      final index = int.parse(episode.id);
      final active = _active.value = worker ?? _session;
      // Select first so a .torrent starts its network before the save command.
      final stream = identical(active, _session) ? active.play(index) : _borrow(active, index);
      final status = downloads?.entryOf(key)?.status;
      if (autoDownload && downloads != null && (status == null || status == SourceVideoCacheStatus.failed)) {
        // Failure to enqueue must never prevent the stream from opening.
        unawaited(
          downloads
              .enqueueTorrent(active, active.files.firstWhere((file) => file.index == index), episode.title, foreground: true)
              .catchError((Object _) {}),
        );
      }
      final uri = await stream;
      if (selection != _selection || uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.userInfo.isNotEmpty) throw _invalidSelection;
      opened = true;
      return VideoEpisode(id: episode.id, title: episode.title, uri: uri.toString());
    } on TorrentVideoException catch (error) {
      final completed = await downloads?.findPlaybackUri(key);
      if (completed != null && selection == _selection) return localEpisode(completed);
      throw VideoPlayerLoadException(code: 'torrent_video_unavailable', location: '打开 BT 视频', message: error.message);
    } on SourceVideoCacheException catch (error) {
      throw VideoPlayerLoadException(code: 'torrent_video_unavailable', location: '打开 BT 视频', message: error.message);
    } finally {
      if (!opened && selection == _selection) unawaited(_releaseEpisode());
    }
  }

  static const _invalidSelection = VideoPlayerLoadException(
    code: 'torrent_video_selection_invalid',
    location: '校验 BT 视频',
    message: '无法打开选中的视频文件，请重新选择。',
  );
}

/// Each import starts with the user's explicit choice. A late checkpoint for
/// another episode may restore that episode on a future import, never this one.
final class TorrentVideoPlaybackStateStore implements VideoPlaybackStateStore {
  TorrentVideoPlaybackStateStore.offline({required this._contentId, required int fileIndex, required this._openLibrary})
    : _initialIndex = fileIndex,
      _indices = {'$fileIndex': fileIndex};

  TorrentVideoPlaybackStateStore({required TorrentVideoSession session, required int selectedFileIndex, required this._openLibrary})
    : _contentId = session.id,
      _initialIndex = selectedFileIndex,
      _indices = {for (final file in session.files) '${file.index}': file.index} {
    if (!_indices.containsKey('$_initialIndex')) throw ArgumentError.value(selectedFileIndex, 'selectedFileIndex');
  }

  final String _contentId;
  final int _initialIndex;
  final Map<String, int> _indices;
  final Future<ContentLibrary> Function() _openLibrary;
  VideoPlaybackProgress? _lastSaved;

  @override
  Future<VideoPlaybackProgress?> load(String contentId) async {
    if (contentId != _contentId) return null;
    if (_lastSaved != null) return _lastSaved;
    ({Duration position, Duration duration})? stored;
    try {
      stored = await (await _openLibrary()).loadTorrentVideoProgress(contentId, _initialIndex);
    } on Object {
      // Falling back to a null progress would play the first file instead.
    }
    return _lastSaved = VideoPlaybackProgress(
      contentId: contentId,
      groupId: _torrentGroupId,
      episodeId: '$_initialIndex',
      position: stored?.position ?? Duration.zero,
      duration: stored?.duration ?? Duration.zero,
    );
  }

  @override
  Future<void> save(VideoPlaybackProgress progress) async {
    final index = _indices[progress.episodeId];
    if (progress.contentId != _contentId || progress.groupId != _torrentGroupId || index == null) return;
    final last = _lastSaved;
    if (last != null &&
        last.episodeId == progress.episodeId &&
        last.position.inMilliseconds == progress.position.inMilliseconds &&
        last.duration.inMilliseconds == progress.duration.inMilliseconds) {
      return;
    }
    await (await _openLibrary()).saveTorrentVideoProgress(_contentId, index, position: progress.position, duration: progress.duration);
    _lastSaved = progress;
  }
}
