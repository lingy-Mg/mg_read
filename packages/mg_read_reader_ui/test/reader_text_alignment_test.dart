import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:novel_reader_ui/src/ui/reader_theme.dart';

const _passage =
    '晚上8点17分，开往南方的K217次列车缓缓驶入小站。隔着车窗，我看见站台上有个姑娘，举着一把和十年前一模一样的蓝伞。等我提着行李下了车，她指了指身后的钟，笑着说：“这回你早到了3分钟。”';

Future<void> _loadFont() => (FontLoader(
  readerPackageFontFamily,
)..addFont(rootBundle.load('assets/fonts/MiSansVF.ttf'))).load();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFont);

  group('pagination geometry', () {
    testWidgets(
      'switching system spacing reflows a mounted reader and its cached layout',
      (tester) async {
        final book = _Book(_passage * 6, const TextReaderPreferences());
        final controller = TextReaderController();
        await tester.binding.setSurfaceSize(const Size(390, 450));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final reader = TextReaderView(
          bookId: 'system-spacing',
          dataSource: book,
          stateStore: book,
          controller: controller,
        );
        Future<String> show(double? spacing) async {
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(390, 450),
                  letterSpacingOverride: spacing,
                ),
                child: reader,
              ),
            ),
          );
          await tester.pumpAndSettle();
          final body = _paragraph(tester, '晚上');
          expect(
            body.localToGlobal(Offset.zero).dy + body.size.height,
            lessThanOrEqualTo(418),
          );
          return _plainText(body);
        }

        final original = await show(null);
        expect((await show(3)).length, lessThan(original.length));
        expect(await show(null), original);
      },
    );

    for (final sample in [
      (height: 152.0, scale: 1.0),
      (height: 168.0, scale: 1.3),
    ]) {
      testWidgets(
        'omit the comment instead of pushing a full stop to another page at ${sample.scale}x',
        (tester) async {
          const text = '他轻轻地推开门。';
          await _open(
            tester,
            const _Book(
              text,
              TextReaderPreferences(showChapterComments: false),
            ),
            TextReaderController(),
            height: sample.height,
            scale: sample.scale,
            feed: _Comments(),
          );
          final body = _paragraph(tester, '他轻轻');
          expect(_plainText(body), text);
          expect(_lastCharacter(body), isNotEmpty);
          expect(_lines(body).last.right, lessThan(body.size.width));
          expect(find.textContaining('1/1'), findsOneWidget);
          expect(_paragraphComment(), findsNothing);
        },
      );
    }

    testWidgets('a hidden paragraph comment returns when the page grows', (
      tester,
    ) async {
      const book = _Book(
        '他轻轻地推开门。',
        TextReaderPreferences(showChapterComments: false),
      );
      final controller = TextReaderController();
      final feed = _Comments();
      await _open(tester, book, controller, height: 152, feed: feed);
      expect(_paragraphComment(), findsNothing);
      await _open(tester, book, controller, height: 220, feed: feed);
      final comment = _paragraphComment().hitTestable();
      expect(comment, findsOneWidget);
      await tester.tap(comment);
      await tester.pumpAndSettle();
      expect(
        feed.opened,
        const ReaderCommentTarget.paragraph('alignment', 'c1', 'p1'),
      );
    });

    testWidgets('scaled inline comments reserve space on horizontal pages', (
      tester,
    ) async {
      final controller = TextReaderController();
      await _open(
        tester,
        const _Book('段评已放大', TextReaderPreferences(showChapterComments: false)),
        controller,
        height: 168,
        scale: 1.3,
        feed: _Comments(),
      );
      final first = _paragraph(tester, '段评已');
      expect(
        first.localToGlobal(Offset.zero).dy + first.size.height,
        lessThanOrEqualTo(136),
      );
      expect(_plainText(first), '段评已放');
      unawaited(controller.nextPage());
      await tester.pumpAndSettle();
      expect(_paragraphComment().hitTestable(), findsOneWidget);
    });

    for (final config in [
      (
        name: 'horizontal safe area',
        width: 720.0,
        height: 320.0,
        inset: 44.0,
        spacing: null,
      ),
      (
        name: 'system letter spacing',
        width: 390.0,
        height: 450.0,
        inset: 0.0,
        spacing: 3.0,
      ),
    ]) {
      testWidgets('fits the ${config.name} without losing text', (
        tester,
      ) async {
        final text = _passage * 6;
        final controller = TextReaderController();
        await _open(
          tester,
          _Book(text, const TextReaderPreferences()),
          controller,
          width: config.width,
          height: config.height,
          inset: config.inset,
          spacing: config.spacing,
        );
        final first = _paragraph(tester, '晚上');
        final read = _plainText(first);
        expect(first.size.width, config.width - 2 * config.inset - 48);
        expect(
          first.localToGlobal(Offset.zero).dy + first.size.height,
          lessThanOrEqualTo(config.height - 32),
        );
        expect(_lines(first).last.right, closeTo(first.size.width, 2));
        expect(_lastCharacter(first), isNotEmpty);
        unawaited(controller.nextPage());
        await tester.pumpAndSettle();
        expect(controller.snapshot.progress?.characterOffset, read.length);
        final second = _paragraph(
          tester,
          text.substring(read.length, read.length + 8),
        );
        expect(text, startsWith(read + _plainText(second)));
      });
    }

    testWidgets('fractional line heights fit the actual paragraph box', (
      tester,
    ) async {
      final text = '首行${'正文' * 139}';
      await _open(
        tester,
        _Book(
          text,
          const TextReaderPreferences(
            lineHeight: 1.5,
            firstLineIndent: 0,
            letterSpacing: 0,
          ),
        ),
        TextReaderController(),
        height: 390,
      );
      final first = _paragraph(tester, '首行');
      expect(
        first.localToGlobal(Offset.zero).dy + first.size.height,
        lessThanOrEqualTo(358),
      );
      expect(_lastCharacter(first), isNotEmpty);
    });

    testWidgets('scaled inline comments fit vertical rows', (tester) async {
      await _open(
        tester,
        const _Book(
          '他轻轻地推开门。',
          TextReaderPreferences(
            navigationMode: ReaderNavigationMode.verticalScroll,
          ),
        ),
        TextReaderController(),
        height: 375,
        scale: 1.3,
        feed: _Comments(),
      );
      final paragraph = _paragraph(tester, '他轻轻');
      final comment = _paragraphComment();
      final bounds = tester.getRect(comment);
      expect(bounds.height, closeTo(48 * 1.3, .5));
      expect(
        bounds.bottom,
        lessThanOrEqualTo(
          paragraph.localToGlobal(Offset.zero).dy + paragraph.size.height + 1,
        ),
      );
    });

    testWidgets(
      'a long chapter title starts on page one and is readable in full',
      (tester) async {
        final title = '一段很长很长的章节标题，可能出现在导入的书中和网络小说里。' * 3;
        final book = _Book(
          _passage,
          const TextReaderPreferences(),
          title: title,
        );
        final controller = TextReaderController();
        await _open(tester, book, controller, height: 200);
        final seen = StringBuffer();
        var hasBody = false;
        for (var page = 0; page < 6; page++) {
          for (final body in tester.renderObjectList<RenderParagraph>(
            find.byType(RichText),
          )) {
            final rect = body.localToGlobal(Offset.zero) & body.size;
            if (!rect.overlaps(const Rect.fromLTWH(.5, 0, 389, 200))) continue;
            final value = _plainText(body);
            if (value.startsWith('晚上')) hasBody = true;
            if (value.isNotEmpty &&
                title.contains(value) &&
                body.maxLines == null) {
              expect(rect.bottom, lessThanOrEqualTo(168));
              seen.write(value);
            }
          }
          if (hasBody) break;
          unawaited(controller.nextPage());
          await tester.pumpAndSettle();
        }
        expect(seen.toString(), title);
        expect(hasBody, isTrue);
        expect(controller.snapshot.progress?.chapterFraction, greaterThan(0));
        unawaited(controller.previousPage());
        await tester.pumpAndSettle();
        expect(controller.snapshot.progress?.chapterFraction, 0);
        expect(controller.snapshot.progress?.paragraphId, 'p1');
        expect(controller.snapshot.progress?.characterOffset, 0);
      },
    );

    testWidgets(
      'opening at the start of page two keeps the saved page visible',
      (tester) async {
        const progress = ReaderProgress(
          chapterId: 'c1',
          paragraphId: 'p1',
          characterOffset: 52,
        );
        await _open(
          tester,
          const _Book(_passage, TextReaderPreferences(), progress: progress),
          TextReaderController(),
        );
        final body = _paragraph(tester, _passage.substring(52));
        expect(body.localToGlobal(Offset.zero).dx, closeTo(24, .1));
        expect(_plainText(body), startsWith('模一样'));
      },
    );
  });

  testWidgets(
    'justifies the last visible line and resumes with exactly the unseen text',
    (tester) async {
      final controller = TextReaderController();
      await _open(
        tester,
        const _Book(_passage, TextReaderPreferences()),
        controller,
      );
      final first = _paragraph(tester, '晚上');
      final firstText = _plainText(first);
      final firstLines = _lines(first);
      expect(firstLines.length, greaterThan(1));
      expect(firstText.length, lessThan(_passage.length));
      expect(firstLines.first.left, closeTo(38.4, .5));
      for (final line in firstLines) {
        expect(line.right, closeTo(first.size.width, .5));
      }
      expect(_lastCharacter(first), isNotEmpty);
      final pageLabel = tester
          .getSemantics(
            find.bySemanticsLabel(RegExp(RegExp.escape(firstText))).first,
          )
          .label;
      expect(pageLabel, contains(firstText));
      expect(pageLabel, isNot(contains(_passage.substring(firstText.length))));
      expect(pageLabel, isNot(contains('\ufffc')));

      unawaited(controller.nextPage());
      await tester.pumpAndSettle();
      final remaining = _passage.substring(firstText.length);
      final second = _paragraph(tester, remaining);
      expect(firstText + _plainText(second), _passage);
      expect(_lines(second).first.left, closeTo(0, .5));
      expect(_lines(second).first.right, closeTo(second.size.width, .5));
      expect(_lines(second).last.right, lessThan(second.size.width - 10));
      expect(_lastCharacter(second), isNotEmpty);
      expect(controller.snapshot.progress?.characterOffset, firstText.length);
    },
  );

  testWidgets(
    'vertical reading keeps the indent, hard break and final line natural',
    (tester) async {
      await _open(
        tester,
        const _Book(
          '短句\n$_passage',
          TextReaderPreferences(
            navigationMode: ReaderNavigationMode.verticalScroll,
          ),
        ),
        TextReaderController(),
      );
      final body = _paragraph(tester, '短句');
      final lines = _lines(body);
      expect(lines.first.right, lessThan(body.size.width / 2));
      expect(lines[1].right, closeTo(body.size.width, .5));
      expect(lines.last.right, lessThan(body.size.width - 10));
      expect(_plainText(body), '短句\n$_passage');
    },
  );

  testWidgets('a manual break at the bottom of a page is not stretched', (
    tester,
  ) async {
    // Leave less than a character of space, so the sparse-line fallback
    // cannot mask an incorrect soft page break.
    const line = '清晨的山路上依然弥漫着白色浓雾';
    await _open(
      tester,
      const _Book('$line\n$_passage', TextReaderPreferences()),
      TextReaderController(),
      height: 154,
    );
    final first = _paragraph(tester, line);
    expect(_plainText(first), line);
    expect(_lines(first).single.right, closeTo((line.length + 2) * 19.2, .5));
  });

  testWidgets('a long unbroken word does not stretch a two-character line', (
    tester,
  ) async {
    const text = '前往Antidisestablishmentarianism酒店，与朋友共进早餐，顺便看一看附近的建筑和海景。';
    await _open(
      tester,
      const _Book(text, TextReaderPreferences()),
      TextReaderController(),
      height: 320,
    );
    final body = _paragraph(tester, '前往');
    final lines = _lines(body);
    expect(lines.first.right, lessThan(body.size.width / 2));
    expect(lines[1].right, closeTo(body.size.width, .5));
    expect(_plainText(body), text);
  });

  testWidgets(
    'scaled text keeps one indent and justifies two successive page cuts',
    (tester) async {
      final controller = TextReaderController();
      const preferences = TextReaderPreferences(
        fontSize: 26.5,
        letterSpacing: .8,
        firstLineIndent: 1,
      );
      final passage = _passage * 3;
      await _open(
        tester,
        _Book(passage, preferences),
        controller,
        height: 355,
        scale: 1.3,
      );
      final first = _paragraph(tester, '晚上');
      final read = _plainText(first);
      expect(_lines(first).first.left, closeTo(26.5 * 1.3 + .8, 1));
      expect(_lines(first).last.right, closeTo(first.size.width, .5));
      unawaited(controller.nextPage());
      await tester.pumpAndSettle();
      final next = _paragraph(
        tester,
        passage.substring(read.length, read.length + 6),
      );
      expect(_lines(next).first.left, closeTo(0, .5));
      expect(_lines(next).last.right, closeTo(next.size.width, .5));
      expect(_lastCharacter(next), isNotEmpty);
      expect(passage, startsWith(read + _plainText(next)));
    },
  );

  testWidgets('a paragraph comment stays tappable on the true final page', (
    tester,
  ) async {
    final controller = TextReaderController();
    final feed = _Comments();
    await _open(
      tester,
      const _Book(_passage, TextReaderPreferences(showChapterComments: false)),
      controller,
      feed: feed,
    );
    final comment = _paragraphComment().hitTestable();
    expect(comment, findsNothing);
    unawaited(controller.nextPage());
    await tester.pumpAndSettle();
    expect(comment, findsOneWidget);
    await tester.tap(comment);
    await tester.pumpAndSettle();
    expect(
      feed.opened,
      const ReaderCommentTarget.paragraph('alignment', 'c1', 'p1'),
    );
  });
}

