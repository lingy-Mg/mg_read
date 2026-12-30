import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:novel_reader_ui/src/ui/comments/reader_comment_widgets.dart';
import 'package:novel_reader_ui/src/ui/reader_theme.dart';

void main() {
  testWidgets(
    'short comment panel keeps retry, sorting and enlarged text accessible',
    (tester) async {
      tester.view
        ..physicalSize = const Size(568, 280)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final feed = _Feed();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderCommentsSheet(
              feed: feed,
              target: ReaderCommentTarget.book('book'),
              title: '书籍评论',
              palette: ReaderPalette.fromPreset(ReaderThemePreset.day),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final retry = find.text('重新加载');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      final content = find.text(_Feed.message);
      expect(MediaQuery.textScalerOf(tester.element(content)).scale(14), 28);
      await tester.tap(find.text('最新'));
      await tester.pumpAndSettle();
      expect(feed.order, ReaderCommentSort.newest);
      expect(content, findsOneWidget);
    },
  );
}

class _Feed implements ReaderCommentFeed {
  static const message = '这一段描写很好，像是能听到远处的风声。';
  ReaderCommentSort? order;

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
    final first = order == null;
    order = sort;
    if (first) throw StateError('offline');
    return ReaderCommentPage(
      items: [
        ReaderComment(
          id: 'one',
          target: target,
          authorName: '山谷里的小灯塔',
          content: message,
          createdAt: DateTime(2025, 10, 23),
          likeCount: 365,
        ),
      ],
      total: 1,
      hasMore: false,
    );
  }
}
