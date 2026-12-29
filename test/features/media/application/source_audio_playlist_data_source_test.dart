import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_audio_player/mg_read_audio_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/media/application/source_audio_playlist_data_source.dart';
import 'package:mg_read/features/media/application/source_audio_usage.dart';

void main() {
  test('a locked remembered selection falls back to the first playable track', () async {
    final gateway = _AudioGateway();
    final source = SourceAudioPlaylistDataSource(gateway: gateway, pluginId: _pluginId, initialTrackId: 'chapter:locked');
    final playlist = await source.loadPlaylist('audio:book-1');
    expect(playlist.tracks.single.id, 'chapter:free-1');
    expect(gateway.contentCalls, ['chapter:free-1']);
  });

  test('concurrent detail failures are translated for every caller and retryable', () async {
    final gateway = _AudioGateway(failDetail: true);
    final source = SourceAudioPlaylistDataSource(gateway: gateway, pluginId: _pluginId);
    final failure = throwsA(isA<AudioPlayerLoadException>().having((error) => error.code, 'code', 'audio_detail_load_failed'));
    await Future.wait([
      expectLater(source.loadPlaylist('audio:book-1'), failure),
      expectLater(source.loadTrackById('audio:book-1', trackId: 'chapter:free-1'), failure),
    ]);
    expect(gateway.detailCalls, 1);
    gateway.failDetail = false;
    expect((await source.loadPlaylist('audio:book-1')).tracks.single.id, 'chapter:free-1');
    expect(gateway.detailCalls, 2);
  });

  test('loads only the selected URL while exposing the complete catalog', () async {
    final gateway = _AudioGateway();
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialTrackId: 'chapter:free-2',
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    final playlist = await source.loadPlaylist('audio:book-1');

    expect(playlist.tracks.map((track) => track.id), <String>['chapter:free-2']);
    expect(playlist.tracks.single.sourceUrl, Uri.parse('https://example.test/books/book-1/chapters/chapter:free-2'));
    expect(playlist.tracks.single.artworkBytes, orderedEquals(<int>[1, 2, 3]));
    expect(playlist.queueEntries.map((entry) => entry.id), <String>[
      'chapter:free-1',
      'chapter:locked',
      'chapter:free-2',
      'chapter:free-3',
    ]);
    expect(playlist.queueEntries[1].isLocked, isTrue);
    expect(gateway.contentCalls, <String>['chapter:free-2']);
  });

  test('does not resolve a neighbouring expiring resource at startup', () async {
    final gateway = _AudioGateway(failingChapterId: 'chapter:free-3');
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialTrackId: 'chapter:free-2',
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    final playlist = await source.loadPlaylist('audio:book-1');

    expect(playlist.tracks.single.id, 'chapter:free-2');
    expect(gateway.contentCalls, <String>['chapter:free-2']);
  });

  test('reports a safe location when the selected resource is unavailable', () async {
    final source = SourceAudioPlaylistDataSource(
      gateway: _AudioGateway(failingChapterId: 'chapter:free-2'),
      pluginId: _pluginId,
      initialTrackId: 'chapter:free-2',
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    await expectLater(
      source.loadPlaylist('audio:book-1'),
      throwsA(
        isA<AudioPlayerLoadException>()
            .having((error) => error.code, 'code', 'audio_resource_request_failed')
            .having((error) => error.location, 'location', '章节播放地址解析')
            .having((error) => error.debugDetail, 'debugDetail', contains('fixture unavailable')),
      ),
    );
  });

  test('preserves public access errors, including a zero balance before playback', () async {
    final source = SourceAudioPlaylistDataSource(
      gateway: _AudioGateway(blocked: AppError.fromCode(AppErrorCode.sourceAccessBlocked, detail: '听时不足，请检查官方听时余额。')),
      pluginId: _pluginId,
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );
    await expectLater(
      source.loadPlaylist('audio:book-1'),
      throwsA(isA<AudioPlayerLoadException>().having((e) => e.message, 'message', '听时不足，请检查官方听时余额。')),
    );
  });

  test('declining metered continuation ends auto-play and asks again only on manual selection', () async {
    var prompts = 0;
    final controller = _CompletedController();
    addTearDown(controller.dispose);
    final gateway = _AudioGateway();
    final usage = SourceAudioUsage(
      pluginId: _pluginId,
      controller: controller,
      gateway: gateway,
      confirm: (_, _) async {
        prompts++;
        return false;
      },
      onStop: fail,
    );
    addTearDown(usage.close);
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialDetail: _detail(),
      initialCatalog: _catalog(),
      usage: usage,
    );
    for (var i = 0; i < 2; i++) {
      expect(await source.loadFollowingTracks('audio:book-1', afterTrackId: 'chapter:free-1', limit: 1), isEmpty);
    }
    expect(prompts, 1);
    await expectLater(source.loadTrackById('audio:book-1', trackId: 'chapter:free-2'), throwsA(isA<AudioPlayerLoadException>()));
    expect(prompts, 2);
    expect(usage.active, isFalse);
  });

  test('retains detail request failure diagnostics', () async {
    final source = SourceAudioPlaylistDataSource(gateway: _AudioGateway(failDetail: true), pluginId: _pluginId);

    await expectLater(
      source.loadPlaylist('audio:book-1'),
      throwsA(
        isA<AudioPlayerLoadException>()
            .having((error) => error.code, 'code', 'audio_detail_load_failed')
            .having((error) => error.location, 'location', '音频详情请求')
            .having((error) => error.debugDetail, 'debugDetail', contains('detail fixture failed')),
      ),
    );
  });

  test('retains catalog request failure diagnostics', () async {
    final source = SourceAudioPlaylistDataSource(gateway: _AudioGateway(failCatalog: true), pluginId: _pluginId);

    await expectLater(
      source.loadPlaylist('audio:book-1'),
      throwsA(
        isA<AudioPlayerLoadException>()
            .having((error) => error.code, 'code', 'audio_catalog_load_failed')
            .having((error) => error.location, 'location', '音频目录请求')
            .having((error) => error.debugDetail, 'debugDetail', contains('catalog fixture failed')),
      ),
    );
  });

  test('loads the next available chapters in bounded batches', () async {
    final gateway = _AudioGateway();
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    final tracks = await source.loadFollowingTracks('audio:book-1', afterTrackId: 'chapter:free-2', limit: 2);

    expect(tracks.map((track) => track.id), <String>['chapter:free-3']);
    expect(gateway.contentCalls, <String>['chapter:free-3']);
  });

  test('a transient failure stops the bounded batch without skipping ahead', () async {
    final gateway = _AudioGateway(failingChapterId: 'chapter:free-2');
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    await expectLater(
      source.loadFollowingTracks('audio:book-1', afterTrackId: 'chapter:free-1', limit: 2),
      throwsA(
        isA<AudioPlayerLoadException>()
            .having((error) => error.code, 'code', 'audio_resource_request_failed')
            .having((error) => error.debugDetail, 'debugDetail', contains('fixture unavailable')),
      ),
    );
    expect(gateway.contentCalls, <String>['chapter:free-2']);
  });

  test('distinguishes an unavailable next resource from the real queue end', () async {
    final source = SourceAudioPlaylistDataSource(
      gateway: _AudioGateway(failingChapterId: 'chapter:free-3'),
      pluginId: _pluginId,
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    await expectLater(
      source.loadFollowingTracks('audio:book-1', afterTrackId: 'chapter:free-2', limit: 1),
      throwsA(
        isA<AudioPlayerLoadException>()
            .having((error) => error.code, 'code', 'audio_resource_request_failed')
            .having((error) => error.debugDetail, 'debugDetail', contains('fixture unavailable')),
      ),
    );
    expect(await source.loadFollowingTracks('audio:book-1', afterTrackId: 'chapter:free-3', limit: 1), isEmpty);
  });

  test('resolves a catalog selection only when the listener chooses it', () async {
    final gateway = _AudioGateway();
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    final track = await source.loadTrackById('audio:book-1', trackId: 'chapter:free-3');

    expect(track.id, 'chapter:free-3');
    expect(gateway.contentCalls, <String>['chapter:free-3']);
  });

  test('shares one detail and catalog request across concurrent player reads', () async {
    final catalogGate = Completer<void>();
    final gateway = _AudioGateway(catalogGate: catalogGate);
    final source = SourceAudioPlaylistDataSource(gateway: gateway, pluginId: _pluginId);

    final playlist = source.loadPlaylist('audio:book-1');
    final selected = source.loadTrackById('audio:book-1', trackId: 'chapter:free-3');
    await Future<void>.delayed(Duration.zero);

    expect(gateway.detailCalls, 1);
    expect(gateway.catalogCalls, 1);
    catalogGate.complete();
    await Future.wait<Object>(<Future<Object>>[playlist, selected]);
    expect(gateway.detailCalls, 1);
    expect(gateway.catalogCalls, 1);
  });

  test('cancelling a pending catalog prevents resource requests without poisoning retries', () async {
    final gate = Completer<void>();
    final gateway = _AudioGateway(catalogGate: gate);
    final source = SourceAudioPlaylistDataSource(gateway: gateway, pluginId: _pluginId);
    final pending = source.loadPlaylist('audio:book-1');
    await Future<void>.delayed(Duration.zero);
    expect(gateway.catalogCalls, 1);
    source.cancelPendingLoads();
    gate.complete();
    await expectLater(pending, throwsA(isA<AudioPlayerLoadException>().having((e) => e.code, 'code', 'audio_load_cancelled')));
    expect(gateway.contentCalls, isEmpty);
    expect((await source.loadPlaylist('audio:book-1')).tracks.single.id, 'chapter:free-1');
    expect(gateway.catalogCalls, 1);
  });

  test('preserves refreshable resource lifetime metadata', () async {
    final expiresAt = DateTime.utc(2030, 1, 2);
    final source = SourceAudioPlaylistDataSource(
      gateway: _AudioGateway(resourcePolicy: PluginMediaResourcePolicy.refreshable, expiresAt: expiresAt),
      pluginId: _pluginId,
      initialTrackId: 'chapter:free-2',
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );

    final track = (await source.loadPlaylist('audio:book-1')).tracks.single;

    expect(track.resourcePolicy, AudioResourcePolicy.refreshable);
    expect(track.expiresAt, expiresAt);
  });

  test('cancels the Runtime resource scope when the session supersedes it', () async {
    final contentGate = Completer<void>();
    final gateway = _AudioGateway(contentGate: contentGate);
    final source = SourceAudioPlaylistDataSource(
      gateway: gateway,
      pluginId: _pluginId,
      initialTrackId: 'chapter:free-2',
      initialDetail: _detail(),
      initialCatalog: _catalog(),
    );
    final request = source.loadPlaylist('audio:book-1');
    await Future<void>.delayed(Duration.zero);

    source.cancelPendingLoads();

    expect(gateway.lastCancellation?.isCancelled, isTrue);
    contentGate.complete();
    await request;
  });
}

const _pluginId = 'org.example.audio';

PluginContentDetail _detail() => PluginContentDetail(
  pluginId: _pluginId,
  sourceName: '示例音频源',
  summary: PluginContentSummary(
    id: 'audio:book-1',
    title: '测试音频',
    contentKind: PluginContentKind.audio,
    author: '测试主播',
    url: Uri.parse('https://example.test/books/book-1'),
    coverUrl: null,
    coverBytes: const <int>[1, 2, 3],
    description: null,
    language: 'zh-CN',
    status: PluginContentStatus.ongoing,
    access: PluginAccessKind.mixed,
    wordCount: null,
    chapterCount: 4,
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

PluginChaptersResult _catalog() => PluginChaptersResult(
  pluginId: _pluginId,
  sourceName: '示例音频源',
  items: <PluginChapterSummary>[
    _chapter('chapter:free-1', 0),
    _chapter('chapter:locked', 1, isLocked: true),
    _chapter('chapter:free-2', 2),
    _chapter('chapter:free-3', 3),
  ],
);

PluginChapterSummary _chapter(String id, int order, {bool isLocked = false}) => PluginChapterSummary(
  id: id,
  title: '第${order + 1}集',
  order: order,
  url: Uri.parse('https://example.test/books/book-1/chapters/$id'),
  volumeTitle: null,
  wordCount: null,
  updatedAt: null,
  isLocked: isLocked,
  attributes: const <PluginContentAttribute>[],
);

class _CompletedController extends AudioPlayerController {
  @override
  AudioPlayerSnapshot get snapshot => AudioPlayerSnapshot(status: AudioPlayerStatus.ready, queue: const [], completed: true);
}

final class _AudioGateway implements SourceContentGateway, CancellableSourceContentGateway, SourceAudioUsageGateway {
  _AudioGateway({
    this.failingChapterId,
    this.blocked,
    this.catalogGate,
    this.contentGate,
    this.failDetail = false,
    this.failCatalog = false,
    this.resourcePolicy = PluginMediaResourcePolicy.sessionOnly,
    this.expiresAt,
  });

  final String? failingChapterId;
  final AppError? blocked;
  final Completer<void>? catalogGate;
  final Completer<void>? contentGate;
  bool failDetail;
  final bool failCatalog;
  final PluginMediaResourcePolicy resourcePolicy;
  final DateTime? expiresAt;
  PluginInvocationCancellation? lastCancellation;
  final List<String> contentCalls = <String>[];
  int detailCalls = 0;
  int catalogCalls = 0;

  @override
  Future<PluginAudioUsageReply> audioUsage(SourceAudioUsageInvocation invocation) => fail('Unexpected usage event');

  @override
  Future<PluginChapterContent> getContent({
    required String pluginId,
    required String id,
    required String chapterId,
    String? playbackSession,
  }) async {
    contentCalls.add(chapterId);
    if (blocked != null) throw blocked!;
    if (chapterId == failingChapterId) throw StateError('fixture unavailable');
    await contentGate?.future;
    return PluginChapterContent(
      pluginId: pluginId,
      sourceName: '示例音频源',
      audioUsage: playbackSession == null
          ? null
          : const PluginAudioUsageOffer(scope: 'test_session_0001', notice: '确认听时', remainingMs: 10000),
      contentKind: PluginContentKind.audio,
      chapterId: chapterId,
      title: null,
      updatedAt: null,
      text: null,
      pages: const <PluginMangaPage>[],
      media: PluginMediaResource(
        url: Uri.parse('http://127.0.0.1/source-resource/$chapterId'),
        resourceType: PluginMediaResourceType.audio,
        resourcePolicy: resourcePolicy,
        expiresAt: expiresAt,
        mimeType: 'audio/mpeg',
        headers: const <String, String>{},
      ),
    );
  }

  @override
  Future<T> runCancellable<T>(PluginInvocationCancellation cancellation, Future<T> Function() request) {
    lastCancellation = cancellation;
    return request();
  }

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async {
    detailCalls += 1;
    if (failDetail) throw StateError('detail fixture failed');
    return _detail();
  }

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async {
    catalogCalls += 1;
    if (failCatalog) throw StateError('catalog fixture failed');
    await catalogGate?.future;
    return _catalog();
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
