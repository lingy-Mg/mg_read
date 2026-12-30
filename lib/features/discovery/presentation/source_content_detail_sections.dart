part of 'source_content_detail_sheet.dart';

/// Detail heading, cover, metadata, and statistics presentation.
class _DetailHeader extends StatelessWidget {
  const _DetailHeader({required this.isModalSheet, required this.readerOwnedTheme});

  final bool isModalSheet;
  final bool readerOwnedTheme;

  @override
  Widget build(BuildContext context) => DiscoveryTopBar(
    title: isModalSheet ? '书籍详情' : '详情',
    sourceName: '当前来源',
    onSourcePressed: () {},
    onSearchPressed: () {},
    onToggleTheme: () => AppThemeModeScope.of(context).onToggleTheme(Theme.of(context).brightness),
    onBackPressed: () {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
    },
    backButtonKey: const Key('source-detail-back'),
    barKey: const Key('source-detail-header'),
    titleKey: const Key('source-detail-header-title'),
    showSourceSelector: false,
    showSearchAction: false,
    showThemeToggle: !readerOwnedTheme,
    trailingActions: const <Widget>[],
  );
}

/// Routes to one of three independent detail-header compositions. The source's
/// cover direction selects the composition; media kind does not participate.
class _DetailSummaryHeader extends StatelessWidget {
  const _DetailSummaryHeader({required this.content, required this.labels, required this.onCoverTap});

  final PluginContentSummary content;
  final List<String> labels;
  final VoidCallback? onCoverTap;

  @override
  Widget build(BuildContext context) => switch (content.coverOrientation) {
    PluginCoverOrientation.portrait => _PortraitDetailSummaryHeader(content: content, labels: labels, onCoverTap: onCoverTap),
    PluginCoverOrientation.square => _SquareDetailSummaryHeader(content: content, labels: labels, onCoverTap: onCoverTap),
    PluginCoverOrientation.landscape => _LandscapeDetailSummaryHeader(content: content, labels: labels, onCoverTap: onCoverTap),
  };
}

/// Portrait covers keep a compact cover-and-metadata row.
class _PortraitDetailSummaryHeader extends StatelessWidget {
  const _PortraitDetailSummaryHeader({required this.content, required this.labels, required this.onCoverTap});

  final PluginContentSummary content;
  final List<String> labels;
  final VoidCallback? onCoverTap;

  @override
  Widget build(BuildContext context) => Row(
    key: const Key('source-detail-portrait-header'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      _DetailCoverLink(content: content, height: 150, presentation: DiscoveryCoverPresentation.portrait, onTap: onCoverTap),
      const SizedBox(width: AppSpacing.regular),
      Expanded(
        child: _DetailHeaderMetadata(content: content, labels: labels),
      ),
    ],
  );
}

/// Square artwork keeps its full album-like composition beside metadata.
class _SquareDetailSummaryHeader extends StatelessWidget {
  const _SquareDetailSummaryHeader({required this.content, required this.labels, required this.onCoverTap});

  final PluginContentSummary content;
  final List<String> labels;
  final VoidCallback? onCoverTap;

  @override
  Widget build(BuildContext context) => Row(
    key: const Key('source-detail-square-header'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      _DetailCoverLink(content: content, width: 144, height: 144, presentation: DiscoveryCoverPresentation.square, onTap: onCoverTap),
      const SizedBox(width: AppSpacing.regular),
      Expanded(
        child: _DetailHeaderMetadata(content: content, labels: labels),
      ),
    ],
  );
}

/// Landscape covers use a full-width visual followed by metadata. They are not
/// treated as video thumbnails and receive no play affordance or media badge.
class _LandscapeDetailSummaryHeader extends StatelessWidget {
  const _LandscapeDetailSummaryHeader({required this.content, required this.labels, required this.onCoverTap});

  final PluginContentSummary content;
  final List<String> labels;
  final VoidCallback? onCoverTap;

  @override
  Widget build(BuildContext context) => Column(
    key: const Key('source-detail-landscape-header'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return _DetailCoverLink(
            content: content,
            width: width,
            height: width * AppSpacing.discoveryLandscapeCoverAspectRatio,
            presentation: DiscoveryCoverPresentation.landscape,
            onTap: onCoverTap,
          );
        },
      ),
      const SizedBox(height: AppSpacing.regular),
      _DetailHeaderMetadata(content: content, labels: labels),
    ],
  );
}

class _DetailCoverLink extends StatelessWidget {
  const _DetailCoverLink({required this.content, this.width, required this.height, required this.presentation, required this.onTap});

