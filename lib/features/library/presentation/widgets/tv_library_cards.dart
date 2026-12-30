/// TV hero and landscape cards reuse app cover decoding and privacy rules.
/// Display only real source metadata; focus and commands are explicit inputs.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/features/library/presentation/tv_library_data.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'library_book_cover.dart';

class TvLibraryCover extends StatelessWidget {
  const TvLibraryCover({required this.entry, required this.width, required this.height, this.showPlaceholderLabels = true, super.key});
  final TvLibraryEntry entry;
  final double width;
  final double height;
  final bool showPlaceholderLabels;

  @override
  Widget build(BuildContext context) => LibraryBookCover(
    title: entry.book.title,
    showPlaceholderLabels: showPlaceholderLabels,
    variant: entry.book.coverVariant,
    width: width,
    height: height,
    contentKind: entry.book.contentKind,
    coverBytes: entry.book.coverBytes,
    coverRequest: entry.book.coverRequest,
    assetPath: entry.book.coverAssetPath,
    isBlurred: entry.book.isCoverBlurred,
    fit: BoxFit.cover,
  );
}

class TvLibraryHero extends StatelessWidget {
  const TvLibraryHero({required this.entry, required this.onPlay, required this.onDetail, super.key});
  final TvLibraryEntry entry;
  final VoidCallback onPlay;
  final VoidCallback onDetail;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700;
        final layout = TvLayout.of(context);
        final compact = layout.compactness >= .5;
        final bannerHeight = math.min(constraints.maxWidth * .19, MediaQuery.sizeOf(context).height * .32).clamp(0.0, 440.0);
        return ClipRRect(
          borderRadius: AppRadii.detailCard,
          child: Stack(
            children: [
              if (wide)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: constraints.maxWidth * .56,
                  child: LayoutBuilder(
                    builder: (_, box) =>
                        TvLibraryCover(entry: entry, width: box.maxWidth, height: box.maxHeight, showPlaceholderLabels: false),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        tokens.pageBackground,
                        tokens.pageBackground.withValues(alpha: .93),
                        tokens.pageBackground.withValues(alpha: .12),
                      ],
                      stops: const [.44, .5, 1],
                    ),
                  ),
                ),
              ),
              // The banner artwork shares the play action without adding a
              // second remote or accessibility stop for the same command.
              if (wide)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: constraints.maxWidth * .44,
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(canRequestFocus: false, excludeFromSemantics: true, onTap: onPlay),
                  ),
                ),
              Container(
                alignment: Alignment.centerLeft,
                constraints: BoxConstraints(minHeight: wide ? bannerHeight : 0),
                padding: EdgeInsets.all(wide ? 32 - 24 * layout.compactness : 16 - 8 * layout.compactness),
                child: SizedBox(
                  width: wide ? math.min(constraints.maxWidth * .54, 900) : constraints.maxWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!compact || entry.hasHistory) ...[
                        Text(entry.hasHistory ? '继续观看' : '我的影视', style: theme.textTheme.titleLarge?.copyWith(color: tokens.mutedText)),
                        SizedBox(height: 12 - 8 * layout.compactness),
                      ],
                      Text(
                        entry.book.title,
                        maxLines: compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineLarge?.copyWith(
                          fontSize: wide ? 40 - 18 * layout.compactness + 8 * layout.expansion : 28 - 6 * layout.compactness,
                          fontWeight: AppTypography.heading,
                        ),
                      ),
                      SizedBox(height: 12 - 8 * layout.compactness),
                      Text(
                        [entry.kindLabel, ?entry.summary?.sourceName, entry.progressLabel].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(color: tokens.mutedText, fontWeight: AppTypography.regular),
                      ),
                      if (entry.summary?.description case final description?) ...[
                        SizedBox(height: 12 - 8 * layout.compactness),
                        Text(description, maxLines: compact ? 1 : 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                      ],
                      SizedBox(height: 24 - 18 * layout.compactness),
                      Wrap(
                        spacing: 16 - 8 * layout.compactness,
                        runSpacing: 12 - 8 * layout.compactness,
                        children: [
                          TvFocusable(
                            key: const Key('tv-continue'),
                            autofocus: true,
                            selected: true,
                            onPressed: onPlay,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.play_arrow_rounded, size: 30 - 8 * layout.compactness),
                                const SizedBox(width: 8),
                                Flexible(child: Text(entry.hasHistory ? '继续播放' : '立即播放', style: theme.textTheme.titleLarge)),
                              ],
                            ),
                          ),
                          TvFocusable(
                            key: const Key('tv-hero-detail'),
                            onPressed: onDetail,
                            child: Text('查看详情', style: theme.textTheme.titleLarge),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class TvLibraryCard extends StatelessWidget {
  const TvLibraryCard({required this.entry, required this.width, required this.onOpen, required this.onMore, super.key});
  final TvLibraryEntry entry;
  final double width;
  final VoidCallback onOpen;
  final VoidCallback onMore;

  static double _labelInset(TvLayout layout) => 10 - 6 * layout.compactness;
  static double _labelGap(TvLayout layout) => 6 - 4 * layout.compactness;

  // Reserve the two actual line heights and the separate More target. Scaling
  // all the desktop whitespace with the system font clips a row on phones.
  static double detailsHeight(BuildContext context, TvLayout layout, double scale) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) => (scaler.scale(style.fontSize!) * (style.height ?? 1.5)).ceilToDouble();
    final more = math.max(layout.controlHeight, line(text.bodyMedium!) + 24 * layout.insetFactor);
    final labels = line(text.titleLarge!) + line(text.bodyLarge!) + 2 * _labelInset(layout) + _labelGap(layout);
    final required = labels + more + 6 + 4 + 2; // Focus inset, button gap and pixel rounding.
    return required + math.max(0.0, 160 * scale - required) * (1 - layout.compactness);
  }

  @override
  Widget build(BuildContext context) {
    final layout = TvLayout.of(context);
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TvFocusable(
            key: Key('tv-card-${entry.book.id}'),
            label: entry.book.title,
            onPressed: onOpen,
            onMore: onMore,
            padding: const EdgeInsets.all(3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: AppRadii.detailControl,
                  child: TvLibraryCover(entry: entry, width: width - 12, height: (width - 12) * 9 / 16, showPlaceholderLabels: false),
                ),
                Padding(
                  padding: EdgeInsets.all(_labelInset(layout)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge),
                      SizedBox(height: _labelGap(layout)),
                      Text(
                        '${entry.kindLabel} · ${entry.progressLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: AppThemeTokens.of(context).mutedText),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          // On resize the grid changes immediately while the button's previous
          // minimum height is still animating. Let it fit the reserved space.
          Flexible(
            child: TvFocusable(
              key: Key('tv-more-${entry.book.id}'),
              onPressed: onMore,
              child: const Text('更多', textAlign: TextAlign.center),
            ),
          ),
        ],
      ),
    );
  }
}
