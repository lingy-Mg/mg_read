/// 通用竖向与方形封面列表项。
///
/// 职责：
/// - 复用统一的纵向封面列表骨架，并按媒介类型解释来源已有的元数据。
/// - 保持发现页与搜索页的间距、标签、书架状态和点击语义一致。
///
/// 注意：
/// - 本组件由 `coverOrientation=portrait|square` 选择；视频也可以使用竖向封面。
/// - 横向封面由独立的通用横向列表组件维护。
/// - 组件只消费 Runtime 已校验的数据，不执行封面以外的 IO。
library;

import 'package:mg_read_motion/mg_read_motion.dart';

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/features/discovery/presentation/discovery_view_data.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_book_cover.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_video_facts.dart';

class DiscoveryNovelListItem extends StatelessWidget {
  const DiscoveryNovelListItem({
    required this.item,
    required this.variant,
    required this.onPressed,
    required this.keyPrefix,
    this.sourceLabel,
    this.isInBookshelf = false,
    this.showRank = false,
    super.key,
  });

  final PluginDiscoveryContentItem item;
  final DiscoveryCoverVariant variant;
  final VoidCallback onPressed;
  final String keyPrefix;
  final String? sourceLabel;
  final bool showRank;
  final bool isInBookshelf;

  @override
  Widget build(BuildContext context) => _PortraitContentListItem(
    item: item,
    variant: variant,
    onPressed: onPressed,
    keyPrefix: keyPrefix,
    sourceLabel: sourceLabel,
    isInBookshelf: isInBookshelf,
    showRank: showRank,
    kind: _PortraitContentKind.novel,
  );
}

class DiscoveryMangaListItem extends StatelessWidget {
  const DiscoveryMangaListItem({
    required this.item,
    required this.variant,
    required this.onPressed,
    required this.keyPrefix,
    this.sourceLabel,
    this.isInBookshelf = false,
    this.showRank = false,
    super.key,
  });

  final PluginDiscoveryContentItem item;
  final DiscoveryCoverVariant variant;
  final VoidCallback onPressed;
  final String keyPrefix;
  final String? sourceLabel;
  final bool showRank;
  final bool isInBookshelf;

  @override
  Widget build(BuildContext context) => _PortraitContentListItem(
    item: item,
    variant: variant,
    onPressed: onPressed,
    keyPrefix: keyPrefix,
    sourceLabel: sourceLabel,
    isInBookshelf: isInBookshelf,
    showRank: showRank,
    kind: _PortraitContentKind.manga,
  );
}

class DiscoveryAudioListItem extends StatelessWidget {
  const DiscoveryAudioListItem({
    required this.item,
    required this.variant,
    required this.onPressed,
    required this.keyPrefix,
    this.sourceLabel,
    this.isInBookshelf = false,
    this.showRank = false,
    super.key,
  });

  final PluginDiscoveryContentItem item;
  final DiscoveryCoverVariant variant;
  final VoidCallback onPressed;
  final String keyPrefix;
  final String? sourceLabel;
  final bool showRank;
  final bool isInBookshelf;

  @override
  Widget build(BuildContext context) => _PortraitContentListItem(
    item: item,
    variant: variant,
    onPressed: onPressed,
    keyPrefix: keyPrefix,
    sourceLabel: sourceLabel,
    isInBookshelf: isInBookshelf,
    showRank: showRank,
    kind: _PortraitContentKind.audio,
  );
}

class DiscoveryPortraitVideoListItem extends StatelessWidget {
  const DiscoveryPortraitVideoListItem({
    required this.item,
    required this.variant,
    required this.onPressed,
    required this.keyPrefix,
    this.sourceLabel,
    this.isInBookshelf = false,
    this.showRank = false,
    super.key,
  });

  final PluginDiscoveryContentItem item;
  final DiscoveryCoverVariant variant;
  final VoidCallback onPressed;
  final String keyPrefix;
  final String? sourceLabel;
  final bool showRank;
  final bool isInBookshelf;

  @override
  Widget build(BuildContext context) => _PortraitContentListItem(
    item: item,
    variant: variant,
    onPressed: onPressed,
    keyPrefix: keyPrefix,
    sourceLabel: sourceLabel,
    isInBookshelf: isInBookshelf,
    showRank: showRank,
    kind: _PortraitContentKind.video,
  );
}

enum _PortraitContentKind { novel, manga, audio, video }

class _PortraitContentListItem extends StatelessWidget {
  const _PortraitContentListItem({
    required this.item,
    required this.variant,
    required this.onPressed,
    required this.keyPrefix,
    required this.sourceLabel,
    required this.isInBookshelf,
    required this.showRank,
    required this.kind,
  });

  final PluginDiscoveryContentItem item;
  final DiscoveryCoverVariant variant;
  final VoidCallback onPressed;
  final String keyPrefix;
  final String? sourceLabel;
  final bool showRank;
  final bool isInBookshelf;
  final _PortraitContentKind kind;

