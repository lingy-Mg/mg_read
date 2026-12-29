/// 发现页组合式内容组件。
///
/// 职责：
/// - 将数据源声明的封面网格、横向书架、紧凑榜单和分类布局渲染为自适应宿主 UI。
/// - 保持点击、书架状态、封面代理与无障碍语义由宿主统一控制。
///
/// 注意：
/// - 组件只消费 Runtime 已校验的数据，不执行 IO，也不接受数据源颜色、尺寸或任意 UI 代码。
/// - 布局名称表达内容语义；列数、间距和主题始终由 MgRead 根据可用宽度决定。
/// - 本文件负责竖向与方形封面；横向封面由独立通用组件负责。
/// - 分类 chips 按可用宽度等分可见按钮，最后一行保持同一列宽而不按内容收缩。
/// - 横向书架在组件内允许触摸、手写笔、触控板和鼠标直接拖动。
/// - TV 封面网格按屏幕高度和可用宽度调整海报尺寸与列数，保留封面比例和焦点留白。
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'widgets/discovery_remote_action.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/features/discovery/presentation/discovery_view_data.dart';
import 'package:mg_read/features/discovery/presentation/discovery_semantic_icons.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_book_cover.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_bookshelf_badge.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_drag_scroll_behavior.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_video_facts.dart';

class DiscoveryCoverGrid extends StatelessWidget {
  const DiscoveryCoverGrid({required this.items, required this.onPressed, required this.isInBookshelf, super.key});

  final List<PluginDiscoveryContentItem> items;
  final ValueChanged<PluginContentSummary> onPressed;
  final bool Function(PluginContentSummary content) isInBookshelf;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final tvGrid = discoveryTvGridLayout(context, constraints.maxWidth);
        final columns =
            tvGrid?.columns ??
            switch (constraints.maxWidth) {
              < 600 => 3,
              < 1040 => 4,
              < 1440 => 5,
              _ => 6,
            };
        final gap = tvGrid?.gap ?? AppSpacing.discoveryComponentGap;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          key: const Key('runtime-discovery-cover-grid'),
          spacing: gap,
          runSpacing: tvGrid == null ? AppSpacing.discoverySectionContentGap : gap * 4 / 3,
          children: items
              .map(
                (item) => SizedBox(
                  key: ValueKey(item.content.id),
                  width: width,
                  child: _CoverTile(
                    inGrid: true,
                    item: item,
                    width: width,
                    coverHeight: tvGrid != null
                        ? (width - 2 * DiscoveryRemoteAction.coverInset) *
                              (item.content.coverOrientation == PluginCoverOrientation.square ? 1 : AppSpacing.discoveryCoverAspectRatio)
                        : null,
                    inBookshelf: isInBookshelf(item.content),
                    onPressed: () => onPressed(item.content),
                  ),
                ),
              )
              .toList(growable: false),
        );
      },
    );
  }
}

class DiscoveryBookShelf extends StatelessWidget {
  const DiscoveryBookShelf({
    required this.items,
    required this.onPressed,
    required this.isInBookshelf,
    this.coverHeightRatio = AppSpacing.discoveryCoverAspectRatio,
    super.key,
  });

