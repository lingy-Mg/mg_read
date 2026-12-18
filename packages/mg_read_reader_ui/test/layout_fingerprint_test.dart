import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:novel_reader_ui/src/pagination/layout_cache.dart';
import 'package:novel_reader_ui/src/pagination/text_paginator.dart';

void main() {
  test('chapter performance events are bounded and immutable', () {
    const ReaderChapterPerformanceEvent event =
        ReaderChapterPerformanceEvent.success(
          phase: ReaderChapterPerformancePhase.adjacentPreparation,
          operationId: 7,
          duration: Duration(milliseconds: 12),
          pageCount: 4,
          paragraphCount: 8,
        );
    expect(event.outcome, ReaderChapterPerformanceOutcome.success);
    expect(event.operationId, 7);
    expect(event.duration, const Duration(milliseconds: 12));
    expect(event.pageCount, 4);
    expect(event.paragraphCount, 8);
  });

  test('every layout-affecting identity change misses the fingerprint', () {
    final ReaderLayoutFingerprint base = _key();
    final List<ReaderLayoutFingerprint> changed = <ReaderLayoutFingerprint>[
      _key(viewport: const Size(520, 720)),
      _key(safeArea: const EdgeInsets.only(top: 24)),
      _key(devicePixelRatio: 3),
      _key(textScale: 1.3),
      _key(fontVersion: 'font-v2'),
      _key(layoutSettings: 'line-height-2.1'),
      _key(paragraphCommentPlaceholder: 48),
      _key(chapterCommentPlaceholder: 168),
      _key(textDirection: TextDirection.rtl),
    ];

    for (final ReaderLayoutFingerprint candidate in changed) {
      expect(candidate, isNot(equals(base)));
    }
    expect(
      _key(contentVersion: null, sessionId: 2),
      isNot(equals(_key(contentVersion: null, sessionId: 1))),
    );
    expect(
      _key(contentVersion: 'stable-v1', sessionId: 2),
      equals(_key(contentVersion: 'stable-v1', sessionId: 1)),
    );
  });

  test('bounded LRU reuses versioned layouts across reader sessions', () {
    final ReaderLayoutLru cache = ReaderLayoutLru(capacity: 1);
    final ReaderLayoutFingerprint versioned = _key(contentVersion: 'v1');
    final ReaderPage page = ReaderPage(
      blocks: <ReaderPageBlock>[
        const ReaderPageBlock(
          paragraphId: 'p1',
          text: '正文',
          startOffset: 0,
          isParagraphStart: true,
          isParagraphEnd: true,
        ),
      ],
    );
    cache.put(versioned, <ReaderPage>[page]);
    expect(cache.contains(versioned), isTrue);
    expect(cache.take(_key(contentVersion: 'v1', sessionId: 99)), isNotNull);

    final ReaderLayoutFingerprint unknownSession = _key(
      contentVersion: null,
      sessionId: 1,
    );
    cache.put(unknownSession, <ReaderPage>[page]);
    expect(cache.take(_key(contentVersion: null, sessionId: 2)), isNull);
  });

  test(
    'pagination batch hook proves work is split without a final full call',
    () {
      var calls = 0;
      final TextPaginator paginator = TextPaginator(
        onBatchPaginated: () => calls++,
      );
      final TextChapterContent chapter = TextChapterContent(
        chapterId: 'chapter-1',
        title: '第一章',
        paragraphs: List<TextParagraph>.generate(
          18,
          (int index) => TextParagraph(id: 'p$index', text: '段落 $index。'),
        ),
      );
      final TextStyle style = const TextStyle(fontSize: 16, height: 1.5);
      for (var start = 0; start < chapter.paragraphs.length; start += 6) {
        final int end = (start + 6).clamp(0, chapter.paragraphs.length);
        paginator.paginate(
          chapter: TextChapterContent(
            chapterId: chapter.chapterId,
            title: chapter.title,
            paragraphs: chapter.paragraphs.sublist(start, end),
          ),
          width: 300,
          height: 500,
          titleStyle: style,
          bodyStyle: style,
          paragraphSpacing: 8,
          includeChapterTitle: start == 0,
        );
      }
      expect(calls, 3);
    },
  );

  test('a bounded batch continues filling the preceding page', () {
    final TextPaginator paginator = const TextPaginator();
    final TextStyle titleStyle = const TextStyle(fontSize: 22, height: 1.35);
    final TextStyle bodyStyle = const TextStyle(fontSize: 16, height: 1.5);
    final List<TextParagraph> paragraphs = List<TextParagraph>.generate(
      9,
      (int index) => TextParagraph(id: 'p$index', text: '第 $index 段。'),
    );

    final ReaderPaginationBatch first = paginator.paginateBatch(
      chapter: TextChapterContent(
        chapterId: 'chapter-1',
        title: '第一章',
        paragraphs: paragraphs.take(8).toList(),
      ),
      width: 300,
      height: 390,
      titleStyle: titleStyle,
      bodyStyle: bodyStyle,
      paragraphSpacing: 8,
      finish: false,
    );
    expect(first.pages, isEmpty);
    expect(first.continuation.blocks, hasLength(8));

    final ReaderPaginationBatch last = paginator.paginateBatch(
      chapter: TextChapterContent(
        chapterId: 'chapter-1',
        title: '第一章',
        paragraphs: <TextParagraph>[paragraphs.last],
      ),
      width: 300,
      height: 390,
      titleStyle: titleStyle,
      bodyStyle: bodyStyle,
      paragraphSpacing: 8,
      includeChapterTitle: false,
      continuation: first.continuation,
      finish: true,
    );

    expect(last.pages, hasLength(1));
    expect(last.pages.single.blocks, hasLength(9));
  });

  test('page-bounded pagination resumes a long paragraph exactly', () {
    const TextPaginator paginator = TextPaginator();
    const TextStyle titleStyle = TextStyle(fontSize: 22, height: 1.35);
    const TextStyle bodyStyle = TextStyle(fontSize: 16, height: 1.5);
    final String text = List<String>.filled(900, '连续正文').join();
    final TextChapterContent chapter = TextChapterContent(
      chapterId: 'chapter-long',
      title: '长段落',
      paragraphs: <TextParagraph>[
        TextParagraph(id: 'long-paragraph', text: text),
      ],
    );
    final List<ReaderPage> pages = <ReaderPage>[];
    ReaderPageContinuation? continuation;
    var characterOffset = 0;
    var sliceCount = 0;

    while (true) {
      final ReaderPaginationBatch batch = paginator.paginateBatch(
        chapter: chapter,
        width: 300,
        height: 180,
        titleStyle: titleStyle,
        bodyStyle: bodyStyle,
        paragraphSpacing: 8,
        includeChapterTitle: sliceCount == 0,
        maximumPages: 1,
        firstParagraphStartOffset: characterOffset,
        continuation: continuation,
        finish: false,
      );
      pages.addAll(batch.pages);
      continuation = batch.continuation;
      sliceCount += 1;
      if (batch.isComplete) break;
      expect(batch.nextParagraphIndex, 0);
      expect(batch.nextCharacterOffset, greaterThan(characterOffset));
      characterOffset = batch.nextCharacterOffset;
    }
    if (!continuation.isEmpty || pages.isEmpty) {
      pages.addAll(
        paginator
            .paginateBatch(
              chapter: TextChapterContent(
                chapterId: chapter.chapterId,
                title: chapter.title,
                paragraphs: const <TextParagraph>[],
              ),
              width: 300,
              height: 180,
              titleStyle: titleStyle,
              bodyStyle: bodyStyle,
              paragraphSpacing: 8,
              includeChapterTitle: false,
              continuation: continuation,
              finish: true,
            )
            .pages,
      );
    }

    final List<ReaderPageBlock> blocks = <ReaderPageBlock>[
      for (final page in pages) ...page.blocks,
    ];
    expect(sliceCount, greaterThan(1));
    expect(blocks.map((block) => block.text).join(), text);
    expect(blocks.first.startOffset, 0);
    expect(blocks.last.endOffset, text.length);
    for (var index = 1; index < blocks.length; index += 1) {
      expect(blocks[index].startOffset, blocks[index - 1].endOffset);
    }
  });

  test(
    'one-page slices preserve a multi-page title and the first body block',
    () {
      const paginator = TextPaginator();
      const style = TextStyle(fontSize: 20, height: 1.5);
      final chapter = TextChapterContent(
        chapterId: 'title',
        title: '超长章节标题' * 18,
        paragraphs: const [TextParagraph(id: 'p', text: '正文开始。')],
      );
      final pages = <ReaderPage>[];
      ReaderPageContinuation? continuation;
      var offset = 0;
      for (var slice = 0; slice < 20; slice++) {
        final batch = paginator.paginateBatch(
          chapter: chapter,
          width: 180,
          height: 104,
          titleStyle: style,
          bodyStyle: style,
          paragraphSpacing: 8,
          firstParagraphStartOffset: offset,
          includeChapterTitle: slice == 0,
          maximumPages: 1,
          continuation: continuation,
          finish: true,
        );
        expect(batch.pages, hasLength(1));
        pages.addAll(batch.pages);
        if (batch.isComplete) break;
        expect(batch.nextParagraphIndex, 0);
        offset = batch.nextCharacterOffset;
        continuation = batch.continuation;
      }
      expect(pages.where((p) => p.showsTitle).length, greaterThan(1));
      expect(
        pages.map((p) => p.titleRange?.textInside(chapter.title) ?? '').join(),
        chapter.title,
      );
      expect(pages.expand((p) => p.blocks).single.text, '正文开始。');
    },
  );

  test(
    'page cuts belong to the next block and the final offset to the last',
    () {
      const paginator = TextPaginator();
      const style = TextStyle(fontSize: 18, height: 1.5);
      final text = '连续正文' * 40;
      final chapter = TextChapterContent(
        chapterId: 'boundary',
        title: '',
        paragraphs: [TextParagraph(id: 'p', text: text)],
      );
      List<ReaderPage> paginate({int? stop}) => paginator.paginate(
        chapter: chapter,
        width: 160,
        height: 62,
        bodyStyle: style,
        titleStyle: style,
        paragraphSpacing: 8,
        includeChapterTitle: false,
        stopAfterParagraphId: stop == null ? null : 'p',
        stopAfterCharacterOffset: stop ?? 0,
      );
      final pages = paginate();
      final cut = pages[1].characterOffset;
      expect(paginator.pageIndexForAnchor(pages, 'p', cut - 1), 0);
      expect(paginator.pageIndexForAnchor(pages, 'p', cut), 1);
      expect(paginate(stop: cut).last.characterOffset, cut);
      expect(
        paginator.pageIndexForAnchor(pages, 'p', text.length),
        pages.length - 1,
      );
    },
  );

  test('omitting an orphaning comment keeps the next paragraph intact', () {
    const paginator = TextPaginator();
    const style = TextStyle(fontSize: 16, height: 1.25);
    for (final tail in ['。', '！”', '.  ']) {
      final text = '这一句结束$tail';
      final pages = paginator.paginate(
        chapter: TextChapterContent(
          chapterId: 'comments',
          title: '',
          paragraphs: [
            const TextParagraph(id: 'first', text: '上文'),
            TextParagraph(id: 'middle', text: text),
            const TextParagraph(id: 'last', text: '下文。'),
          ],
        ),
        width: 320,
        height: 80,
        bodyStyle: style,
        titleStyle: style,
        paragraphSpacing: 4,
        firstLineIndent: 0,
        includeChapterTitle: false,
        paragraphTrailingWidth: 48,
        paragraphTrailingHeight: 48,
      );
      expect(pages, hasLength(2));
      final middle = pages.first.blocks.last;
      expect(pages.first.blocks.first.hasParagraphTrailing, isTrue);
      expect(middle.text, text);
      expect(middle.isParagraphEnd, isTrue);
      expect(middle.hasParagraphTrailing, isFalse);
      expect(paginator.pageIndexForAnchor(pages, 'middle', text.length), 0);
      expect(pages.last.blocks.single.text, '下文。');
      expect(pages.last.blocks.single.hasParagraphTrailing, isTrue);
    }
  });

  test('anchor-first pagination does not visit preceding paragraphs', () {
    final List<String> visited = <String>[];
    final TextPaginator paginator = TextPaginator(
      onParagraphVisited: visited.add,
    );
    final List<TextParagraph> fullParagraphs = List<TextParagraph>.generate(
      10000,
      (int index) => TextParagraph(id: 'p$index', text: '前置或正文 $index'),
    );
    final TextChapterContent view = TextChapterContent(
      chapterId: 'chapter-1',
      title: '第一章',
      paragraphs: <TextParagraph>[
        TextParagraph(
          id: fullParagraphs[9000].id,
          text: List<String>.filled(100, '字').join(),
        ),
        fullParagraphs[9001],
      ],
    );
    final List<ReaderPage> pages = paginator.paginate(
      chapter: view,
      width: 300,
      height: 40,
      titleStyle: const TextStyle(fontSize: 22),
      bodyStyle: const TextStyle(fontSize: 16, height: 1.5),
      paragraphSpacing: 8,
      includeChapterTitle: false,
      maximumPages: 1,
      paragraphBaseOffset: 17,
    );
    expect(visited, <String>['p9000']);
    expect(pages.single.blocks.single.startOffset, 17);
    expect(pages.single.blocks.single.paragraphId, 'p9000');
  });
}

