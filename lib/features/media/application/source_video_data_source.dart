/// Video-source to independent-player adapter.
///
/// Responsibilities:
/// - Decode neutral Runtime media groups into the video player model.
/// - Prefer an available offline file for playback and resolve a fresh source
///   resource for downloads.
/// - Apply the host's captured HLS ad-filter preference during opaque resolution.
/// - Load explicitly deferred groups on demand; retain three recent additional
///   whole-group catalogs and reuse the gateway's bounded shared cache.
///
/// Notes:
/// - A group is not interpreted as a season, line, or edition by this host.
/// - This path is independent of the audio player and of library persistence.
library;

import 'package:mg_read_video_player/mg_read_video_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'source_media_metadata.dart';

/// Converts one video source item into the video player's host port.
final class SourceVideoDataSource implements VideoGroupDataSource {
  SourceVideoDataSource({
    required this.gateway,
    required this.pluginId,
    this.initialDetail,
    this.initialCatalog,
    this.playbackGate,
    this.findCachedEpisode,
    this.adFilterEnabled = true,
    this.maximumEpisodes = 5000,
  }) : assert(maximumEpisodes > 0 && maximumEpisodes <= 5000);

  final SourceContentGateway gateway;
  final String pluginId;
  final PluginContentDetail? initialDetail;
  final PluginChaptersResult? initialCatalog;
  final Future<void>? playbackGate;
  final Future<Uri?> Function(String contentId, String groupId, String episodeId)? findCachedEpisode;
  final bool adFilterEnabled;
  final int maximumEpisodes;
  SourceMediaMetadata? _metadata;
  final _recentGroups = <String, PluginMediaGroup>{};

  @override
  Future<VideoContent> load(String contentId) async {
    final metadata = _metadataFor(contentId);
    final values = await Future.wait<Object>(<Future<Object>>[_loadDetail(metadata), _loadCatalog(metadata)]);
    final detail = values[0] as PluginContentDetail;
    if (detail.summary.contentKind != PluginContentKind.video) {
      throw const VideoPlayerLoadException(code: 'video_content_kind_invalid', location: '校验视频内容类型', message: '数据源返回的内容不是视频。');
    }
    final catalog = values[1] as PluginChaptersResult;
    final groups = [
      for (final group in _groups(metadata, catalog))
        if (group.deferred || group.episodes.any((episode) => episode.isLocked != true)) _playerGroup(group),
    ];
    if (!groups.any((group) => group.episodes.isNotEmpty) || groups.any((group) => group.episodes.length > maximumEpisodes)) {
      throw const VideoPlayerLoadException(
        code: 'video_catalog_unavailable',
        location: '校验视频分组和选集',
        message: '数据源没有返回可播放选集，或选集数量超出当前播放器限制。',
      );
    }
    return VideoContent(id: contentId, title: detail.summary.title, groups: groups);
  }

  @override
  Future<VideoEpisodeGroup> loadGroup(String contentId, String groupId) async {
    final group = await _resolveGroup(contentId, groupId);
    if (group == null || group.episodes.length > maximumEpisodes) throw StateError('Video group is unavailable.');
    return _playerGroup(group);
  }

  // Store only resolved groups. The source catalog remains immutable, and
  // concurrent resolutions can update separate groups without losing a sibling.
  Future<PluginMediaGroup?> _resolveGroup(String contentId, String groupId) async {
    final metadata = _metadataFor(contentId);
    final catalog = await _loadCatalog(metadata);
    final group = _groups(metadata, catalog).where((value) => value.id == groupId).firstOrNull;
    if (group == null || !group.deferred) return group;
    final loader = gateway;
    if (loader is! SourceChapterGroupGateway) throw StateError('Source does not support deferred groups.');
    final result = await (loader as SourceChapterGroupGateway).getChapterGroup(pluginId: pluginId, id: contentId, groupId: groupId);
    final resolved = result.groups.where((value) => value.id == groupId && !value.deferred).firstOrNull;
    if (resolved == null) throw StateError('Requested group was not returned.');
    if (resolved.episodes.length > maximumEpisodes) throw StateError('Video group is unavailable.');
    if (!identical(metadata, _metadata)) throw StateError('Video content changed.');
    _recentGroups.remove(groupId);
    _recentGroups[groupId] = resolved;
    if (_recentGroups.length > 3) _recentGroups.remove(_recentGroups.keys.first);
    return resolved;
  }

  Iterable<PluginMediaGroup> _groups(SourceMediaMetadata metadata, PluginChaptersResult catalog) sync* {
    if (catalog.groups.isEmpty) {
      yield PluginMediaGroup(id: 'default', title: '默认分组', order: 0, episodes: catalog.items);
      return;
    }
    for (final group in catalog.groups) {
      yield identical(metadata, _metadata) ? _recentGroups[group.id] ?? group : group;
    }
  }

