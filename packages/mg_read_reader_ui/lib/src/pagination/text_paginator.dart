import 'package:flutter/widgets.dart';

import '../api/models.dart';
import 'reader_text_layout.dart';

@immutable
class ReaderPageBlock {
  const ReaderPageBlock({
    required this.paragraphId,
    required this.text,
    required this.startOffset,
    required this.isParagraphStart,
    required this.isParagraphEnd,
    this.endsWithSoftBreak = false,
    this.paragraphTrailingWidth = 0,
    this.paragraphTrailingHeight = 0,
  });

  final String paragraphId;
  final String text;
  final int startOffset;
  final bool isParagraphStart;
  final bool isParagraphEnd;

  /// A page cut inside a paragraph may also coincide with a hard line break.
  /// Only a soft break should expand the last line to the right margin.
  final bool endsWithSoftBreak;

  /// Fixed inline width reserved after the paragraph's last character.
  final double paragraphTrailingWidth;

  /// Fixed inline height reserved after the paragraph's last character.
  final double paragraphTrailingHeight;

  bool get hasParagraphTrailing =>
      paragraphTrailingWidth > 0 && paragraphTrailingHeight > 0;

  int get endOffset => startOffset + text.length;

  // At a page cut the offset belongs to the next block. A true paragraph
  // end remains addressable, including the end anchor of the last chapter.
  bool containsOffset(int offset) =>
      offset >= startOffset &&
      (offset < endOffset || (offset == endOffset && isParagraphEnd));
}

@immutable
class ReaderPage {
  ReaderPage({
    required List<ReaderPageBlock> blocks,
    this.titleRange,
    this.showsChapterTrailing = false,
    this.chapterTrailingHeight = 0,
  }) : blocks = List.unmodifiable(blocks);

  final List<ReaderPageBlock> blocks;
  final TextRange? titleRange;
  bool get showsTitle => titleRange != null;
  final bool showsChapterTrailing;
  final double chapterTrailingHeight;

  String get paragraphId => blocks.isEmpty ? '' : blocks.first.paragraphId;
  int get characterOffset => blocks.isEmpty ? 0 : blocks.first.startOffset;
}

/// Uncommitted page state carried between bounded pagination batches.
///
/// A batch boundary is only a scheduling boundary. It must never become a
/// visible page boundary while there is still room for another line.
@immutable
class ReaderPageContinuation {
  ReaderPageContinuation({
    required List<ReaderPageBlock> blocks,
    required this.usedHeight,
    this.titleRange,
    this.nextTitleOffset,
  }) : blocks = List.unmodifiable(blocks);

  final List<ReaderPageBlock> blocks;
  final double usedHeight;
  final TextRange? titleRange;

  /// A page-limited prelayout can yield before reaching the first body block.
  /// This is a transient title cursor, never a persisted body anchor.
  final int? nextTitleOffset;

  bool get isEmpty =>
      blocks.isEmpty && titleRange == null && nextTitleOffset == null;
}

/// Result of one bounded pagination batch.
@immutable
class ReaderPaginationBatch {
  ReaderPaginationBatch({
    required List<ReaderPage> pages,
    required this.continuation,
    required this.nextParagraphIndex,
    required this.nextCharacterOffset,
    required this.isComplete,
  }) : pages = List.unmodifiable(pages);

  /// Fully filled pages produced by this batch.
  final List<ReaderPage> pages;

  /// The still-fillable final page, if the caller has more text to process.
  final ReaderPageContinuation continuation;

  /// Paragraph index at which a page-bounded caller should resume.
  final int nextParagraphIndex;

  /// Character offset within [nextParagraphIndex] at which work should resume.
  final int nextCharacterOffset;

  /// Whether all supplied paragraphs were consumed.
  final bool isComplete;
}

class TextPaginator {
  const TextPaginator({this.onBatchPaginated, this.onParagraphVisited});

