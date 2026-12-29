/// Only actual playback selects files. Queued downloads retain their worker
/// after the import and player routes close.
library;

import 'dart:async';
import 'dart:io';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import '../data/source_video_transfer.dart';
import '../data/torrent_range_server.dart';
import 'source_video_cache.dart';
import 'torrent_video_session.dart';

const _torrentGroupId = 'files';

final class TorrentVideoDataSource implements VideoEpisodeDataSource {
  TorrentVideoDataSource(this._session, {this.cache, this.autoDownload = false});

  final TorrentVideoSession _session;
  final SourceVideoCache? cache;
  final bool autoDownload;
  late final _episodes = _catalog(_session.files);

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
    if (contentId != _session.id || groupId != _torrentGroupId || episode == null) throw _invalidSelection;
    try {
      final downloads = cache;
      final local = await downloads?.findPlaybackUri(_key(episodeId));
      if (local != null) return VideoEpisode(id: episode.id, title: episode.title, uri: local.toString());
      final index = int.parse(episode.id);
      // Select first so a .torrent starts its network before the save command.
      final stream = _session.play(index);
      final status = downloads?.entryOf(_key(episodeId))?.status;
      if (autoDownload && downloads != null && (status == null || status == SourceVideoCacheStatus.failed)) {
        unawaited(_download(downloads, episode, _session.files.firstWhere((file) => file.index == index)));
      }
      final uri = await stream;
      if (uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.userInfo.isNotEmpty) throw _invalidSelection;
      return VideoEpisode(id: episode.id, title: episode.title, uri: uri.toString());
    } on TorrentVideoException catch (error) {
      throw VideoPlayerLoadException(code: 'torrent_video_unavailable', location: '打开 BT 视频', message: error.message);
    }
  }

  Future<void> _download(SourceVideoCache downloads, VideoEpisode episode, TorrentVideoFile file) async {
    try {
      await _session.withDownload((save) async {
        await downloads.downloadFile(
          key: _key(episode.id),
          title: _session.title,
          episodeTitle: episode.title,
          transfer: (stage, progress, cancellation) async {
            final extension = file.name.split('.').last.toLowerCase();
            final mimeType = torrentVideoMimeTypes[extension];
            if (mimeType == null) throw const SourceVideoTransferException('不支持此视频格式。');
            final directory = await stage();
            final target = File('${directory.path}${Platform.pathSeparator}video.$extension');
            progress(0, file.size);
            try {
              await save(file.index, target, (bytes) => progress(bytes, file.size), cancellation, downloads.createTransferWorkspace);
            } on TorrentVideoException catch (error) {
              throw SourceVideoTransferException(error.message);
            }
            if (await target.length() != file.size) throw const SourceVideoTransferException('BT 视频文件不完整。');
            return SourceVideoTransferResult(file: target, extension: extension, mimeType: mimeType);
          },
        );
      });
    } on Object {
      // A closing session or unavailable download directory must not interrupt
      // streaming. Once enqueued, failures are reported in the download list.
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
