/// Host adapters for a single, already resolved BT task. The import flow owns
/// the session until the player route finishes. Only a selected episode asks
/// the engine for a temporary stream, even when opening the episode sheet.
library;

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';

import 'torrent_video_session.dart';

const _torrentGroupId = 'files';

final class TorrentVideoDataSource implements VideoEpisodeDataSource {
  TorrentVideoDataSource(this._session);

  final TorrentVideoSession _session;
  late final _episodes = _catalog(_session.files);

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
      final uri = await _session.play(int.parse(episode.id));
      if (uri.scheme != 'http' || uri.host != '127.0.0.1' || uri.userInfo.isNotEmpty) throw _invalidSelection;
      return VideoEpisode(id: episode.id, title: episode.title, uri: uri.toString());
    } on TorrentVideoException catch (error) {
      throw VideoPlayerLoadException(code: 'torrent_video_unavailable', location: '打开 BT 视频', message: error.message);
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
