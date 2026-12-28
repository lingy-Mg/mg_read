/// TV 影视详情。封面按解码后的原始比例展示，只有装饰背景允许裁切。
/// 主操作、选集和推荐共用纵向焦点遍历，线路与推荐在各自行内横向浏览。
part of 'source_content_detail_sheet.dart';

/// Only abbreviate unambiguous numbered episodes. Specials keep their source titles.
String _tvEpisodeLabel(String title, String videoTitle) {
  var label = title.trim();
  final prefix = '播放$videoTitle';
  if (label.startsWith(prefix)) label = label.substring(prefix.length).trim();
  final number = RegExp(r'^第\s*(\d+)\s*[集话話]$').firstMatch(label);
  return number?.group(1)?.padLeft(2, '0') ?? title;
}

class _TvVideoDetail extends StatelessWidget {
  const _TvVideoDetail({
    required this.body,
    required this.canPlay,
    required this.canChangeShelf,
    required this.play,
    required this.recommendations,
    required this.labels,
  });
  final _SourceDetailBody body;
  final bool canPlay;
  final bool canChangeShelf;
  final void Function(PluginChapterSummary, PluginChaptersResult) play;
  final List<PluginContentSummary> recommendations;
  final Set<String> labels;

  Future<void> _showMore(BuildContext context) async {
    final detail = body.bundle.detail;
    final content = detail.summary;
    final url = detail.catalogUrl ?? content.url;
    final action = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: motionOverlayBuilder(
        context,
        (dialog) => SimpleDialog(
          title: const Text('更多操作'),
          children: [
            for (final label in ['完整简介', if (url != null) '打开来源页面'])
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TvFocusable(
                  key: Key(label == '完整简介' ? 'tv-video-detail-description' : 'source-detail-catalog-url'),
                  autofocus: label == '完整简介',
                  onPressed: () => Navigator.pop(dialog, label),
                  child: Text(label),
                ),
              ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == '完整简介') {
      await showTvDiscoveryText(
        context,
        title: content.title,
        text: [
          detail.sourceName,
          if (content.author != null) content.author!,
          labels.join(' · '),
          content.description ?? '暂无简介',
        ].where((s) => s.trim().isNotEmpty).join('\n\n'),
      );
    } else if (action == '打开来源页面') {
      await body._openUrl(context, url);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) => _page(context, bounds.biggest));

  Widget _page(BuildContext context, Size viewport) {
    final detail = body.bundle.detail;
    final content = detail.summary;
    final catalog = body.bundle.chapters;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final inset = (viewport.width * .045).clamp(20.0, 96.0);
    final text = theme.textTheme;
    final playInk = canPlay ? tokens.pageBackground : tokens.mutedText;
    final actions = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (!catalog.isTorrentCatalog)
          TvFocusable(
            key: const Key('source-detail-start-reading'),
            autofocus: canPlay,
            backgroundColor: canPlay ? theme.colorScheme.onSurface : tokens.mutedSurface,
            onPressed: canPlay ? () => play(catalog.items.first, catalog) : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_arrow_rounded, color: playInk),
                const SizedBox(width: 6),
                Text(
                  body.isRefreshing ? '正在加载…' : '开始播放',
                  style: text.titleMedium?.copyWith(color: playInk, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        TvFocusable(
          key: const Key('source-detail-add-shelf'),
          onPressed: canChangeShelf
              ? () =>
                    body.shelfState == SourceDetailShelfState.canAdd ? body.onSaveToShelf(detail) : body.onRemoveFromShelfRequested(content)
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(body.shelfState == SourceDetailShelfState.canAdd ? Icons.add_rounded : Icons.bookmark_added_outlined),
              const SizedBox(width: 6),
              Text(
                body.isSavingToShelf || body.isRemovingFromShelf
                    ? '正在处理…'
                    : body.shelfState == SourceDetailShelfState.canAdd
                    ? '加入收藏'
                    : '移出收藏',
                style: text.titleMedium,
              ),
            ],
          ),
        ),
        TvFocusable(
          key: const Key('tv-video-detail-more'),
          label: '更多操作',
          onPressed: () => _showMore(context),
          child: const Icon(Icons.more_horiz_rounded),
        ),
        if (body.sourceVariants.length > 1 && body.onSourceVariantRequested != null)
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
    );
    return Theme(
      data: theme.copyWith(
        extensions: [
          ...theme.extensions.values.where((e) => e is! AppThemeTokens),
          tokens.copyWith(accent: tokens.videoFocusRing, surface: tokens.mutedSurface),
        ],
      ),
      child: ColoredBox(
        key: const Key('source-content-detail-sheet'),
        color: tokens.pageBackground,
        child: SingleChildScrollView(
          key: const Key('tv-detail-catalog-scroll'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TvVideoHero(
                viewportHeight: viewport.height,
                content: content,
                metadata: {...labels.take(5), detail.sourceName}.join('  ·  '),
                inset: inset,
                actions: actions,
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(inset, 8, inset, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _DetailCatalogSection(
                      catalog: catalog,
                      gateway: body.gateway,
                      contentId: content.id,
                      contentKind: content.contentKind,
                      tvVideoTitle: content.title,
                      isRefreshing: body.isRefreshing,
                      chapterTotal: _chapterTotal(detailTotal: content.chapterCount, loadedCount: catalog.items.length),
                      visibleChapterCount: body.visibleChapterCount,
                      onLoadMore: body.onLoadMore,
                      onChapterSelected: play,
                      onOpenUrl: body._openUrl,
                    ),
                    if (recommendations.isNotEmpty && body.onRecommendationRequested != null) ...[
                      const SizedBox(height: 20),
                      Text('相关推荐', style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      _TvVideoRecommendations(
                        coverHeight: (viewport.height * .21).clamp(108.0, 240.0),
                        items: recommendations,
                        onSelected: (item) => unawaited(body.onRecommendationRequested!(item)),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvVideoHero extends StatelessWidget {
  const _TvVideoHero({
    required this.content,
    required this.metadata,
    required this.inset,
    required this.actions,
    required this.viewportHeight,
  });
  final double viewportHeight;
  final PluginContentSummary content;
  final String metadata;
  final double inset;
  final Widget actions;

  @override
  Widget build(BuildContext context) {
    final compact = viewportHeight < 500;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final base = tokens.pageBackground;
    final minHeight = (viewportHeight * .46).clamp(200.0, 530.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final artWidth = width * .44;
        return ConstrainedBox(
          key: const Key('tv-video-detail-summary'),
          constraints: BoxConstraints(minHeight: minHeight),
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              if (content.coverUrl != null || content.coverBytes?.isNotEmpty == true)
                Positioned.fill(
                  left: width * .20,
                  child: ExcludeSemantics(
                    child: ClipRect(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                        child: _tvVideoCover(content, width: width * .8, height: minHeight),
                      ),
                    ),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [base, base.withValues(alpha: .97), base.withValues(alpha: .32), base.withValues(alpha: .12)],
                      stops: const [0, .31, .68, 1],
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [base.withValues(alpha: .05), Colors.transparent, base],
                      stops: const [0, .58, 1],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: inset,
                top: compact ? 10 : (viewportHeight * .035).clamp(16.0, 32.0),
                bottom: compact ? 12 : 18,
                width: artWidth - inset,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _tvVideoCover(content, height: minHeight - (compact ? 26 : 38)),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(inset, compact ? 2 : 8, inset, compact ? 8 : 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _DetailHeader(isModalSheet: false, readerOwnedTheme: false),
                    SizedBox(height: compact ? 4 : 14),
                    SizedBox(
                      width: width * .50,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            content.title,
                            maxLines: compact ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineLarge?.copyWith(
                              fontSize: compact ? 27 : (width * .041).clamp(35.0, 76.0),
                              fontWeight: FontWeight.w800,
                              height: 1.1,
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            metadata,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(color: tokens.mutedText),
                          ),
                          if (content.description?.trim().isNotEmpty == true) ...[
                            SizedBox(height: compact ? 5 : 12),
                            Text(
                              content.description!,
                              maxLines: compact ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(height: 1.4),
                            ),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(height: compact ? 8 : 18),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: compact ? width - inset * 2 : width * .56),
                      child: actions,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

Widget _tvVideoCover(PluginContentSummary item, {double? width, required double height}) => DiscoveryBookCover(
  title: item.title,
  variant: DiscoveryCoverVariant.values.first,
  contentKind: item.contentKind,
  remoteContentId: item.id,
  coverUrl: item.coverUrl,
  coverBytes: item.coverBytes,
  presentation: discoveryCoverPresentation(item.coverOrientation),
  width: width,
  height: height,
);

class _TvVideoRecommendations extends StatelessWidget {
  const _TvVideoRecommendations({required this.items, required this.onSelected, required this.coverHeight});
  final double coverHeight;
  final List<PluginContentSummary> items;
  final ValueChanged<PluginContentSummary> onSelected;
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleSmall!;
    final captionHeight = MediaQuery.textScalerOf(context).scale(style.fontSize!) * (style.height ?? 1.4);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TvFocusable(
                key: ValueKey('tv-detail-recommendation-${item.id}'),
                backgroundColor: Colors.transparent,
                padding: const EdgeInsets.all(4),
                onPressed: () => onSelected(item),
                child: Stack(
                  children: [
                    Padding(
                      padding: EdgeInsets.only(bottom: captionHeight + 8),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: coverHeight * 2.4),
                        child: SizedBox(
                          height: coverHeight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _tvVideoCover(item, height: coverHeight),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
