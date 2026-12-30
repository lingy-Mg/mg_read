/// Grouped source-detail catalog coverage.
///
/// Verifies that source-owned groups survive the detail projection, switch the
/// visible episode grid, and reach the video-player callback unchanged.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/features/plugins/application/source_content_gateway.dart';
import 'package:mg_read/features/discovery/presentation/source_content_detail_sheet.dart';

void main() {
  testWidgets('BT catalog shows named releases without autoplay or episode numbers', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    PluginChapterSummary? selected;
    final gateway = _TorrentGateway();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: _GroupedVideoDetailHost(
          gateway: gateway,
          onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) async {
            selected = chapter;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('开始播放'), findsNothing);
    expect(find.text('选集播放'), findsNothing);
    final release = find.text(gateway.release.title);
    final scroll = find.descendant(of: find.byKey(const Key('source-content-detail-sheet')), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(release, 200, scrollable: scroll.first);
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(tester.element(release), alignment: .5);
    await tester.pumpAndSettle();
    for (final fact in ['1080P', '5.4GB', '发布 昨天', '做种 2916', '下载 0', '完成 2.1w']) {
      expect(find.text(fact), findsOneWidget);
    }
    expect(tester.widget<Text>(release).maxLines, isNull);
    expect(selected, isNull);
    await tester.tap(release);
    await tester.pumpAndSettle();
    expect(selected?.id, gateway.release.id);
  });

  testWidgets('TV detail allows remote episode activation with enlarged text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    PluginChapterSummary? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTvTheme(AppTheme.dark()),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: TvModeScope(
            enabled: true,
            onChanged: (_) {},
            child: TvRemoteShortcuts(child: child!),
          ),
        ),
        home: _GroupedVideoDetailHost(
          onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) async {
            selected = chapter;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Cross from the summary into the independent catalog, then traverse vertically.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    for (var i = 0; i < 16; i++) {
      if (FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<TvFocusable>()?.key.toString().contains(
            'source-detail-episode-',
          ) ==
          true) {
        break;
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, isNotNull);
    expect(tester.takeException(), isNull);
  });

  setUpAll(() async {
    final miSans = FontLoader('packages/novel_reader_ui/MiSans')
      ..addFont(rootBundle.load('packages/novel_reader_ui/assets/fonts/MiSansVF.ttf'));
    final materialIcons = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait(<Future<void>>[miSans.load(), materialIcons.load()]);
  });

  testWidgets('deferred detail line retries and reuses the complete loaded line', (tester) async {
    final gateway = _DeferredVideoGateway();
    PluginChaptersResult? forwarded;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: _GroupedVideoDetailHost(
          gateway: gateway,
          onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) async {
            forwarded = firstCatalogPage;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find.descendant(of: find.byKey(const Key('source-content-detail-sheet')), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.byKey(const Key('source-detail-group-tabs')), 240, scrollable: scroll);
    await tester.tap(find.byKey(const Key('source-detail-group-diff')));
    await tester.pumpAndSettle();
    expect(find.text('加载失败，点击重试'), findsOneWidget);
    gateway.fail = false;
    await tester.tap(find.text('加载失败，点击重试'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('source-detail-episode-diff-diff-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-detail-group-laoz')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('source-detail-group-diff')));
    await tester.pumpAndSettle();
    expect(gateway.calls, 2);
    await tester.tap(find.byKey(const Key('source-detail-episode-diff-diff-1')));
    await tester.pumpAndSettle();
    expect(forwarded!.groups.last.deferred, isFalse);
    expect(forwarded!.groups.last.episodes, hasLength(2));
  });

  testWidgets('detail switches source groups and forwards them to video playback', (tester) async {
    PluginChaptersResult? forwardedCatalog;
    PluginChapterSummary? forwardedEpisode;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        home: _GroupedVideoDetailHost(
          onVideoEpisodeRequested: ({required detail, required firstCatalogPage, required chapter}) async {
            forwardedCatalog = firstCatalogPage;
            forwardedEpisode = chapter;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('选集播放'), findsOneWidget);
    expect(find.text('共 4 集 · 2 个分组'), findsOneWidget);
    expect(find.byKey(const Key('source-detail-group-laoz')), findsOneWidget);
    expect(find.byKey(const Key('source-detail-group-diff')), findsOneWidget);
    expect(find.byKey(const Key('source-detail-episode-laoz-laoz-1')), findsOneWidget);
    expect(find.byKey(const Key('source-detail-episode-diff-diff-1')), findsNothing);
    expect(find.text('开始播放'), findsOneWidget);
    expect(find.textContaining('作者未知'), findsNothing);
    expect(find.textContaining('字数'), findsNothing);
    expect(find.text('开始阅读'), findsNothing);
    final verticalScroll = find.descendant(of: find.byKey(const Key('source-content-detail-sheet')), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(find.byKey(const Key('source-detail-group-tabs')), 240, scrollable: verticalScroll.first);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('source-detail-group-laoz'))).height, greaterThanOrEqualTo(AppSpacing.minimumTouchTarget));
    expect(find.byKey(const Key('source-detail-episode-laoz-laoz-1')).hitTestable(), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/source_content_detail_grouped_video_phone_light.png'));

    await tester.tap(find.byKey(const Key('source-detail-group-diff')));
    await tester.pump();

    expect(find.byKey(const Key('source-detail-episode-laoz-laoz-1')), findsNothing);
    expect(find.byKey(const Key('source-detail-episode-diff-diff-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('source-detail-episode-diff-diff-1')));
    await tester.pumpAndSettle();

    expect(forwardedCatalog?.groups.map((group) => group.title), <String>['Laoz', 'Diff']);
    expect(forwardedEpisode?.id, 'diff-1');
  });
}

class _TorrentGateway extends _GroupedVideoGateway {
  final release = _episode(
    id: 'btih:0123456789abcdef0123456789abcdef01234567',
    title: 'Fixture.2026.Extended.Cut.1080p.WEB-DL.DDP5.1.Atmos.HDR.10bit.x265.mkv',
    order: 0,
    group: '磁力资源',
    attributes: const [
      PluginContentAttribute(key: 'resolution', label: '清晰度', value: '1080P'),
      PluginContentAttribute(key: 'size', label: '大小', value: '5.4GB'),
      PluginContentAttribute(key: 'published', label: '发布', value: '昨天'),
      PluginContentAttribute(key: 'seeds', label: '做种', value: '2916'),
      PluginContentAttribute(key: 'peers', label: '下载', value: '0'),
      PluginContentAttribute(key: 'completed', label: '完成', value: '2.1w'),
    ],
  );

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: '测试',
    items: [release],
    groups: [
      PluginMediaGroup(id: 'mgread.btih.v1', title: '磁力资源', order: 0, episodes: [release]),
    ],
  );
}

class _GroupedVideoDetailHost extends StatefulWidget {
  const _GroupedVideoDetailHost({required this.onVideoEpisodeRequested, this.gateway = const _GroupedVideoGateway()});
  final SourceContentGateway gateway;

  final SourceVideoEpisodeRequested onVideoEpisodeRequested;

  @override
  State<_GroupedVideoDetailHost> createState() => _GroupedVideoDetailHostState();
}

class _GroupedVideoDetailHostState extends State<_GroupedVideoDetailHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSourceContentDetailSheet(
        context,
        gateway: widget.gateway,
        pluginId: _pluginId,
        id: _contentId,
        onVideoEpisodeRequested: widget.onVideoEpisodeRequested,
      );
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

class _GroupedVideoGateway implements SourceContentGateway {
  const _GroupedVideoGateway();

  @override
  Future<PluginContentDetail> getDetail({required String pluginId, required String id}) async => _detail;

  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => _catalog;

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

  @override
  Future<PluginChapterContent> getContent({required String pluginId, required String id, required String chapterId}) =>
      throw UnimplementedError();
}

const _pluginId = 'org.example.grouped-video';
const _contentId = 'video-1';

final _laozEpisodes = <PluginChapterSummary>[
  _episode(id: 'laoz-1', title: '第01集', order: 0, group: 'Laoz'),
  _episode(id: 'laoz-2', title: '第02集', order: 1, group: 'Laoz'),
];
final _diffEpisodes = <PluginChapterSummary>[
  _episode(id: 'diff-1', title: '第01集', order: 0, group: 'Diff'),
  _episode(id: 'diff-2', title: '第02集', order: 1, group: 'Diff'),
];

final _catalog = PluginChaptersResult(
  pluginId: _pluginId,
  sourceName: '分组视频源',
  items: <PluginChapterSummary>[..._laozEpisodes, ..._diffEpisodes],
  groups: <PluginMediaGroup>[
    PluginMediaGroup(id: 'laoz', title: 'Laoz', order: 0, episodes: _laozEpisodes),
    PluginMediaGroup(id: 'diff', title: 'Diff', order: 1, episodes: _diffEpisodes),
  ],
);

final _detail = PluginContentDetail(
  pluginId: _pluginId,
  sourceName: '分组视频源',
  summary: PluginContentSummary(
    id: _contentId,
    title: '分组动画',
    contentKind: PluginContentKind.video,
    coverOrientation: PluginCoverOrientation.portrait,
    author: null,
    url: null,
    coverUrl: null,
    description: '用于验证详情与播放器之间的分组传递。',
    language: 'zh-CN',
    status: PluginContentStatus.ongoing,
    access: PluginAccessKind.free,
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

PluginChapterSummary _episode({
  required String id,
  required String title,
  required int order,
  required String group,
  List<PluginContentAttribute> attributes = const [],
}) => PluginChapterSummary(
  id: id,
  title: title,
  order: order,
  url: null,
  volumeTitle: group,
  wordCount: null,
  updatedAt: null,
  isLocked: false,
  attributes: attributes,
);

final class _DeferredVideoGateway extends _GroupedVideoGateway implements SourceChapterGroupGateway {
  bool fail = true;
  int calls = 0;
  @override
  Future<PluginChaptersResult> getChapters({required String pluginId, required String id}) async => PluginChaptersResult(
    pluginId: pluginId,
    sourceName: 'Source',
    items: _laozEpisodes,
    groups: [
      _catalog.groups.first,
      PluginMediaGroup(id: 'diff', title: 'Diff', order: 1, deferred: true, episodes: []),
    ],
  );
  @override
  Future<PluginChaptersResult> getChapterGroup({required String pluginId, required String id, required String groupId}) async {
    calls++;
    if (fail) throw StateError('Retry');
    return _catalog;
  }

  @override
  void invalidateChapterGroups(String pluginId, String id) {}
}