ReaderLayoutFingerprint _key({
  String chapterId = 'chapter-1',
  String? contentVersion = 'stable-v1',
  int sessionId = 1,
  Size viewport = const Size(360, 720),
  EdgeInsets safeArea = EdgeInsets.zero,
  double devicePixelRatio = 2,
  double textScale = 1,
  String fontVersion = 'font-v1',
  String layoutSettings = 'default',
  TextDirection textDirection = TextDirection.ltr,
  double paragraphCommentPlaceholder = 0,
  double chapterCommentPlaceholder = 0,
}) {
  return ReaderLayoutFingerprint(
    chapterId: chapterId,
    contentVersion: contentVersion,
    sessionId: sessionId,
    viewport: viewport,
    safeArea: safeArea,
    devicePixelRatio: devicePixelRatio,
    textScale: textScale,
    fontVersion: fontVersion,
    layoutSettings: layoutSettings,
    textDirection: textDirection,
    fontSize: 19,
    fontWeight: 400,
    letterSpacing: .2,
    lineHeight: 1.8,
    paragraphSpacing: 14,
    firstLineIndent: 2,
    horizontalPadding: 24,
    topPadding: 24,
    bottomPadding: 32,
    paragraphCommentPlaceholder: paragraphCommentPlaceholder,
    chapterCommentPlaceholder: chapterCommentPlaceholder,
  );
}