  final PluginContentSummary content;
  final double? width;
  final double height;
  final DiscoveryCoverPresentation presentation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: enabled,
      enabled: enabled,
      label: '打开封面链接',
      child: InkWell(
        key: const Key('source-detail-open-cover-url'),
        onTap: onTap,
        borderRadius: presentation == DiscoveryCoverPresentation.landscape ? BorderRadius.circular(10) : AppRadii.discoveryCover,
        child: DiscoveryBookCover(
          key: const Key('source-detail-cover'),
          title: content.title,
          contentKind: content.contentKind,
          coverBytes: content.coverBytes,
          remoteContentId: content.id,
          coverUrl: content.coverUrl,
          variant: _coverVariant(content.id),
          width: width,
          height: height,
          presentation: presentation,
        ),
      ),
    );
  }
}

class _DetailHeaderMetadata extends StatelessWidget {
  const _DetailHeaderMetadata({required this.content, required this.labels});

  final PluginContentSummary content;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(content.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
        if (content.author?.trim() case final author? when author.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.compact),
          Row(
            children: [
              Icon(Icons.person_outline_rounded, color: tokens.mutedText, size: 16),
              const SizedBox(width: AppSpacing.unit),
              Expanded(
                child: Text(
                  author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(color: tokens.mutedText),
                ),
              ),
            ],
          ),
        ],
        if (labels.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.compact),
          Wrap(spacing: 6, runSpacing: 4, children: labels.map((value) => _DetailTag(label: value)).toList(growable: false)),
        ],
        _DetailStats(content: content),
      ],
    );
  }
}

class _DetailStats extends StatelessWidget {
  const _DetailStats({required this.content});
  final PluginContentSummary content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rating = _attributeValue(content.attributes, 'rating');
    final ratingCount = _attributeValue(content.attributes, 'ratingCount');
    final heat = _attributeValue(content.attributes, 'heat');
    final favorites = _attributeValue(content.attributes, 'favorites');
    final narrow = MediaQuery.sizeOf(context).width < 390;
    final firstLabel = rating != null
        ? ratingCount == null
              ? '评分'
              : '${_formatStatValue(ratingCount)}人${narrow ? '' : '评分'}'
        : heat != null && favorites != null
        ? '收藏 ${_formatStatValue(favorites)}'
        : '热度';
    final tokens = AppThemeTokens.of(context);
    final hasWords = content.wordCount != null && content.contentKind == PluginContentKind.novel;
    final unit = switch (content.contentKind) {
      PluginContentKind.novel => '章节',
      PluginContentKind.manga => '话数',
      PluginContentKind.video => '集数',
      PluginContentKind.audio => '音轨',
    };
    final stats = [
      if (rating ?? heat case final metric?)
        _Stat(
          value: _formatStatValue(metric),
          label: firstLabel,
          icon: rating != null ? Icons.star_rounded : Icons.local_fire_department_rounded,
        )
      else if (favorites != null)
        _Stat(value: _formatStatValue(favorites), label: '收藏'),
      if (hasWords) _Stat(value: _wordCount(content.wordCount), label: '字数'),
      if (content.chapterCount != null)
        _Stat(
          value: !hasWords && content.status != PluginContentStatus.unknown
              ? '${_chapterCount(content.chapterCount)}${switch (content.contentKind) {
                  PluginContentKind.audio => '轨',
                  PluginContentKind.video => '集',
                  PluginContentKind.manga => '话',
                  _ => '章',
                }}'
              : _chapterCount(content.chapterCount),
          label: content.status == PluginContentStatus.unknown ? unit : _statusLabel(content.status),
        )
      else if (content.status != PluginContentStatus.unknown)
        _Stat(value: _statusLabel(content.status), label: '状态'),
    ];
    if (stats.isEmpty) return const SizedBox.shrink();
    if (stats.length == 1) {
      final stat = stats.single;
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacing.regular),
        child: Wrap(
          spacing: AppSpacing.compact,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (stat.icon != null) Icon(stat.icon, color: tokens.accent, size: 15),
            Text(stat.value, style: theme.textTheme.bodyMedium),
            Text(stat.label, style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.comfortable),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, stat) in stats.indexed) ...[
            if (index > 0)
              Container(
                width: 1,
                height: AppSpacing.section,
                margin: const EdgeInsets.only(top: AppSpacing.unit),
                color: tokens.divider,
              ),
            stat,
          ],
        ],
      ),
    );
  }
}

/// One labeled count used in the detail statistics row.

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, this.icon});
  final String value;
  final String label;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Expanded(
    child: Column(
      children: <Widget>[
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value, maxLines: 1, style: Theme.of(context).textTheme.labelLarge),
              if (icon != null) ...[const SizedBox(width: 2), Icon(icon, size: 14, color: AppThemeTokens.of(context).accent)],
            ],
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppThemeTokens.of(context).mutedText),
        ),
      ],
    ),
  );
}

List<PluginContentSummary> _recommendationCandidates(Iterable<PluginContentSummary> contents, {required String excludedId}) {
  final seen = <String>{excludedId};
  return contents.where((item) => seen.add(item.id)).toList(growable: false);
}