  static final RegExp _hardBreak = RegExp(r'[\n\r\v\f\u0085\u2028\u2029]');
  // Ignore trailing spaces for this decision, but keep explicit line breaks.
  static final RegExp _punctuationAtEnd = RegExp(
    r'\p{P}[\p{Zs}\t]*$',
    unicode: true,
  );

  /// Optional diagnostic hook invoked once for each bounded paginate call.
  final void Function()? onBatchPaginated;

  /// Optional paragraph-visit hook used by bounded layout diagnostics.
  final void Function(String paragraphId)? onParagraphVisited;

  List<ReaderPage> paginate({
    required TextChapterContent chapter,
    required double width,
    required double height,
    required TextStyle titleStyle,
    required TextStyle bodyStyle,
    required double paragraphSpacing,
    int firstLineIndent = 2,
    TextDirection textDirection = TextDirection.ltr,
    TextScaler textScaler = TextScaler.noScaling,
    double paragraphTrailingWidth = 0,
    double paragraphTrailingHeight = 0,
    double chapterTrailingHeight = 0,
    bool includeChapterTitle = true,
    int? maximumPages,
    int paragraphBaseOffset = 0,
    int firstParagraphStartOffset = 0,
    String? stopAfterParagraphId,
    int stopAfterCharacterOffset = 0,
  }) => paginateBatch(
    chapter: chapter,
    width: width,
    height: height,
    titleStyle: titleStyle,
    bodyStyle: bodyStyle,
    paragraphSpacing: paragraphSpacing,
    firstLineIndent: firstLineIndent,
    textDirection: textDirection,
    textScaler: textScaler,
    paragraphTrailingWidth: paragraphTrailingWidth,
    paragraphTrailingHeight: paragraphTrailingHeight,
    chapterTrailingHeight: chapterTrailingHeight,
    includeChapterTitle: includeChapterTitle,
    maximumPages: maximumPages,
    paragraphBaseOffset: paragraphBaseOffset,
    firstParagraphStartOffset: firstParagraphStartOffset,
    stopAfterParagraphId: stopAfterParagraphId,
    stopAfterCharacterOffset: stopAfterCharacterOffset,
    finish: true,
  ).pages;

