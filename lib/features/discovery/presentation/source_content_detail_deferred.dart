/// 书架详情的本地优先延迟装载层。
///
/// 职责：
/// - 长按后立即显示内存中的书架摘要和定制操作栏。
/// - 异步接入持久化目录预览，再交给共享详情页后台刷新数据源内容。
///
/// 注意：
/// - 本层不访问数据库或 Runtime；所有 IO 由传入 Future 与 gateway 持有。
/// - 本地种子失败时保留可操作的缓存预览，不让面板退化为无响应状态。
part of 'source_content_detail_sheet.dart';

/// Local-first inputs resolved from a persisted shelf item.
final class SourceContentDetailSeed {
  const SourceContentDetailSeed({
    required this.pluginId,
    required this.pluginVersion,
    required this.id,
    required this.initialDetail,
    required this.initialCatalog,
  });

  final String pluginId;
  final String pluginVersion;
  final String id;
  final PluginContentDetail initialDetail;
  final PluginChaptersResult initialCatalog;
}

/// Opens the shelf detail surface immediately and updates its mounted preview
/// as the persisted seed and source results arrive.
Future<void> showDeferredSourceContentDetailSheet(
  BuildContext context, {
  required Future<SourceContentDetailSeed> seed,
  required PluginContentDetail previewDetail,
  required String previewPluginVersion,
  required SourceContentGateway gateway,
  required SourceDetailShelfState shelfState,
  required SourceShelfActionRequested onShelfAction,
  required SourceStartReadingRequested onStartReading,
  SourceTextChapterRequested? onTextChapterRequested,
  SourceComicChapterRequested? onComicChapterRequested,
  SourceAudioChapterRequested? onAudioChapterRequested,
  SourceVideoEpisodeRequested? onVideoEpisodeRequested,
  SourceExternalUrlLauncher? onExternalUrlRequested,
  bool isCoverBlurred = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: AppMotion.overlayStyle(context),
    isScrollControlled: true,
    enableDrag: !TvModeScope.isEnabled(context),
    constraints: TvModeScope.isEnabled(context) ? const BoxConstraints(maxWidth: 1200) : null,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: motionOverlayBuilder(
      context,
      (_) => FractionallySizedBox(
        heightFactor: 0.92,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: _DeferredSourceDetailScreen(
            seed: seed,
            previewDetail: previewDetail,
            previewPluginVersion: previewPluginVersion,
            gateway: gateway,
            shelfState: shelfState,
            onShelfAction: onShelfAction,
            onStartReading: onStartReading,
            isCoverBlurred: isCoverBlurred,
            onTextChapterRequested: onTextChapterRequested,
            onComicChapterRequested: onComicChapterRequested,
            onAudioChapterRequested: onAudioChapterRequested,
            onVideoEpisodeRequested: onVideoEpisodeRequested,
            onExternalUrlRequested: onExternalUrlRequested ?? _launchSystemBrowser,
          ),
        ),
      ),
    ),
  );
}

class _DeferredSourceDetailScreen extends StatelessWidget {
  const _DeferredSourceDetailScreen({
    required this.seed,
    required this.previewDetail,
    required this.previewPluginVersion,
    required this.gateway,
    required this.shelfState,
    required this.onShelfAction,
    required this.onStartReading,
    required this.onTextChapterRequested,
    required this.onComicChapterRequested,
    required this.onAudioChapterRequested,
    required this.onVideoEpisodeRequested,
    required this.onExternalUrlRequested,
    this.isCoverBlurred = false,
  });

  final Future<SourceContentDetailSeed> seed;
  final PluginContentDetail previewDetail;
  final String previewPluginVersion;
  final SourceContentGateway gateway;
  final SourceDetailShelfState shelfState;
  final SourceShelfActionRequested onShelfAction;
  final SourceStartReadingRequested onStartReading;
  final bool isCoverBlurred;
  final SourceTextChapterRequested? onTextChapterRequested;
  final SourceComicChapterRequested? onComicChapterRequested;
  final SourceAudioChapterRequested? onAudioChapterRequested;
  final SourceVideoEpisodeRequested? onVideoEpisodeRequested;
  final SourceExternalUrlLauncher onExternalUrlRequested;

  @override
  Widget build(BuildContext context) => FutureBuilder<SourceContentDetailSeed>(
    future: seed,
    builder: (context, snapshot) {
      final data = snapshot.data;
      final pluginId = data?.pluginId ?? previewDetail.pluginId;
      final id = data?.id ?? previewDetail.summary.id;
      final detail = data?.initialDetail ?? previewDetail;
      return _SourceDetailScreen(
        key: ValueKey((pluginId, id)),
        gateway: gateway,
        pluginId: pluginId,
        pluginVersion: data?.pluginVersion ?? previewPluginVersion,
        id: id,
        initialContent: previewDetail.summary,
        initialDetail: detail,
        initialCatalog: data?.initialCatalog,
        initialSourceName: detail.sourceName,
        sourceVariants: const <SourceSearchHit>[],
        onSourceVariantRequested: null,
        relatedContents: const <PluginContentSummary>[],
        onTextChapterRequested: onTextChapterRequested,
        onComicChapterRequested: onComicChapterRequested,
        onAudioChapterRequested: onAudioChapterRequested,
        onVideoEpisodeRequested: onVideoEpisodeRequested,
        onAddToShelf: null,
        onRemoveFromShelf: null,
        shelfState: shelfState,
        onExternalUrlRequested: onExternalUrlRequested,
        onShelfAction: onShelfAction,
        onStartReading: onStartReading,
        isCoverBlurred: isCoverBlurred,
        isModalSheet: true,
        waitingForSeed: data == null && !snapshot.hasError,
        seedFailed: snapshot.hasError,
      );
    },
  );
}
