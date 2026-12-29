/// Audio-source to independent-player adapter.
///
/// Responsibilities:
/// - Expose the complete safe chapter catalog while resolving URLs on demand.
/// - Preserve proxy URLs, request headers and refresh policy as opaque data.
/// - Single-flight detail and catalog reads for the active collection.
/// - Cancel superseded Runtime resource calls and bound continuation attempts.
///
/// Notes:
/// - This is audio-only; it never creates a video group or shares player state.
/// - Locked or failed neighbouring entries never prevent a selected free track
///   from opening. Resource resolution remains part of the active session.
/// - Temporary failures stop a batch; only a structurally missing resource is
///   skipped, so recovery cannot silently jump over unheard chapters.
library;

import 'package:mg_read_audio_player/mg_read_audio_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'source_audio_usage.dart';
import 'source_media_metadata.dart';

/// Converts one audio source collection into the audio player's host port.
final class SourceAudioPlaylistDataSource implements AudioPlaylistQueueDataSource, AudioPlayerCancellationDataSource {
  SourceAudioPlaylistDataSource({
    required this.gateway,
    required this.pluginId,
    this.initialTrackId,
    this.initialDetail,
    this.initialCatalog,
    this.usage,
  });

  final SourceContentGateway gateway;
  final String pluginId;
  final String? initialTrackId;
  final PluginContentDetail? initialDetail;
  final PluginChaptersResult? initialCatalog;
  final SourceAudioUsage? usage;
  SourceMediaMetadata? _metadata;
  int _generation = 0;
  PluginInvocationCancellation? _resourceCancellation;

  @override
  void cancelPendingLoads() {
    _generation++;
    _resourceCancellation?.cancel();
    _resourceCancellation = null;
  }

  // Metadata is shared across readers and can outlive a cancelled request.
  // A late result must never start playback or cancel the new work's resource.
  void _checkGeneration(int generation) {
    if (generation != _generation) {
      throw const AudioPlayerLoadException(code: 'audio_load_cancelled', location: '音频加载', message: '本次音频加载已取消。');
    }
  }

  @override
  Future<AudioPlaylist> loadPlaylist(String collectionId) async {
    final metadata = _metadataFor(collectionId);
    final generation = _generation;
    final detail = await _loadDetail(metadata);
    _checkGeneration(generation);
    if (detail.summary.contentKind != PluginContentKind.audio) {
      throw const AudioPlayerLoadException(code: 'audio_source_kind_invalid', location: '音频详情', message: '当前内容不是可播放音频，请返回详情页后重试。');
    }
    if (detail.summary.id != collectionId) {
      throw const AudioPlayerLoadException(code: 'audio_detail_outdated', location: '音频详情', message: '当前详情已更新，请返回详情页后重新打开。');
    }
    final catalog = await _loadCatalog(metadata);
    _checkGeneration(generation);
    final chapter = _initialChapter(catalog);
    if (chapter == null) {
      throw const AudioPlayerLoadException(code: 'audio_catalog_no_playable_chapter', location: '音频目录', message: '目录中没有可播放的免费章节。');
    }
    final AudioTrack track;
    try {
      track = await _runResourceRequest(
        (cancellation) => _loadTrack(detail: detail, collectionId: collectionId, chapter: chapter, cancellation: cancellation),
      );
    } on AudioPlayerLoadException {
      rethrow;
    } on Object catch (error) {
      throw AudioPlayerLoadException(
        code: 'audio_selected_resource_unavailable',
        location: '所选章节的播放地址',
        message: '数据源未能返回可播放地址。请检查网络或稍后重试。',
        debugDetail: _sourceFailureDetail(error),
      );
    }
    return AudioPlaylist(
      collectionId: collectionId,
      title: detail.summary.title,
      creator: detail.summary.author,
      tracks: [track],
      queueEntries: <AudioQueueEntry>[
        for (final chapter in catalog.items)
          AudioQueueEntry(
            id: chapter.id,
            title: chapter.title,
            creator: detail.summary.author,
            artwork: detail.summary.coverUrl,
            isLocked: chapter.isLocked == true,
          ),
      ],
    );
  }