  final List<PluginDiscoveryContentItem> items;
  final ValueChanged<PluginContentSummary> onPressed;
  final bool Function(PluginContentSummary content) isInBookshelf;
  final double coverHeightRatio;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      key: const Key('runtime-discovery-book-shelf'),
      height: TvModeScope.isEnabled(context)
          ? (AppSpacing.discoveryShelfItemWidth * 1.5 - 2 * DiscoveryRemoteAction.coverInset) * coverHeightRatio +
                discoveryRemoteMetadataExtent(context) +
                2 * DiscoveryRemoteAction.coverInset
          : coverHeightRatio == 1
          ? AppSpacing.discoveryShelfItemWidth + AppSpacing.discoveryCoverMetadataExtent
          : AppSpacing.discoveryShelfHeight,
      child: ScrollConfiguration(
        behavior: discoveryDragScrollBehavior(context),
        child: TvModeScope.isEnabled(context)
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final item in items)
                      Padding(
                        key: ValueKey(item.content.id),
                        padding: const EdgeInsets.only(right: AppSpacing.discoveryComponentGap),
                        child: SizedBox(
                          width: AppSpacing.discoveryShelfItemWidth * 1.5,
                          child: _CoverTile(
                            item: item,
                            width: AppSpacing.discoveryShelfItemWidth * 1.5,
                            coverHeight:
                                (AppSpacing.discoveryShelfItemWidth * 1.5 - 2 * DiscoveryRemoteAction.coverInset) * coverHeightRatio,
                            inBookshelf: isInBookshelf(item.content),
                            onPressed: () => onPressed(item.content),
                          ),
                        ),
                      ),
                  ],
                ),
              )
            : ListView.separated(
                primary: false,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(right: AppSpacing.discoveryComponentGap),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.discoveryComponentGap),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return SizedBox(
                    width: AppSpacing.discoveryShelfItemWidth,
                    child: _CoverTile(
                      item: item,
                      width: AppSpacing.discoveryShelfItemWidth,
                      coverHeight: AppSpacing.discoveryShelfItemWidth * coverHeightRatio,
                      inBookshelf: isInBookshelf(item.content),
                      onPressed: () => onPressed(item.content),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class DiscoveryCompactBookList extends StatelessWidget {
  const DiscoveryCompactBookList({
    required this.items,
    required this.onPressed,
    required this.isInBookshelf,
    this.showRanks = false,
    super.key,
  });

  final List<PluginDiscoveryContentItem> items;
  final ValueChanged<PluginContentSummary> onPressed;
  final bool Function(PluginContentSummary content) isInBookshelf;
  final bool showRanks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return DiscoveryComponentSurface(
      key: const Key('runtime-discovery-compact-list'),
      child: Column(
        children: <Widget>[
          for (var index = 0; index < items.length; index++) ...<Widget>[
            Builder(
              builder: (context) {
                final item = items[index];
                final content = item.content;
                final rank = item.rank ?? index + 1;
                final metadata = <String>[
                  if (content.author != null) content.author!,
                  if (content.categories.isNotEmpty) content.categories.first,
                ].join(' · ');
                final rankColor = rank <= 3 ? tokens.notification : tokens.mutedText;
                return DiscoveryRemoteAction(
                  onPressed: () => onPressed(content),
                  label: content.title,
                  child: Semantics(
                    button: true,
                    label: '${showRanks ? '第 $rank 名，' : ''}${content.title}',
                    child: InkWell(
                      key: ValueKey<String>('runtime-discovery-compact-${content.id}'),
                      onTap: () => onPressed(content),
                      borderRadius: _rowRadius(index, items.length),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: AppSpacing.discoveryCompactRowMinHeight),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.discoveryPanelPadding, vertical: AppSpacing.compact),
                          child: Row(
                            children: <Widget>[
                              if (showRanks) ...<Widget>[
                                SizedBox(
                                  width: 24,
                                  child: Text(
                                    '$rank',
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleSmall?.copyWith(color: rankColor, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.compact),
                              ],
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(content.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                                    if (metadata.isNotEmpty) ...<Widget>[
                                      const SizedBox(height: 2),
                                      Text(
                                        metadata,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (isInBookshelf(content)) ...<Widget>[
                                const SizedBox(width: AppSpacing.compact),
                                Icon(Icons.bookmark_added_rounded, size: 17, color: tokens.accent),
                              ],
                              if (item.metric != null) ...<Widget>[
                                const SizedBox(width: AppSpacing.compact),
                                Text(item.metric!.value, style: theme.textTheme.labelSmall?.copyWith(color: tokens.mutedText)),
                              ],
                              const SizedBox(width: AppSpacing.unit),
                              Icon(Icons.chevron_right_rounded, size: 18, color: tokens.mutedText),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            if (index != items.length - 1)
              Divider(height: 1, indent: showRanks ? 56 : AppSpacing.discoveryPanelPadding, color: tokens.divider),
          ],
        ],
      ),
    );
  }
}

class DiscoveryCategoryCollection extends StatelessWidget {
  const DiscoveryCategoryCollection({required this.categories, required this.layout, required this.onSelected, super.key});

  final List<PluginDiscoveryCategory> categories;
  final PluginDiscoveryCategoryLayout layout;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => switch (layout) {
    PluginDiscoveryCategoryLayout.chips => _CategoryChips(categories: categories, onSelected: onSelected),
    PluginDiscoveryCategoryLayout.grid => _CategoryGrid(categories: categories, onSelected: onSelected),
    PluginDiscoveryCategoryLayout.list => _CategoryList(categories: categories, onSelected: onSelected),
  };
}

class _CategoryChips extends StatelessWidget {
  const _CategoryChips({required this.categories, required this.onSelected});

  final List<PluginDiscoveryCategory> categories;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = switch (constraints.maxWidth) {
        < 320 => 2,
        < 600 => 3,
        < 840 => 4,
        < 1080 => 5,
        _ => 6,
      };
      const gap = AppSpacing.compact;
      final itemWidth = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        key: const Key('runtime-discovery-category-chips'),
        spacing: gap,
        runSpacing: 0,
        children: categories
            .map(
              (category) => SizedBox(
                width: itemWidth,
                child: DiscoveryComponentChip(
                  key: ValueKey<String>('runtime-discovery-category-${category.id}'),
                  label: category.count == null ? category.title : '${category.title}  ${category.count}',
                  icon: category.icon == null ? null : discoverySemanticIcon(category.icon),
                  expanded: true,
                  onPressed: () => onSelected(category.target),
                ),
              ),
            )
            .toList(growable: false),
      );
    },
  );
}

/// Shared surface for source-composed discovery panels.
class DiscoveryComponentSurface extends StatelessWidget {
  const DiscoveryComponentSurface({required this.child, this.padding = EdgeInsets.zero, super.key});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    return MotionMaterial(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.discoveryPanel,
        side: BorderSide(color: tokens.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Shared 36dp visual pill with a 48dp interaction target.
class DiscoveryComponentChip extends StatelessWidget {
  const DiscoveryComponentChip({
    required this.label,
    required this.onPressed,
    this.icon,
    this.selected = false,
    this.expanded = false,
    super.key,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: selected ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
    );
    if (TvModeScope.isEnabled(context)) {
      return TvFocusable(
        selected: selected,
        onPressed: onPressed,
        child: Row(
          mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 22, color: tokens.accent), const SizedBox(width: AppSpacing.unit)],
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: labelStyle),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      height: AppSpacing.minimumTouchTarget,
      child: expanded
          ? MotionMaterial(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: onPressed,
                borderRadius: AppRadii.discoveryTile,
                child: Align(
                  alignment: Alignment.center,
                  child: SizedBox(
                    key: const Key('runtime-discovery-expanded-chip-surface'),
                    height: AppSpacing.discoveryChipVisualHeight,
                    width: double.infinity,
                    child: Ink(
                      decoration: ShapeDecoration(
                        color: selected ? tokens.accentSoft : tokens.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppRadii.discoveryTile,
                          side: BorderSide(color: selected ? tokens.accent : tokens.divider),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            if (icon != null) ...<Widget>[
                              Icon(icon, size: 17, color: tokens.accent),
                              const SizedBox(width: AppSpacing.unit),
                            ],
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: labelStyle,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : Align(
              widthFactor: 1,
              alignment: Alignment.center,
              child: Semantics(
                container: true,
                button: true,
                selected: selected,
                label: label,
                onTap: onPressed,
                child: ExcludeSemantics(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onPressed,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: (AppSpacing.minimumTouchTarget - AppSpacing.discoveryChipVisualHeight) / 2,
                      ),
                      child: SizedBox(
                        height: AppSpacing.discoveryChipVisualHeight,
                        child: MotionChoiceChip(
                          chipAnimationStyle: motionChipAnimationStyle(context),
                          showCheckmark: false,
                          selected: selected,
                          onSelected: (_) => onPressed(),
                          avatar: icon == null ? null : Icon(icon, size: 17, color: tokens.accent),
                          label: Text(label),
                          labelStyle: labelStyle,
                          labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit),
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          backgroundColor: tokens.surface,
                          selectedColor: tokens.accentSoft,
                          side: BorderSide(color: selected ? tokens.accent : tokens.divider),
                          shape: RoundedRectangleBorder(borderRadius: AppRadii.discoveryTile),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _CoverTile extends StatelessWidget {
  const _CoverTile({
    this.inGrid = false,
    required this.item,
    required this.width,
    required this.coverHeight,
    required this.inBookshelf,
    required this.onPressed,
  });

  final PluginDiscoveryContentItem item;
  final double width;
  final double? coverHeight;
  final bool inGrid;
  final bool inBookshelf;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final content = item.content;
    final video = DiscoveryVideoFacts.of(content);
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return DiscoveryRemoteAction(
      onPressed: onPressed,
      label: content.title,
      padding: const EdgeInsets.all(DiscoveryRemoteAction.coverInset),
      child: Semantics(
        button: true,
        label: '查看 ${content.title}${inBookshelf ? '，已在书架' : ''}',
        child: InkWell(
          key: ValueKey<String>('runtime-discovery-cover-${content.id}'),
          onTap: onPressed,
          borderRadius: AppRadii.discoveryTile,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Stack(
                children: <Widget>[
                  DiscoveryBookCover(
                    title: content.title,
                    contentKind: content.contentKind,
                    coverBytes: content.coverBytes,
                    remoteContentId: content.id,
                    coverUrl: content.coverUrl,
                    variant: _coverVariant(content.id),
                    presentation: discoveryCoverPresentation(content.coverOrientation),
                    width: width,
                    height: coverHeight,
                  ),
                  ...?video?.overlays(context, inBookshelf: inBookshelf, hasMetric: item.metric != null),
                  if (inBookshelf) const Positioned(top: 6, right: 6, child: DiscoveryBookshelfBadge()),
                  if (item.metric != null)
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.66), borderRadius: AppRadii.pill),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          child: Text(
                            item.metric!.value,
                            style: theme.textTheme.labelSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                content.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                video?.subtitle ??
                    content.author ??
                    (content.categories.isEmpty ? _contentKindLabel(content.contentKind) : content.categories.first),
                maxLines: inGrid && video?.subtitle != null ? 3 : 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _contentKindLabel(PluginContentKind kind) => switch (kind) {
  PluginContentKind.novel => '小说',
  PluginContentKind.manga => '漫画',
  PluginContentKind.audio => '音频',
  PluginContentKind.video => '视频',
};

class _CategoryGrid extends StatelessWidget {
  const _CategoryGrid({required this.categories, required this.onSelected});

  final List<PluginDiscoveryCategory> categories;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final theme = Theme.of(context);
      final tokens = AppThemeTokens.of(context);
      final columns = constraints.maxWidth < 420
          ? 2
          : constraints.maxWidth < 760
          ? 3
          : 4;
      const gap = AppSpacing.compact;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        key: const Key('runtime-discovery-category-grid'),
        spacing: gap,
        runSpacing: gap,
        children: categories
            .map(
              (category) => SizedBox(
                width: width,
                child: DiscoveryRemoteAction(
                  label: category.title,
                  onPressed: () => onSelected(category.target),
                  child: MotionMaterial(
                    color: tokens.featureSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadii.discoveryTile,
                      side: BorderSide(color: tokens.divider),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: ValueKey<String>('runtime-discovery-category-${category.id}'),
                      onTap: () => onSelected(category.target),
                      borderRadius: AppRadii.discoveryTile,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: AppSpacing.minimumTouchTarget),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.discoveryPanelPadding),
                          child: Row(
                            children: <Widget>[
                              Icon(discoverySemanticIcon(category.icon), size: 18, color: tokens.accent),
                              const SizedBox(width: AppSpacing.compact),
                              Expanded(
                                child: Text(
                                  category.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              if (category.count != null)
                                Text('${category.count}', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
            .toList(growable: false),
      );
    },
  );
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({required this.categories, required this.onSelected});

  final List<PluginDiscoveryCategory> categories;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    return DiscoveryComponentSurface(
      key: const Key('runtime-discovery-category-list'),
      child: Column(
        children: <Widget>[
          for (var index = 0; index < categories.length; index++) ...<Widget>[
            Builder(
              builder: (context) {
                final category = categories[index];
                return DiscoveryRemoteAction(
                  label: category.title,
                  onPressed: () => onSelected(category.target),
                  child: InkWell(
                    key: ValueKey<String>('runtime-discovery-category-${category.id}'),
                    onTap: () => onSelected(category.target),
                    borderRadius: _rowRadius(index, categories.length),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: AppSpacing.discoveryCompactRowMinHeight),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.discoveryPanelPadding),
                        child: Row(
                          children: <Widget>[
                            Icon(discoverySemanticIcon(category.icon), size: 18, color: tokens.accent),
                            const SizedBox(width: AppSpacing.compact),
                            Expanded(
                              child: Text(
                                category.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (category.count != null) ...<Widget>[
                              Text('${category.count}', style: theme.textTheme.bodySmall?.copyWith(color: tokens.mutedText)),
                              const SizedBox(width: AppSpacing.unit),
                            ],
                            Icon(Icons.chevron_right_rounded, size: 18, color: tokens.mutedText),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            if (index != categories.length - 1) Divider(height: 1, indent: AppSpacing.discoveryPanelPadding + 26, color: tokens.divider),
          ],
        ],
      ),
    );
  }
}

BorderRadius _rowRadius(int index, int length) {
  const radius = Radius.circular(12);
  return BorderRadius.only(
    topLeft: index == 0 ? radius : Radius.zero,
    topRight: index == 0 ? radius : Radius.zero,
    bottomLeft: index == length - 1 ? radius : Radius.zero,
    bottomRight: index == length - 1 ? radius : Radius.zero,
  );
}

DiscoveryCoverVariant _coverVariant(String id) {
  final checksum = id.codeUnits.fold<int>(0, (sum, value) => sum + value);
  return DiscoveryCoverVariant.values[checksum % DiscoveryCoverVariant.values.length];
}
