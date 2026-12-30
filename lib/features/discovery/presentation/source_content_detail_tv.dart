/// TV 内容详情：影视使用全宽首屏，其他媒体的摘要和目录分栏独立滚动。
/// 来源标题、分组和章节保持原样；本文件不执行 IO，简介在遥控可读弹窗展开。
part of 'source_content_detail_sheet.dart';

Future<bool> _confirmTvFavoriteRemoval(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(
        context,
        (context) => TvDiscoveryDialog(
          key: const Key('tv-favorite-removal-confirmation'),
          title: '移出收藏',
          actions: [
            TvFocusable(autofocus: true, onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            TvFocusable(onPressed: () => Navigator.pop(context, true), child: const Text('移出')),
          ],
          child: Text('确定要将《$title》移出收藏吗？'),
        ),
      ),
    ) ??
    false;

class _TvContentDetail extends StatelessWidget {
  const _TvContentDetail({required this.body, required this.canPlay, required this.canChangeShelf});
  final _SourceDetailBody body;
  final bool canPlay;
  final bool canChangeShelf;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) => _page(context, bounds.biggest));

  Widget _page(BuildContext context, Size viewport) {
    final detail = body.bundle.detail;
    final content = detail.summary;
    final catalog = body.bundle.chapters;
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    final video = content.contentKind == PluginContentKind.video;
    final audio = content.contentKind == PluginContentKind.audio;
    final recommendations = _recommendationCandidates(
      body.relatedContents,
      excludedId: content.id,
    ).where((candidate) => candidate.contentKind == content.contentKind).toList();
    final labels = <String>{...content.categories, ...content.tags, ..._displayAttributes(content.attributes).map((value) => value.value)};
    void play(PluginChapterSummary chapter, PluginChaptersResult chapters, {bool resume = false}) => unawaited(
      _openTextChapter(
        context,
        gateway: body.gateway,
        detail: detail,
        firstCatalogPage: chapters,
        chapter: chapter,
        resume: resume,
        onTextChapterRequested: body.onTextChapterRequested,
        onComicChapterRequested: body.onComicChapterRequested,
        onAudioChapterRequested: body.onAudioChapterRequested,
        onVideoEpisodeRequested: body.onVideoEpisodeRequested,
      ),
    );
    if (video) {
      return _TvVideoDetail(
        body: body,
        canPlay: canPlay,
        canChangeShelf: canChangeShelf,
        play: play,
        recommendations: recommendations,
        labels: labels,
      );
    }
    final wide = viewport.width >= 1200;
    final stacked = wide && viewport.height >= 760;
    final text = theme.textTheme;
    final playInk = canPlay ? tokens.pageBackground : tokens.mutedText;
    final actionPadding = wide ? const EdgeInsets.symmetric(horizontal: 24, vertical: 16) : const EdgeInsets.all(12);
    final canAdd = body.shelfState == SourceDetailShelfState.canAdd;
    Widget actionLabel(IconData icon, String label, {Color? color}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (wide) ...[Icon(icon, color: color), const SizedBox(width: 8)],
        Flexible(
          child: Text(label, style: (wide ? text.titleMedium : text.bodyMedium)?.copyWith(color: color)),
        ),
      ],
    );

    return TvDiscoveryWorkspace(
      key: const Key('source-content-detail-sheet'),
      sidebarFraction: wide ? .34 : .38,
      maxSidebarWidth: AppSpacing.readableContentMaxWidth,
      sidebar: ListView(
        key: const Key('tv-video-detail-summary'),
        padding: const EdgeInsets.all(4),
        children: [
          _TvDetailSummary(detail: detail, stacked: stacked, height: viewport.height),
          const SizedBox(height: 20),
          Wrap(
            alignment: stacked ? WrapAlignment.center : WrapAlignment.start,
            spacing: 12,
            runSpacing: 12,
            children: [
              TvFocusable(
                key: const Key('source-detail-start-reading'),
                autofocus: canPlay,
                backgroundColor: canPlay ? theme.colorScheme.onSurface : tokens.mutedSurface,
                padding: actionPadding,
                onPressed: canPlay ? () => play(catalog.items.first, catalog, resume: true) : null,
                child: actionLabel(
                  audio ? Icons.play_arrow_rounded : Icons.menu_book_rounded,
                  body.isRefreshing
                      ? '正在加载…'
                      : audio
                      ? '开始收听'
                      : '开始阅读',
                  color: playInk,
                ),
              ),
              TvFocusable(
                key: const Key('source-detail-add-shelf'),
                padding: actionPadding,
                onPressed: canChangeShelf ? () => canAdd ? body.onSaveToShelf(detail) : body.onRemoveFromShelfRequested(content) : null,
                child: actionLabel(
                  canAdd ? Icons.add_rounded : Icons.bookmark_added_outlined,
                  body.isSavingToShelf || body.isRemovingFromShelf
                      ? '正在处理…'
                      : canAdd
                      ? '加入收藏'
                      : '移出收藏',
                ),
              ),
            ],
          ),
          if (body.sourceVariants.length > 1 && body.onSourceVariantRequested != null) ...[
            const SizedBox(height: 12),
            TvFocusable(
              key: const Key('source-detail-source-variants'),
              onPressed: () => showSourceContentVariantPicker(
                context,
                variants: body.sourceVariants,
                selectedPluginId: detail.pluginId,
                selectedContentId: content.id,
                onSelected: body.onSourceVariantRequested!,
              ),
              child: Text('切换来源 · ${body.sourceVariants.length}'),
            ),
          ],
          if (labels.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              labels.take(6).join(' · '),
              textAlign: stacked ? TextAlign.center : TextAlign.start,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: (wide ? text.bodyLarge : text.bodyMedium)?.copyWith(color: tokens.mutedText),
            ),
          ],
          const SizedBox(height: 16),
          TvFocusable(
            key: const Key('tv-video-detail-description'),
            padding: EdgeInsets.all(wide ? 20 : 12),
            onPressed: () => showTvDiscoveryText(
              context,
              title: content.title,
              text: [
                content.title,
                detail.sourceName,
                if (content.author != null) content.author!,
                labels.join(' · '),
                content.description ?? '暂无简介',
              ].where((value) => value.trim().isNotEmpty).join('\n\n'),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('内容简介', style: wide ? text.titleMedium : text.bodyMedium)),
                    const Icon(Icons.chevron_right_rounded),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  content.description ?? '暂无简介',
                  maxLines: stacked ? 6 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: (wide ? text.bodyLarge : text.bodyMedium)?.copyWith(color: tokens.mutedText),
                ),
              ],
            ),
          ),
          if ((detail.catalogUrl ?? content.url) != null) ...[
            const SizedBox(height: 12),
            TvFocusable(
              key: const Key('source-detail-catalog-url'),
              onPressed: () => unawaited(body._openUrl(context, detail.catalogUrl ?? content.url)),
              child: actionLabel(Icons.open_in_new_rounded, '打开来源页面'),
            ),
          ],
        ],
      ),
      child: LayoutBuilder(
        builder: (context, pane) => ListView(
          key: const Key('tv-detail-catalog-scroll'),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            _DetailCatalogSection(
              catalog: catalog,
              gateway: body.gateway,
              contentId: content.id,
              contentKind: content.contentKind,
              isRefreshing: body.isRefreshing,
              chapterTotal: _chapterTotal(detailTotal: content.chapterCount, loadedCount: catalog.items.length),
              visibleChapterCount: body.visibleChapterCount,
              onLoadMore: body.onLoadMore,
              onChapterSelected: play,
              onOpenUrl: body._openUrl,
            ),
            if (recommendations.isNotEmpty && body.onRecommendationRequested != null) ...[
              const SizedBox(height: 28),
              Text('相关推荐', style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              _TvDetailRecommendations(
                items: recommendations,
                paneHeight: pane.maxHeight,
                onSelected: (item) => unawaited(body.onRecommendationRequested!(item)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

double _tvCoverHeightFactor(PluginCoverOrientation orientation) => switch (orientation) {
  PluginCoverOrientation.portrait => AppSpacing.discoveryCoverAspectRatio,
  PluginCoverOrientation.square => 1,
  PluginCoverOrientation.landscape => 9 / 16,
};

Widget _tvDetailCover(PluginContentSummary item, double width) => DiscoveryBookCover(
  title: item.title,
  variant: DiscoveryCoverVariant.values.first,
  contentKind: item.contentKind,
  remoteContentId: item.id,
  coverUrl: item.coverUrl,
  coverBytes: item.coverBytes,
  presentation: discoveryCoverPresentation(item.coverOrientation),
  width: width,
  height: width * _tvCoverHeightFactor(item.coverOrientation),
);

class _TvDetailSummary extends StatelessWidget {
  const _TvDetailSummary({required this.detail, required this.stacked, required this.height});
  final PluginContentDetail detail;
  final bool stacked;
  final double height;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final content = detail.summary;
      final compact = height < 440;
      final text = Theme.of(context).textTheme;
      final align = stacked ? TextAlign.center : TextAlign.start;
      final metadata = Column(
        crossAxisAlignment: stacked ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(
            content.title,
            textAlign: align,
            maxLines: compact ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            style: (stacked ? text.headlineSmall : text.titleLarge)?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            [if (content.author?.trim().isNotEmpty == true) content.author!, detail.sourceName].join(' · '),
            textAlign: align,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: (stacked ? text.bodyLarge : text.bodySmall)?.copyWith(color: AppThemeTokens.of(context).mutedText),
          ),
        ],
      );
      if (stacked) {
        final coverHeight = math.min(height * .30, 400.0);
        final width = math.min(constraints.maxWidth, coverHeight / _tvCoverHeightFactor(content.coverOrientation));
        return Column(children: [_tvDetailCover(content, width), const SizedBox(height: 20), metadata]);
      }
      final width = compact ? 64.0 : (constraints.maxWidth * .32).clamp(76.0, 168.0);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _tvDetailCover(content, width),
          const SizedBox(width: 16),
          Expanded(child: metadata),
        ],
      );
    },
  );
}

class _TvDetailEpisodes extends StatelessWidget {
  const _TvDetailEpisodes({
    required this.episodes,
    required this.groupId,
    required this.onSelected,
    this.focusedEpisodeId,
    this.episodeFocusNode,
    this.videoTitle,
  });
  final String? focusedEpisodeId;
  final FocusNode? episodeFocusNode;
  final String? videoTitle;
  final Iterable<PluginChapterSummary> episodes;
  final String groupId;
  final ValueChanged<PluginChapterSummary> onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final video = videoTitle != null;
      final scaler = MediaQuery.textScalerOf(context);
      final theme = Theme.of(context).textTheme;
      final title = (constraints.maxWidth >= AppSpacing.compactLayoutBreakpoint ? theme.titleMedium : theme.bodyLarge)?.copyWith(
        fontWeight: FontWeight.w500,
      );
      final fontSize = scaler.scale(title?.fontSize ?? AppTypography.itemTitle);
      const gap = AppSpacing.regular;
      // Keep room for twelve full-width characters inside the focus ring.
      final minWidth = 12 * fontSize + 2 * AppSpacing.regular;
      final columns = video
          ? (constraints.maxWidth / (88 * scaler.scale(1))).floor().clamp(1, 8)
          : ((constraints.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, 6);
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      final background = video ? null : AppThemeTokens.of(context).mutedSurface;
      const lines = 3;
      final minHeight = columns == 1 ? 0.0 : lines * (fontSize * (title?.height ?? 1.3)).ceilToDouble();
      return Padding(
        padding: const EdgeInsets.only(top: gap),
        child: Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final episode in episodes)
              SizedBox(
                width: width,
                child: TvFocusable(
                  key: ValueKey('source-detail-episode-$groupId-${episode.id}'),
                  backgroundColor: background,
                  focusNode: episode.id == focusedEpisodeId ? episodeFocusNode : null,
                  onPressed: () => onSelected(episode),
                  label: video ? episode.title : null,
                  child: video
                      ? Center(
                          child: ExcludeSemantics(
                            child: Text(
                              _tvEpisodeLabel(episode.title, videoTitle!),
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        )
                      : ConstrainedBox(
                          constraints: BoxConstraints(minHeight: minHeight),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(episode.title, maxLines: lines, overflow: TextOverflow.ellipsis, style: title),
                          ),
                        ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

/// Recommendations size against the detail pane, preserving remote readability.
class _TvDetailRecommendations extends StatelessWidget {
  const _TvDetailRecommendations({required this.items, required this.paneHeight, required this.onSelected});
  final List<PluginContentSummary> items;
  final double paneHeight;
  final ValueChanged<PluginContentSummary> onSelected;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Use the actual scrolling pane, after the header and sidebar. Keep
      // even the tallest cover within half a pane so its title and focus
      // outline stay visible together on short landscape displays.
      final compact = paneHeight < 440;
      final gap = compact ? 8.0 : 16.0;
      final inset = compact ? 8.0 : 12.0;
      final tallest = items.map((item) => _tvCoverHeightFactor(item.coverOrientation)).reduce(math.max);
      final maxWidth = math.min(280 * MediaQuery.textScalerOf(context).scale(1), paneHeight * .5 / tallest + inset * 2);
      final columns = math.max(1, ((constraints.maxWidth + gap) / (maxWidth + gap)).ceil());
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final item in items)
            SizedBox(
              width: width,
              child: TvFocusable(
                key: ValueKey('tv-detail-recommendation-${item.id}'),
                padding: EdgeInsets.all(inset),
                onPressed: () => onSelected(item),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _tvDetailCover(item, width - inset * 2),
                    SizedBox(height: inset),
                    Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// Ungrouped catalogs reveal the first newly added chapter after remote paging.
class _TvUngroupedCatalog extends StatefulWidget {
  const _TvUngroupedCatalog({required this.episodes, required this.onSelected, this.videoTitle, super.key});
  final String? videoTitle;
  final List<PluginChapterSummary> episodes;
  final ValueChanged<PluginChapterSummary> onSelected;
  @override
  State<_TvUngroupedCatalog> createState() => _TvUngroupedCatalogState();
}

class _TvUngroupedCatalogState extends State<_TvUngroupedCatalog> {
  int _count = 24;
  String? _expandedId;
  final _expandedFocus = FocusNode();
  @override
  void dispose() {
    _expandedFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _TvDetailEpisodes(
        episodes: widget.episodes.take(_count),
        groupId: 'default',
        videoTitle: widget.videoTitle,
        onSelected: widget.onSelected,
        focusedEpisodeId: _expandedId,
        episodeFocusNode: _expandedFocus,
      ),
      if (widget.episodes.length > _count)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: TvFocusable(
            key: const Key('source-detail-load-more-chapters'),
            onPressed: () {
              setState(() {
                _expandedId = widget.episodes[_count].id;
                _count = math.min(_count + 24, widget.episodes.length);
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) requestTvFocus(_expandedFocus);
              });
            },
            child: const Text('显示更多章节'),
          ),
        ),
    ],
  );
}