  PluginChapterSummary? _initialChapter(PluginChaptersResult catalog) {
    // A removed or locked remembered chapter falls back to the first playable one.
    PluginChapterSummary? first;
    for (final chapter in _availableChapters(catalog)) {
      first ??= chapter;
      if (initialTrackId == null || chapter.id == initialTrackId) return chapter;
    }
    return first;
  }

  Iterable<PluginChapterSummary> _availableChapters(PluginChaptersResult catalog) =>
      catalog.items.where((chapter) => chapter.isLocked != true);

  @override
  Future<AudioTrack> loadTrackById(String collectionId, {required String trackId}) async {
    final metadata = _metadataFor(collectionId);
    final generation = _generation;
    final detail = await _loadDetail(metadata);
    _checkGeneration(generation);
    final catalog = await _loadCatalog(metadata);
    _checkGeneration(generation);
    final chapter = _availableChapters(catalog).where((item) => item.id == trackId).firstOrNull;
    if (detail.summary.id != collectionId || detail.summary.contentKind != PluginContentKind.audio || chapter == null) {
      throw const AudioPlayerLoadException(code: 'audio_selected_chapter_unavailable', location: '所选章节', message: '所选章节已下架、锁定或不在当前目录中。');
    }
    return _runResourceRequest(
      (cancellation) => _loadTrack(detail: detail, collectionId: collectionId, chapter: chapter, cancellation: cancellation),
    );
  }

  @override
  Future<List<AudioTrack>> loadFollowingTracks(String collectionId, {required String afterTrackId, required int limit}) async {
    if (limit <= 0) return const <AudioTrack>[];
    final metadata = _metadataFor(collectionId);
    final generation = _generation;
    final detail = await _loadDetail(metadata);
    _checkGeneration(generation);
    if (detail.summary.id != collectionId || detail.summary.contentKind != PluginContentKind.audio) {
      return const <AudioTrack>[];
    }
    final catalog = await _loadCatalog(metadata);
    _checkGeneration(generation);
    final following = _availableChapters(
      catalog,
    ).skipWhile((chapter) => chapter.id != afterTrackId).skip(1).take(limit).toList(growable: false);
    if (following.isEmpty) return const <AudioTrack>[];
    return _runResourceRequest((cancellation) async {
      final tracks = <AudioTrack>[];
      for (final chapter in following) {
        _checkGeneration(generation);
        try {
          tracks.add(
            await _loadTrack(detail: detail, collectionId: collectionId, chapter: chapter, cancellation: cancellation, following: true),
          );
        } on AudioPlayerLoadException catch (error) {
          // An empty continuation ends auto-play without the network retry loop.
          if (error.code == SourceAudioUsage.declined.code) return tracks;
          if (error.code != 'audio_resource_missing') rethrow;
          // A structurally missing resource is the only safe reason to skip a
          // chapter. Network/Runtime failures must stop this bounded batch so
          // a later retry cannot silently jump over unheard content.
        } on Object catch (error) {
          throw AudioPlayerLoadException(
            code: 'audio_continuation_unavailable',
            location: '下一章节的播放地址',
            message: '下一章节暂时无法加载，请检查网络后重试。',
            debugDetail: _sourceFailureDetail(error),
          );
        }
      }
      if (tracks.isEmpty) {
        throw const AudioPlayerLoadException(
          code: 'audio_continuation_unavailable',
          location: '下一章节的播放地址',
          message: '下一章节暂时无法加载，请检查网络后重试。',
        );
      }
      return tracks;
    });
  }

  Future<T> _runResourceRequest<T>(Future<T> Function(PluginInvocationCancellation cancellation) operation) async {
    _resourceCancellation?.cancel();
    final cancellation = PluginInvocationCancellation();
    _resourceCancellation = cancellation;
    try {
      return await operation(cancellation);
    } finally {
      if (identical(_resourceCancellation, cancellation)) {
        _resourceCancellation = null;
      }
    }
  }