  /// Paginates one bounded group of paragraphs without turning its end into a
  /// page break. Pass the returned [ReaderPaginationBatch.continuation] to the
  /// next group and set [finish] only for the final group.
  ReaderPaginationBatch paginateBatch({
    required TextChapterContent chapter,
    required double width,
    required double height,
    required TextStyle titleStyle,
    required TextStyle bodyStyle,
    required double paragraphSpacing,
    int firstLineIndent = 2,
    TextDirection textDirection = TextDirection.ltr,
    TextScaler textScaler = TextScaler.noScaling,
    double paragraphTrailingWidth = 0,
    double paragraphTrailingHeight = 0,
    double chapterTrailingHeight = 0,
    bool includeChapterTitle = true,
    int? maximumPages,
    int paragraphBaseOffset = 0,
    int firstParagraphStartOffset = 0,
    String? stopAfterParagraphId,
    int stopAfterCharacterOffset = 0,
    ReaderPageContinuation? continuation,
    bool finish = false,
  }) {
    if (width <= 0 || height <= 0) {
      return ReaderPaginationBatch(
        pages: const <ReaderPage>[],
        continuation: ReaderPageContinuation(
          blocks: const <ReaderPageBlock>[],
          usedHeight: 0,
        ),
        nextParagraphIndex: chapter.paragraphs.length,
        nextCharacterOffset: 0,
        isComplete: true,
      );
    }

    final List<ReaderPage> pages = <ReaderPage>[];
    List<ReaderPageBlock> blocks =
        continuation?.blocks.toList() ?? <ReaderPageBlock>[];
    final bodyLayout = ReaderTextLayout(
      width: width,
      style: bodyStyle,
      direction: textDirection,
      scaler: textScaler,
    );
    var usedHeight = continuation?.usedHeight ?? 0.0;
    TextRange? titleRange = continuation?.titleRange;
    int? titleOffset = continuation == null
        ? (includeChapterTitle ? 0 : null)
        : continuation.nextTitleOffset;
    var reachedAnchor = false;
    var reachedPageLimit = false;
    var nextParagraphIndex = chapter.paragraphs.length;
    var nextCharacterOffset = 0;

    bool containsAnchor(ReaderPageBlock block) =>
        stopAfterParagraphId != null &&
        block.paragraphId == stopAfterParagraphId &&
        block.containsOffset(stopAfterCharacterOffset);

    void commitPage() {
      if (blocks.isEmpty && titleRange == null && pages.isNotEmpty) return;
      pages.add(ReaderPage(blocks: blocks, titleRange: titleRange));
      if (pages.last.blocks.any(containsAnchor)) reachedAnchor = true;
      if (maximumPages != null && pages.length >= maximumPages) {
        reachedPageLimit = true;
      }
      blocks = <ReaderPageBlock>[];
      usedHeight = 0;
      titleRange = null;
    }

    // Title-only pages have no trailing gap. Keep the 28-pixel separator
    // only where a title shares a page with the first paragraph.
    if (titleOffset != null) {
      final titleLayout = ReaderTextLayout(
        width: width,
        style: titleStyle,
        direction: textDirection,
        scaler: textScaler,
      );
      while (titleOffset != null) {
        final start = titleOffset;
        // Once a title has overflowed, probe from the saved cursor instead
        // of laying out the entire remaining title again for each page.
        final titleHeight = start == 0
            ? titleLayout.height(chapter.title)
            : null;
        final end = titleHeight != null && titleHeight <= height
            ? chapter.title.length
            : _largestFittingEnd(
                source: chapter.title,
                start: start,
                layout: titleLayout,
                availableHeight: height,
                firstLineIndent: 0,
              );
        if (end == chapter.title.length) {
          titleRange = TextRange(start: start, end: chapter.title.length);
          titleOffset = null;
          usedHeight =
              (titleHeight ??
                  titleLayout.height(chapter.title.substring(start))) +
              28;
          break;
        }
        // If even one line cannot fit, the title-only view scrolls vertically.
        titleOffset = end > start ? end : null;
        titleRange = TextRange(
          start: start,
          end: titleOffset ?? chapter.title.length,
        );
        commitPage();
        if (reachedPageLimit) {
          nextParagraphIndex = 0;
          break;
        }
      }
    }

    for (
      var paragraphIndex = 0;
      paragraphIndex < chapter.paragraphs.length && !reachedPageLimit;
      paragraphIndex++
    ) {
      final TextParagraph paragraph = chapter.paragraphs[paragraphIndex];
      onParagraphVisited?.call(paragraph.id);
      // Never trim source text: offsets are semantic positions in the exact
      // host-provided paragraph, not positions in a display-only copy.
      final int baseOffset = paragraphIndex == 0 ? paragraphBaseOffset : 0;
      final String source = paragraph.text;
      var offset = paragraphIndex == 0
          ? firstParagraphStartOffset.clamp(0, source.length)
          : 0;
      final double trailingWidth = paragraphTrailingWidth
          .clamp(0, width)
          .toDouble();
      final double trailingHeight = paragraphTrailingHeight
          .clamp(0, height)
          .toDouble();
      final bool hasTrailing = trailingWidth > 0 && trailingHeight > 0;
      if (source.isEmpty) {
        if (!hasTrailing) continue;
        final double requiredHeight =
            paragraphSpacing +
            bodyLayout.height(
              '',
              trailingWidth: trailingWidth,
              trailingHeight: trailingHeight,
            );
        if (usedHeight + requiredHeight > height &&
            (blocks.isNotEmpty || titleRange != null)) {
          commitPage();
          if (reachedPageLimit) {
            nextParagraphIndex = paragraphIndex;
            break;
          }
        }
        blocks.add(
          ReaderPageBlock(
            paragraphId: paragraph.id,
            text: '',
            startOffset: baseOffset,
            isParagraphStart: true,
            isParagraphEnd: true,
            paragraphTrailingWidth: trailingWidth,
            paragraphTrailingHeight: trailingHeight,
          ),
        );
        usedHeight += requiredHeight;
        if (containsAnchor(blocks.last)) {
          commitPage();
          break;
        }
        continue;
      }

      while (offset < source.length && !reachedPageLimit) {
        final available = height - usedHeight;
        final bool paragraphStart = offset == 0 && baseOffset == 0;
        final indent = paragraphStart ? firstLineIndent : 0;
        int end = _largestFittingEnd(
          source: source,
          start: offset,
          layout: bodyLayout,
          availableHeight: available,
          firstLineIndent: indent,
        );

        // Only consider dropping the comment when all remaining text fits.
        // Reserving a single code point for the button would otherwise strand
        // a full stop or closing quote on the next page.
        var showTrailing = end == source.length && hasTrailing;
        if (showTrailing) {
          final remaining = source.substring(offset);
          final double inlineHeight = bodyLayout.height(
            remaining,
            firstLineIndent: indent,
            trailingWidth: trailingWidth,
            trailingHeight: trailingHeight,
          );
          final fitsInline = inlineHeight <= available + 0.1;
          if (!fitsInline && _punctuationAtEnd.hasMatch(remaining)) {
            showTrailing = false;
          } else if (!fitsInline) {
            final int lastCharacterStart = _boundaryAtOrBefore(
              source,
              source.length - 1,
            );
            final int splitEnd = _largestFittingEnd(
              source: source,
              start: offset,
              maxEnd: lastCharacterStart,
              layout: bodyLayout,
              availableHeight: available,
              firstLineIndent: indent,
            );
            if (splitEnd > offset) {
              end = splitEnd;
              showTrailing = false;
            } else if (blocks.isNotEmpty || titleRange != null) {
              commitPage();
              continue;
            }
          }
        }

        if (end <= offset) {
          if (blocks.isNotEmpty || titleRange != null) {
            commitPage();
            continue;
          }
          final int forcedEnd = _nextBoundary(source, offset);
          final bool paragraphEnd = forcedEnd == source.length;
          blocks.add(
            ReaderPageBlock(
              paragraphId: paragraph.id,
              text: source.substring(offset, forcedEnd),
              startOffset: offset + baseOffset,
              isParagraphStart: paragraphStart,
              isParagraphEnd: paragraphEnd,
              paragraphTrailingWidth: paragraphEnd ? trailingWidth : 0,
              paragraphTrailingHeight: paragraphEnd ? trailingHeight : 0,
            ),
          );
          offset = forcedEnd;
          if (containsAnchor(blocks.last)) {
            commitPage();
            reachedAnchor = true;
            break;
          }
          commitPage();
          continue;
        }

        final String chunk = source.substring(offset, end);
        final bool paragraphEnd = end == source.length;
        final double chunkHeight = bodyLayout.height(
          chunk,
          firstLineIndent: indent,
          trailingWidth: showTrailing ? trailingWidth : 0,
          trailingHeight: showTrailing ? trailingHeight : 0,
        );
        blocks.add(
          ReaderPageBlock(
            paragraphId: paragraph.id,
            text: chunk,
            startOffset: offset + baseOffset,
            isParagraphStart: paragraphStart,
            isParagraphEnd: paragraphEnd,
            endsWithSoftBreak:
                !paragraphEnd &&
                _hardBreak.matchAsPrefix(source, end) == null &&
                _hardBreak.matchAsPrefix(source, end - 1) == null,
            paragraphTrailingWidth: showTrailing ? trailingWidth : 0,
            paragraphTrailingHeight: showTrailing ? trailingHeight : 0,
          ),
        );
        usedHeight += chunkHeight;
        offset = end;

        if (containsAnchor(blocks.last)) {
          commitPage();
          reachedAnchor = true;
          break;
        }

        if (paragraphEnd) {
          usedHeight += paragraphSpacing;
        } else {
          commitPage();
        }
      }
      if (reachedPageLimit) {
        if (offset < source.length) {
          nextParagraphIndex = paragraphIndex;
          nextCharacterOffset = offset;
        } else {
          nextParagraphIndex = paragraphIndex + 1;
          nextCharacterOffset = 0;
        }
      }
      if (reachedAnchor || reachedPageLimit) break;
    }

    if (finish && (blocks.isNotEmpty || titleRange != null || pages.isEmpty)) {
      commitPage();
    }
    final double resolvedChapterTrailingHeight = chapterTrailingHeight
        .clamp(0, height)
        .toDouble();
    if (finish &&
        !reachedAnchor &&
        !reachedPageLimit &&
        resolvedChapterTrailingHeight > 0) {
      pages.add(
        ReaderPage(
          blocks: const <ReaderPageBlock>[],
          showsChapterTrailing: true,
          chapterTrailingHeight: resolvedChapterTrailingHeight,
        ),
      );
    }
    onBatchPaginated?.call();
    return ReaderPaginationBatch(
      pages: pages,
      continuation: ReaderPageContinuation(
        blocks: blocks,
        usedHeight: usedHeight,
        titleRange: titleRange,
        nextTitleOffset: titleOffset,
      ),
      nextParagraphIndex: nextParagraphIndex,
      nextCharacterOffset: nextCharacterOffset,
      isComplete:
          titleOffset == null &&
          nextParagraphIndex >= chapter.paragraphs.length,
    );
  }