  VideoEpisodeGroup _playerGroup(PluginMediaGroup group) => VideoEpisodeGroup(
    id: group.id,
    title: group.title,
    deferred: group.deferred,
    episodes: [
      for (final episode in group.episodes)
        if (episode.isLocked != true) VideoEpisode(id: episode.id, title: episode.title),
    ],
  );

  @override
  Future<VideoEpisode> loadEpisode(String contentId, {required String groupId, required String episodeId}) =>
      _resolveEpisode(contentId, groupId: groupId, episodeId: episodeId, forPlayback: true);

  /// Downloads always obtain a fresh transport URL, independently of playback.
  Future<VideoEpisode> resolveDownloadEpisode(String contentId, {required String groupId, required String episodeId}) =>
      _resolveEpisode(contentId, groupId: groupId, episodeId: episodeId, forPlayback: false);

  Future<VideoEpisode> _resolveEpisode(
    String contentId, {
    required String groupId,
    required String episodeId,
    required bool forPlayback,
  }) async {
    final group = await _resolveGroup(contentId, groupId);
    final selected = group?.episodes.where((episode) => episode.id == episodeId && episode.isLocked != true).firstOrNull;
    if (selected == null) {
      throw const VideoPlayerLoadException(code: 'video_episode_unavailable', location: '校验所选视频', message: '所选视频已下架、锁定或不在当前目录中。');
    }
    final gate = forPlayback ? playbackGate : null;
    if (forPlayback && findCachedEpisode != null) {
      final localUri = await findCachedEpisode!(contentId, groupId, selected.id);
      if (localUri != null) {
        await gate;
        return VideoEpisode(id: selected.id, title: selected.title, uri: localUri.toString());
      }
    }
    final contentFuture = _loadEpisode(contentId, selected.id);
    if (gate != null) {
      await Future.wait<Object?>(<Future<Object?>>[contentFuture, gate]);
    }
    final content = await contentFuture;
    final media = content.media;
    if (content.chapterId != selected.id || content.contentKind != PluginContentKind.video || media == null) {
      throw const VideoPlayerLoadException(code: 'video_episode_resource_missing', location: '解析所选集的播放资源', message: '数据源没有返回可播放的视频资源。');
    }
    return VideoEpisode(
      id: selected.id,
      title: selected.title,
      uri: (await resolveSourceResource(gateway, media.url, filterVideoAds: adFilterEnabled)).toString(),
      httpHeaders: media.headers,
    );
  }

  SourceMediaMetadata _metadataFor(String contentId) {
    final current = _metadata;
    if (current != null && current.contentId == contentId) return current;
    _recentGroups.clear();
    return _metadata = SourceMediaMetadata(
      contentId: contentId,
      gateway: gateway,
      pluginId: pluginId,
      initialDetail: initialDetail,
      initialCatalog: initialCatalog != null && _containsPlayableCatalogEntry(initialCatalog!) ? initialCatalog : null,
    );
  }

  Future<PluginContentDetail> _loadDetail(SourceMediaMetadata metadata) async {
    try {
      return await metadata.detail;
    } on VideoPlayerLoadException {
      rethrow;
    } on Object {
      throw const VideoPlayerLoadException(code: 'video_detail_load_failed', location: '加载视频详情', message: '视频详情暂时无法加载，请检查数据源或网络后重试。');
    }
  }

  Future<PluginChaptersResult> _loadCatalog(SourceMediaMetadata metadata) async {
    try {
      return await metadata.catalog;
    } on VideoPlayerLoadException {
      rethrow;
    } on Object {
      throw const VideoPlayerLoadException(code: 'video_catalog_load_failed', location: '加载视频分组和选集', message: '视频分组或选集暂时无法加载，请稍后重试。');
    }
  }

  bool _containsPlayableCatalogEntry(PluginChaptersResult catalog) =>
      catalog.items.isNotEmpty || catalog.groups.any((group) => group.episodes.isNotEmpty);

  Future<PluginChapterContent> _loadEpisode(String contentId, String episodeId) async {
    try {
      return await gateway.getContent(pluginId: pluginId, id: contentId, chapterId: episodeId);
    } on VideoPlayerLoadException {
      rethrow;
    } on AppError catch (error) {
      if (error.code == AppErrorCode.sourceMediaResolutionFailed) {
        throw const VideoPlayerLoadException(
          code: 'video_external_resolver_failed',
          location: '解析外部播放地址',
          message: '外部播放地址解析失败，请稍后重试或更换线路。',
        );
      }
      throw const VideoPlayerLoadException(
        code: 'video_episode_resource_load_failed',
        location: '请求选集播放资源',
        message: '所选集的播放资源暂时无法获取，请稍后重试。',
      );
    } on Object {
      throw const VideoPlayerLoadException(
        code: 'video_episode_resource_load_failed',
        location: '请求选集播放资源',
        message: '所选集的播放资源暂时无法获取，请稍后重试。',
      );
    }
  }
}
