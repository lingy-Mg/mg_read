/// TV hero and landscape cards reuse app cover decoding and privacy rules.
/// Display only real source metadata; focus and commands are explicit inputs.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/app/app_tv_theme.dart';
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
                padding: EdgeInsets.all(
                  compact
                      ? 12
                      : wide
                      ? 32
                      : 16,
                ),
                child: SizedBox(
                  width: wide ? math.min(constraints.maxWidth * .54, 900) : constraints.maxWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.hasHistory ? '继续观看' : '我的影视', style: theme.textTheme.titleLarge),
                      SizedBox(height: compact ? 4 : 12),
                      Text(
                        entry.book.title,
                        maxLines: compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineLarge?.copyWith(
                          fontSize: compact
                              ? 24
                              : wide
                              ? 40 + 8 * layout.expansion
                              : 28,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: compact ? 4 : 12),
                      Text(
                        [entry.kindLabel, ?entry.summary?.sourceName, entry.progressLabel].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(color: tokens.mutedText),
                      ),
                      if (entry.summary?.description case final description?) ...[
                        SizedBox(height: compact ? 4 : 12),
                        Text(description, maxLines: compact ? 1 : 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                      ],
                      SizedBox(height: compact ? 8 : 24),
                      Wrap(
                        spacing: 16,
                        runSpacing: 12,
                        children: [
                          TvFocusable(
                            key: const Key('tv-continue'),
                            autofocus: true,
                            selected: true,
                            onPressed: onPlay,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.play_arrow_rounded, size: 30),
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

  @override
  Widget build(BuildContext context) => SizedBox(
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
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 6),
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
        TvFocusable(
          key: Key('tv-more-${entry.book.id}'),
          onPressed: onMore,
          child: const Text('更多', textAlign: TextAlign.center),
        ),
      ],
    ),
  );
}
