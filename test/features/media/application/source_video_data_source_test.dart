/// Diagnostic tests for the source-to-video-player adapter.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_video_player/mg_read_video_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/media/application/source_video_data_source.dart';

void main() {
  for (final enabled in [true, false]) {
    test('video resource resolution carries the captured global ad preference: $enabled', () async {
      final gateway = _ResolvingVideoGateway();
      final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId, adFilterEnabled: enabled);
      final video = await source.loadEpisode('video-1', groupId: 'default', episodeId: 'episode-1');
      expect(gateway.filters, [enabled]);
      expect(video.uri, 'http://127.0.0.1/resolved-video');
      expect(video.httpHeaders, {'Referer': 'https://source.example/'});
    });
  }
  test('deferred lines load on selection, cache metadata, and resolve only the selected media', () async {
    final gateway = _VideoGateway(failEpisodeResource: false, grouped: true, deferred: true);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);
    final initial = await source.load('video-1');
    expect(initial.groups.last.deferred, isTrue);
    expect(gateway.groupCalls, 0);
    expect(gateway.contentCalls, isEmpty);
    final group = await source.loadGroup('video-1', 'diff');
    expect(group.episodes.length, 3000);
    await source.loadGroup('video-1', 'diff');
    expect(gateway.groupCalls, 1);
    await source.loadEpisode('video-1', groupId: 'diff', episodeId: 'diff-2999');
    expect(gateway.contentCalls, ['diff-2999']);
  });
  test('failed deferred line remains retryable without losing the default line', () async {
    final gateway = _VideoGateway(failEpisodeResource: false, grouped: true, deferred: true)..groupFailure = true;
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);
    await source.load('video-1');
    await expectLater(source.loadGroup('video-1', 'diff'), throwsStateError);
    gateway.groupFailure = false;
    expect((await source.loadGroup('video-1', 'diff')).episodes, hasLength(3000));
    expect((await source.load('video-1')).groups.first.episodes, hasLength(1));
  });

  test('a rejected oversized group is not cached and can be retried', () async {
    final gateway = _VideoGateway(failEpisodeResource: false, grouped: true, deferred: true);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId, maximumEpisodes: 2);
    await source.load('video-1');
    await expectLater(source.loadGroup('video-1', 'diff'), throwsStateError);
    gateway.deferredCount = 2;
    expect((await source.loadGroup('video-1', 'diff')).episodes, hasLength(2));
    expect(gateway.groupCalls, 2);
  });

  test('late metadata from the previous video cannot overwrite the current selection', () async {
    final gate = Completer<void>();
    final gateway = _VideoGateway(failEpisodeResource: false, detailGate: gate, catalogGate: gate);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);
    final previous = source.load('video-1');
    final current = await source.load('video-2');
    gate.complete();
    await previous;
    final reloaded = await source.load('video-2');
    expect(reloaded.title, current.title);
    expect(reloaded.groups.single.episodes.single.id, 'other');
    expect(gateway.detailCalls, 2);
    expect(gateway.catalogCalls, 2);
  });

  test('loads missing detail and catalog concurrently', () async {
    final detailGate = Completer<void>();
    final catalogGate = Completer<void>();
    final gateway = _VideoGateway(failEpisodeResource: false, detailGate: detailGate, catalogGate: catalogGate);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);

    final loading = source.load('video-1');
    final concurrent = source.load('video-1');
    await Future<void>.delayed(Duration.zero);
    expect(gateway.detailCalls, 1);
    expect(gateway.catalogCalls, 1);
    detailGate.complete();
    catalogGate.complete();
    await loading;
    await concurrent;
  });

  test('resolves selected resource while autoplay waits for its gate', () async {
    final playbackGate = Completer<void>();
    final gateway = _VideoGateway(failEpisodeResource: false);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId, playbackGate: playbackGate.future);
    await source.load('video-1');

    var completed = false;
    final loading = source.loadEpisode('video-1', groupId: 'default', episodeId: 'episode-1').then((episode) {
      completed = true;
      return episode;
    });
    await Future<void>.delayed(Duration.zero);
    expect(gateway.contentCalls, <String>['episode-1']);
    expect(completed, isFalse);
    playbackGate.complete();
    await loading;
    expect(completed, isTrue);
  });

  test('loads catalog metadata without resolving every signed resource', () async {
    final gateway = _VideoGateway(failEpisodeResource: false);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);

    final content = await source.load('video-1');

    expect(gateway.contentCalls, isEmpty);
    expect(content.groups.single.episodes.single.uri, isNull);
  });

  test('playback uses the cached file while downloading resolves a fresh source resource', () async {
    final gateway = _VideoGateway(failEpisodeResource: false);
    final playbackGate = Completer<void>();
    final cachedUri = Uri.file('/offline/video.mp4');
    final source = SourceVideoDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      playbackGate: playbackGate.future,
      findCachedEpisode: (contentId, groupId, episodeId) async {
        expect((contentId, groupId, episodeId), ('video-1', 'default', 'episode-1'));
        return cachedUri;
      },
    );

    final download = await source.resolveDownloadEpisode('video-1', groupId: 'default', episodeId: 'episode-1');
    expect(download.uri, 'http://127.0.0.1/source-resource/episode-1');
    expect(gateway.contentCalls, ['episode-1']);
    playbackGate.complete();

    final playback = await source.loadEpisode('video-1', groupId: 'default', episodeId: 'episode-1');
    expect(playback.uri, cachedUri.toString());
    expect(playback.httpHeaders, isEmpty);
    expect(gateway.contentCalls, ['episode-1']);
  });

  test('refreshes an empty shelf placeholder instead of treating it as the video catalog', () async {
    final gateway = _VideoGateway(failEpisodeResource: false);
    final detail = await gateway.getDetail(pluginId: _pluginId, id: 'video-1');
    gateway.detailCalls = 0;
    final source = SourceVideoDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialDetail: detail,
      initialCatalog: PluginChaptersResult(pluginId: _pluginId, sourceName: '书架预览', items: const <PluginChapterSummary>[]),
    );

    final content = await source.load('video-1');

    expect(content.groups.single.episodes, isNotEmpty);
    expect(gateway.detailCalls, 0);
    expect(gateway.catalogCalls, 1);
  });

  test('resolves only the explicitly selected episode', () async {
    final gateway = _VideoGateway(failEpisodeResource: false);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);
    await source.load('video-1');

    final episode = await source.loadEpisode('video-1', groupId: 'default', episodeId: 'episode-1');

    expect(gateway.contentCalls, <String>['episode-1']);
    expect(episode.uri, 'http://127.0.0.1/source-resource/episode-1');
    expect(episode.httpHeaders['Referer'], 'https://source.example/');
  });

  test('preserves source groups for the player and resolves inside the selected group', () async {
    final gateway = _VideoGateway(failEpisodeResource: false, grouped: true);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);

    final content = await source.load('video-1');

    expect(content.groups.map((group) => group.title), <String>['Laoz', 'Diff']);
    expect(content.groups.map((group) => group.episodes.single.id), <String>['episode-1', 'episode-2']);
    final episode = await source.loadEpisode('video-1', groupId: 'diff', episodeId: 'episode-2');
    expect(episode.id, 'episode-2');
    expect(gateway.contentCalls, <String>['episode-2']);
  });

  test('reports a selected video resource failure with a stable location', () async {
    final gateway = _VideoGateway(failEpisodeResource: true);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);
    await source.load('video-1');

    await expectLater(
      source.loadEpisode('video-1', groupId: 'default', episodeId: 'episode-1'),
      throwsA(
        isA<VideoPlayerLoadException>()
            .having((failure) => failure.code, 'code', 'video_episode_resource_load_failed')
            .having((failure) => failure.location, 'location', '请求选集播放资源')
            .having((failure) => failure.message, 'message', '所选集的播放资源暂时无法获取，请稍后重试。'),
      ),
    );
  });

  test('surfaces an external media resolver failure without raw details', () async {
    final gateway = _VideoGateway(failEpisodeResource: false, episodeFailureCode: AppErrorCode.sourceMediaResolutionFailed);
    final source = SourceVideoDataSource(gateway: gateway, pluginId: _pluginId);
    await source.load('video-1');

    await expectLater(
      source.loadEpisode('video-1', groupId: 'default', episodeId: 'episode-1'),
      throwsA(
        isA<VideoPlayerLoadException>()
            .having((failure) => failure.code, 'code', 'video_external_resolver_failed')
            .having((failure) => failure.location, 'location', '解析外部播放地址')
            .having((failure) => failure.message, 'message', '外部播放地址解析失败，请稍后重试或更换线路。'),
      ),
    );
  });
}