Finder _paragraphComment() => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == '段落评论，0条评论',
);

Future<void> _open(
  WidgetTester tester,
  _Book book,
  TextReaderController controller, {
  double height = 230,
  double width = 390,
  double inset = 0,
  double? spacing,
  double scale = 1,
  ReaderCommentFeed? feed,
}) async {
  await tester.binding.setSurfaceSize(Size(width, height));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, height),
          padding: EdgeInsets.symmetric(horizontal: inset),
          viewPadding: EdgeInsets.symmetric(horizontal: inset),
          letterSpacingOverride: spacing,
          textScaler: TextScaler.linear(scale),
        ),
        child: TextReaderView(
          bookId: 'alignment',
          dataSource: book,
          stateStore: book,
          controller: controller,
          extensions: ReaderExtensions(commentFeed: feed),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

RenderParagraph _paragraph(WidgetTester tester, String prefix) =>
    tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text
                .toPlainText(includePlaceholders: false)
                .startsWith(prefix),
      ),
    );

String _plainText(RenderParagraph paragraph) =>
    paragraph.text.toPlainText(includePlaceholders: false);

TextSelection _bodyRange(RenderParagraph paragraph) {
  final actual = paragraph.text.toPlainText(includeSemanticsLabels: false);
  final glyph = RegExp('[^\ufffc]');
  return TextSelection(
    baseOffset: actual.indexOf(glyph),
    extentOffset: actual.lastIndexOf(glyph) + 1,
  );
}