  int pageIndexForAnchor(
    List<ReaderPage> pages,
    String paragraphId,
    int characterOffset,
  ) {
    for (var pageIndex = 0; pageIndex < pages.length; pageIndex++) {
      final ReaderPage page = pages[pageIndex];
      for (final ReaderPageBlock block in page.blocks) {
        if (block.paragraphId == paragraphId &&
            block.containsOffset(characterOffset)) {
          return pageIndex;
        }
      }
    }
    return 0;
  }

  int _largestFittingEnd({
    required String source,
    required int start,
    int? maxEnd,
    required ReaderTextLayout layout,
    required double availableHeight,
    required int firstLineIndent,
  }) {
    final int limit = (maxEnd ?? source.length).clamp(start, source.length);
    if (start >= limit || availableHeight <= 0) return start;

    bool fits(int end) {
      return layout.height(
            source.substring(start, end),
            firstLineIndent: firstLineIndent,
          ) <=
          availableHeight + 0.1;
    }

    int low = start;
    int span = 1;
    int high = limit;
    while (low < limit) {
      int probe = (start + span).clamp(start + 1, limit);
      probe = _boundaryAtOrBefore(source, probe);
      if (probe <= low) probe = _nextBoundary(source, low).clamp(0, limit);
      if (probe <= low || !fits(probe)) {
        high = probe;
        break;
      }
      low = probe;
      if (low == limit) return low;
      final int remaining = limit - start;
      span = span >= remaining ~/ 2 ? remaining : span * 2;
    }

    while (_nextBoundary(source, low) < high) {
      int mid = low + ((high - low) ~/ 2);
      mid = _boundaryAtOrBefore(source, mid);
      if (mid <= low) mid = _nextBoundary(source, low);
      if (mid >= high) break;
      if (fits(mid)) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return low;
  }

  int _boundaryAtOrBefore(String value, int offset) {
    int result = offset.clamp(0, value.length);
    if (result > 0 &&
        result < value.length &&
        _isLowSurrogate(value.codeUnitAt(result))) {
      result--;
    }
    return result;
  }

  int _nextBoundary(String value, int offset) {
    if (offset >= value.length) return value.length;
    var result = offset + 1;
    if (result < value.length && _isLowSurrogate(value.codeUnitAt(result))) {
      result++;
    }
    return result.clamp(0, value.length);
  }

  bool _isLowSurrogate(int codeUnit) =>
      codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;
}