  @override
  Widget build(BuildContext context) {
    final content = item.content;
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final description = item.recommendation ?? content.description;
    final video = DiscoveryVideoFacts.of(content);
    final metadataLine = video?.subtitle ?? _metadataLine(content, kind);
    final details = video != null && video.scores.isNotEmpty ? video.scores : _contentMetadata(content, kind);
    return LayoutBuilder(
      builder: (context, constraints) {
        final coverWidth = math.min(
          AppSpacing.discoveryListCoverMaxWidth,
          math.max(AppSpacing.discoveryListCoverMinWidth, constraints.maxWidth * 0.16),
        );
        final coverHeight = content.coverOrientation == PluginCoverOrientation.square
            ? coverWidth
            : coverWidth * AppSpacing.discoveryListCoverAspectRatio;
        final metadataStyle = theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText);
        return Semantics(
          button: true,
          label: '查看 ${content.title}${isInBookshelf ? '，已在书架' : ''}',
          child: MotionMaterial(
            color: Colors.transparent,
            child: InkWell(
              key: ValueKey<String>('$keyPrefix-${content.id}'),
              onTap: onPressed,
              child: Container(
                constraints: BoxConstraints(minHeight: coverHeight),
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.regular),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: tokens.divider, width: 0.5)),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (showRank && item.rank != null) ...<Widget>[
                        Text('${item.rank}', style: theme.textTheme.titleMedium),
                        const SizedBox(width: AppSpacing.compact),
                      ],
                      DiscoveryBookCover(
                        title: content.title,
                        contentKind: content.contentKind,
                        coverBytes: content.coverBytes,
                        remoteContentId: content.id,
                        coverUrl: content.coverUrl,
                        variant: variant,
                        presentation: discoveryCoverPresentation(content.coverOrientation),
                        width: coverWidth,
                        height: coverHeight,
                      ),
                      const SizedBox(width: AppSpacing.regular),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                if (isInBookshelf) ...[
                                  Icon(Icons.bookmark_rounded, size: 16, color: tokens.accent),
                                  const SizedBox(width: AppSpacing.unit),
                                ],
                                Expanded(
                                  child: Text(
                                    content.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.unit),
                            Row(
                              children: [
                                Icon(_kindIcon(kind), size: 14, color: tokens.mutedText),
                                const SizedBox(width: AppSpacing.unit),
                                Expanded(
                                  child: Text(
                                    metadataLine,
                                    maxLines: video == null ? 1 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: metadataStyle,
                                  ),
                                ),
                                if (sourceLabel != null) ...[
                                  const SizedBox(width: AppSpacing.compact),
                                  Text(sourceLabel!, style: theme.textTheme.bodySmall?.copyWith(color: tokens.accent)),
                                ],
                              ],
                            ),
                            if (description != null && description.trim().isNotEmpty) ...<Widget>[
                              const SizedBox(height: AppSpacing.compact),
                              Text(description, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                            ],
                            if (details.isNotEmpty || item.metric != null) ...[
                              const SizedBox(height: AppSpacing.compact),
                              const Spacer(),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: metadataStyle),
                                  ),
                                  if (item.metric != null) ...<Widget>[
                                    const SizedBox(width: AppSpacing.compact),
                                    Flexible(
                                      flex: 0,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(maxWidth: constraints.maxWidth * .29),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.local_fire_department_outlined, size: 14, color: tokens.mutedText),
                                            const SizedBox(width: AppSpacing.unit),
                                            Flexible(
                                              child: Text(
                                                '${item.metric!.value}${item.metric!.label}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: metadataStyle,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

String _metadataLine(PluginContentSummary content, _PortraitContentKind kind) {
  final author = content.author?.trim();
  final tags = {...content.categories, ...content.tags}.where((tag) => tag.isNotEmpty && tag != author);
  return <String>[
    if (author != null && author.isNotEmpty)
      switch (kind) {
        _PortraitContentKind.audio => '主播 $author',
        _ => author,
      },
    ...tags.take(3),
  ].join(' · ');
}

String _contentMetadata(PluginContentSummary content, _PortraitContentKind kind) {
  final updateLabel =
      _attributeValue(content.attributes, 'discoveryUpdatedLabel') ??
      _attributeValue(content.attributes, 'searchPreviewUpdate') ??
      _relativeUpdateLabel(content.updatedAt);
  final countLabel = content.chapterCount == null
      ? null
      : '${content.chapterCount}${switch (kind) {
          _PortraitContentKind.novel => '章',
          _PortraitContentKind.manga => '话',
          _PortraitContentKind.audio => '集',
          _PortraitContentKind.video => '集',
        }}';
  return <String>[?countLabel, if (content.status != PluginContentStatus.unknown) _statusLabel(content.status), ?updateLabel].join(' · ');
}

IconData _kindIcon(_PortraitContentKind kind) => switch (kind) {
  _PortraitContentKind.novel => Icons.menu_book_rounded,
  _PortraitContentKind.manga => Icons.auto_stories_rounded,
  _PortraitContentKind.audio => Icons.headphones_rounded,
  _PortraitContentKind.video => Icons.image_rounded,
};

String? _relativeUpdateLabel(DateTime? updatedAt) {
  if (updatedAt == null) return null;
  final elapsed = DateTime.now().toUtc().difference(updatedAt.toUtc());
  if (elapsed.inDays > 0) return '${elapsed.inDays}天前更新';
  if (elapsed.inHours > 0) return '${elapsed.inHours}小时前更新';
  if (elapsed.inMinutes > 0) return '${elapsed.inMinutes}分钟前更新';
  return '刚刚更新';
}

String _statusLabel(PluginContentStatus value) => switch (value) {
  PluginContentStatus.ongoing => '连载中',
  PluginContentStatus.completed => '完结',
  PluginContentStatus.hiatus => '暂停',
  PluginContentStatus.unknown => '未知',
};

String? _attributeValue(Iterable<PluginContentAttribute> attributes, String key) {
  for (final attribute in attributes) {
    if (attribute.key == key) return attribute.value;
  }
  return null;
}