  SourceMediaMetadata _metadataFor(String collectionId) {
    final current = _metadata;
    if (current != null && current.contentId == collectionId) return current;
    if (current != null) cancelPendingLoads();
    return _metadata = SourceMediaMetadata(
      contentId: collectionId,
      gateway: gateway,
      pluginId: pluginId,
      initialDetail: initialDetail,
      initialCatalog: initialCatalog,
    );
  }

  Future<PluginContentDetail> _loadDetail(SourceMediaMetadata metadata) async {
    try {
      return await metadata.detail;
    } on Object catch (error) {
      if (error is AudioPlayerLoadException) rethrow;
      throw AudioPlayerLoadException(
        code: 'audio_detail_load_failed',
        location: '音频详情请求',
        message: '数据源音频详情加载失败。',
        debugDetail: _sourceFailureDetail(error),
      );
    }
  }

  Future<PluginChaptersResult> _loadCatalog(SourceMediaMetadata metadata) async {
    try {
      return await metadata.catalog;
    } on Object catch (error) {
      if (error is AudioPlayerLoadException) rethrow;
      throw AudioPlayerLoadException(
        code: 'audio_catalog_load_failed',
        location: '音频目录请求',
        message: '数据源音频目录加载失败。',
        debugDetail: _sourceFailureDetail(error),
      );
    }
  }

  Future<AudioTrack> _loadTrack({
    required PluginContentDetail detail,
    required String collectionId,
    required PluginChapterSummary chapter,
    required PluginInvocationCancellation cancellation,
    bool following = false,
  }) async {
    late final PluginChapterContent content;
    try {
      content = await runCancellableSourceRequest(
        gateway,
        cancellation,
        () => usage == null
            ? gateway.getContent(pluginId: pluginId, id: collectionId, chapterId: chapter.id)
            : usage!.gateway.getContent(pluginId: pluginId, id: collectionId, chapterId: chapter.id, playbackSession: usage!.session),
      );
    } on Object catch (error) {
      if (error is AudioPlayerLoadException) rethrow;
      final reason = error is AppError && error.code == AppErrorCode.sourceAccessBlocked ? error.detail?.trim() : null;
      throw AudioPlayerLoadException(
        code: 'audio_resource_request_failed',
        location: '章节播放地址解析',
        message: reason != null && reason.isNotEmpty && reason.length <= 180 && !reason.contains(RegExp(r'[\x00-\x1f]'))
            ? reason
            : '数据源解析“${chapter.title}”的播放地址失败。',
        debugDetail: _sourceFailureDetail(error),
      );
    }
    final media = content.media;
    if (content.contentKind != PluginContentKind.audio || media == null) {
      throw const AudioPlayerLoadException(code: 'audio_resource_missing', location: '播放地址', message: '数据源没有返回该章节的可播放地址。');
    }
    final track = AudioTrack(
      id: chapter.id,
      title: chapter.title,
      collectionTitle: detail.summary.title,
      creator: detail.summary.author,
      sourceUrl: chapter.url ?? detail.catalogUrl ?? detail.summary.url,
      resource: await resolveSourceResource(gateway, media.url),
      artwork: detail.summary.coverUrl,
      artworkBytes: detail.summary.coverBytes,
      resourcePolicy: media.resourcePolicy == PluginMediaResourcePolicy.refreshable
          ? AudioResourcePolicy.refreshable
          : AudioResourcePolicy.sessionOnly,
      expiresAt: media.expiresAt,
      httpHeaders: media.headers,
    );
    if (content.audioUsage case final offer?) {
      if (usage == null) throw const AudioPlayerLoadException(code: 'audio_usage_unsupported', location: '听时播放', message: '请更新播放器后使用听时。');
      await usage!.authorize(offer, track, cancellation, following: following);
    }
    return track;
  }
}

String _sourceFailureDetail(Object error) {
  final text = error.toString().trim();
  final detail = text.isEmpty ? error.runtimeType.toString() : text;
  return detail.length <= 512 ? detail : detail.substring(0, 512);
}