List<TextBox> _lines(RenderParagraph paragraph) =>
    paragraph.getBoxesForSelection(_bodyRange(paragraph));

List<TextBox> _lastCharacter(RenderParagraph paragraph) {
  final end = _bodyRange(paragraph).end;
  return paragraph.getBoxesForSelection(
    TextSelection(baseOffset: end - 1, extentOffset: end),
  );
}

final class _Comments implements ReaderCommentFeed {
  ReaderCommentTarget? opened;

  @override
  Future<Map<ReaderCommentTarget, ReaderCommentSummary>> loadSummaries(
    List<ReaderCommentTarget> targets, {
    int previewLimit = 3,
  }) async => const {};

  @override
  Future<ReaderCommentPage> loadComments(
    ReaderCommentTarget target, {
    ReaderCommentSort sort = ReaderCommentSort.hot,
    String? cursor,
    int pageSize = 20,
  }) async {
    opened = target;
    return ReaderCommentPage(items: const [], total: 0, hasMore: false);
  }
}

final class _Book implements TextReaderDataSource, TextReaderStateStore {
  const _Book(this.text, this.preferences, {this.title = '小站', this.progress});

  final String text;
  final String title;
  final ReaderProgress? progress;
  final TextReaderPreferences preferences;
  static const _chapter = ReaderChapterInfo(id: 'c1', index: 0, title: '小站');

  @override
  Future<ReaderBookInfo> loadBookInfo(String bookId) async =>
      ReaderBookInfo(id: bookId, title: '夜车');

  @override
  Future<ChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 100,
  }) async =>
      ChapterCatalogPage(items: const [_chapter], total: 1, hasMore: false);

  @override
  Future<ReaderChapterInfo> loadChapterAtIndex(
    String bookId,
    int index,
  ) async => _chapter;

  @override
  Future<TextChapterContent> loadChapterContent(
    String bookId,
    String chapterId,
  ) async => TextChapterContent(
    chapterId: chapterId,
    title: title,
    paragraphs: [TextParagraph(id: 'p1', text: text)],
  );

  @override
  Future<TextReaderPreferences> loadPreferences() async => preferences;

  @override
  Future<List<ReaderBookmark>> loadBookmarks(String bookId) async => const [];

  @override
  Future<ReaderProgress?> loadProgress(String bookId) async => progress;

  @override
  Future<void> addBookmark(ReaderBookmark bookmark) async {}

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}

  @override
  Future<void> savePreferences(TextReaderPreferences preferences) async {}

  @override
  Future<void> saveProgress(String bookId, ReaderProgress progress) async {}
}