const _pluginId = 'org.example.video';

final class _VideoGateway implements SourceContentGateway, SourceChapterGroupGateway {
  _VideoGateway({
    required this.failEpisodeResource,
    this.episodeFailureCode,
    this.grouped = false,
    this.deferred = false,
    this.detailGate,
    this.catalogGate,
  });

  final bool failEpisodeResource;
  final AppErrorCode? episodeFailureCode;
  final bool grouped;
  final bool deferred;
  int groupCalls = 0;
  int deferredCount = 3000;
  bool groupFailure = false;
  @override
  void invalidateChapterGroups(String pluginId, String id) {}
  @override
  Future<PluginChaptersResult> getChapterGroup({required String pluginId, required String id, required String groupId}) async {
    groupCalls++;
    if (groupFailure) throw StateError("unavailable");
    final items = List.generate(deferredCount, (i) => _episode(id: "diff-$i", title: "第 $i 集", order: i, group: "Diff"));
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: "Source",
      items: items,
      groups: [PluginMediaGroup(id: "diff", title: "Diff", order: 1, episodes: items)],
    );
  }

  final Completer<void>? detailGate;
  final Completer<void>? catalogGate;
  final List<String> contentCalls = <String>[];
  int detailCalls = 0;
  int catalogCalls = 0;

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async {
    detailCalls++;
    if (id == 'video-1') await detailGate?.future;
    return PluginContentDetail(
      pluginId: pluginId,
      sourceName: '示例视频源',
      summary: PluginContentSummary(
        id: id,
        title: '测试视频 $id',
        contentKind: PluginContentKind.video,
        author: null,
        url: null,
        coverUrl: null,
        description: null,
        language: null,
        status: PluginContentStatus.unknown,
        access: PluginAccessKind.free,
        wordCount: null,
        chapterCount: 1,
        publishedAt: null,
        updatedAt: null,
        latestChapter: null,
        categories: const <String>[],
        tags: const <String>[],
        attributes: const <PluginContentAttribute>[],
      ),
      aliases: const <String>[],
      catalogUrl: null,
    );
  }

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls++;
    if (id == 'video-1') await catalogGate?.future;
    final first = _episode(id: id == 'video-1' ? 'episode-1' : 'other', title: '第 1 集', order: 0, group: grouped ? 'Laoz' : null);
    final second = _episode(id: 'episode-2', title: '第 2 集', order: 0, group: 'Diff');
    return PluginChaptersResult(
      pluginId: pluginId,
      sourceName: '示例视频源',
      items: <PluginChapterSummary>[first, if (grouped && !deferred) second],
      groups: grouped
          ? <PluginMediaGroup>[
              PluginMediaGroup(id: 'laoz', title: 'Laoz', order: 0, episodes: <PluginChapterSummary>[first]),
              PluginMediaGroup(
                id: 'diff',
                title: 'Diff',
                order: 1,
                deferred: deferred,
                episodes: <PluginChapterSummary>[if (!deferred) second],
              ),
            ]
          : const <PluginMediaGroup>[],
    );
  }

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) async {
    contentCalls.add(chapterId);
    final failureCode = episodeFailureCode;
    if (failureCode != null) throw AppError.fromCode(failureCode);
    if (failEpisodeResource) throw StateError('https://private.example/signed-url');
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例视频源',
      contentKind: PluginContentKind.video,
      chapterId: chapterId,
      title: null,
      updatedAt: null,
      text: null,
      pages: const <PluginMangaPage>[],
      media: PluginMediaResource(
        url: Uri.parse('http://127.0.0.1/source-resource/$chapterId'),
        resourceType: PluginMediaResourceType.hls,
        resourcePolicy: PluginMediaResourcePolicy.sessionOnly,
        expiresAt: null,
        mimeType: 'application/vnd.apple.mpegurl',
        headers: const <String, String>{'Referer': 'https://source.example/'},
      ),
    );
  }

  @override
  Future<List<PluginSourceDescriptor>> listSources() => throw UnimplementedError();

  @override
  Future<PluginDiscoverResult> discover({
    required String pluginId,
    String? target,
    String? cursor,
    String? collectionId,
    int pageSize = 20,
  }) => throw UnimplementedError();

  @override
  Future<PluginSearchResult> search({required String pluginId, required String query, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();

  @override
  Future<PluginSearchSuggestionsResult> searchSuggestions({required String pluginId, String? cursor, int pageSize = 20}) =>
      throw UnimplementedError();
}

final class _ResolvingVideoGateway extends _VideoGateway implements SourceResourceGateway {
  _ResolvingVideoGateway() : super(failEpisodeResource: false);
  final filters = <bool?>[];

  @override
  Future<Uri> resolveResource(Uri url, {bool? filterVideoAds}) async {
    filters.add(filterVideoAds);
    return Uri.parse('http://127.0.0.1/resolved-video');
  }
}

PluginChapterSummary _episode({required String id, required String title, required int order, required String? group}) =>
    PluginChapterSummary(
      id: id,
      title: title,
      order: order,
      url: null,
      volumeTitle: group,
      wordCount: null,
      updatedAt: null,
      isLocked: false,
      attributes: const <PluginContentAttribute>[],
    );
