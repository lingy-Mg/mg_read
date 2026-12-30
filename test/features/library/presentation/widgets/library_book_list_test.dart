import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/features/library/presentation/widgets/library_book_cover.dart';
import 'package:mg_read/features/library/presentation/widgets/library_book_list.dart';

void main() {
  testWidgets('keeps recent updates, shelf, and reading history on the shared row grid', (WidgetTester tester) async {
    final Map<String, LibraryBookListPresentation> presentations = <String, LibraryBookListPresentation>{
      'updates': LibraryBookListPresentation.recentUpdates,
      'shelf': LibraryBookListPresentation.shelf,
      'history': LibraryBookListPresentation.readingHistory,
    };

    for (final MapEntry<String, LibraryBookListPresentation> entry in presentations.entries) {
      await _setViewport(tester, const Size(390, 300));
      await tester.pumpWidget(_host(presentation: entry.value));
      await tester.pumpAndSettle();

      final Finder row = find.byType(LibraryBookListItem);
      final Finder cover = find.byType(LibraryBookCover);
      final Finder tag = find.byType(LibraryMetadataTag).first;
      final Rect rowRect = tester.getRect(row);
      final Rect coverRect = tester.getRect(cover);
      final Rect tagRect = tester.getRect(tag);

      expect(find.byType(LibraryBookList), findsOneWidget);
      expect(coverRect.width, AppSpacing.listCoverWidth);
      expect(coverRect.height, AppSpacing.listCoverHeight);
      expect(rowRect.height, closeTo(coverRect.height + AppSpacing.bookListVerticalPadding * 2, 0.1));
      expect((coverRect.bottom - tagRect.bottom).abs(), lessThanOrEqualTo(4));

      final Finder attentionIndicator = find.byWidgetPredicate((Widget widget) => widget is Semantics && widget.properties.label == '有更新');
      expect(attentionIndicator, entry.key == 'updates' ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('large text keeps the chapter clear of the title and tags on narrow shelves', (tester) async {
    await _setViewport(tester, const Size(320, 360));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_host(presentation: LibraryBookListPresentation.shelf));
    await tester.pumpAndSettle();

    final title = tester.getRect(find.text(_book.title).last);
    final chapter = tester.getRect(find.text(_book.subtitle!));
    final tag = tester.getRect(find.byType(LibraryMetadataTag).first);
    expect(title.bottom, lessThan(chapter.top));
    expect(chapter.bottom, lessThan(tag.top));
    expect(tag.bottom, lessThanOrEqualTo(tester.getRect(find.byType(LibraryBookListItem)).bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('supports explicit compact-row visibility customization', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 300));
    await tester.pumpWidget(
      _host(
        presentation: const LibraryBookListPresentation(showActivityLabel: false, showOverflowAction: false, showAttentionIndicator: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('上次阅读 · 1小时前'), findsNothing);
    expect(find.byTooltip('书籍更多操作'), findsNothing);
    expect(find.byWidgetPredicate((Widget widget) => widget is Semantics && widget.properties.label == '有更新'), findsOneWidget);
  });

  testWidgets('shows 99+ with the exact unread count and keeps the badge below the menu', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 300));
    final book = LibraryBookListItemViewData(
      id: 'unread-badge-book',
      title: '未读测试书',
      coverVariant: LibraryCoverVariant.dusk,
      status: LibraryBookStatus.local,
      unreadChapterCount: 128,
    );
    await tester.pumpWidget(_host(presentation: LibraryBookListPresentation.shelf, book: book));
    await tester.pumpAndSettle();

    final Finder badgeSemantics = find.byWidgetPredicate((Widget widget) => widget is Semantics && widget.properties.label == '未读128章');
    final Finder badge = find.descendant(of: badgeSemantics, matching: find.byType(DecoratedBox));
    final BoxDecoration decoration = tester.widget<DecoratedBox>(badge).decoration as BoxDecoration;

    expect(tester.getSize(badge).height, 20);
    expect(decoration.borderRadius, AppRadii.pill);
    expect(decoration.border!.top.width, 0.5);
    expect(find.text('99+'), findsOneWidget);
    expect(find.byTooltip('未读128章'), findsOneWidget);
    expect(tester.getRect(badge).overlaps(tester.getRect(find.byType(IconButton))), isFalse);
  });

  testWidgets('labels every content type and uses manga units on a narrow shelf', (WidgetTester tester) async {
    await _setViewport(tester, const Size(320, 300));
    for (final kind in ContentKind.values) {
      final book = LibraryBookListItemViewData(
        id: 'type-${kind.code}',
        title: '类型测试',
        contentKind: kind,
        coverVariant: LibraryCoverVariant.dusk,
        status: LibraryBookStatus.ongoing,
        unreadChapterCount: kind == ContentKind.manga ? 3 : 0,
      );
      await tester.pumpWidget(_host(presentation: LibraryBookListPresentation.shelf, book: book));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(LibraryMetadataTag), matching: find.text(book.contentKindLabel)), findsOneWidget);
      if (kind == ContentKind.manga) expect(find.byTooltip('未读3话'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('forwards book and overflow intents with the original item', (WidgetTester tester) async {
    LibraryBookListItemViewData? opened;
    LibraryBookListItemViewData? openedMore;
    await _setViewport(tester, const Size(390, 300));
    await tester.pumpWidget(
      _host(
        presentation: LibraryBookListPresentation.shelf,
        onOpenBook: (LibraryBookListItemViewData item) {
          opened = item;
        },
        onBookMore: (LibraryBookListItemViewData item) {
          openedMore = item;
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('测试书籍').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('书籍更多操作'));
    await tester.pumpAndSettle();

    expect(opened, same(_book));
    expect(openedMore, same(_book));
  });
}

final LibraryBookListItemViewData _book = LibraryBookListItemViewData(
  id: 'shared-book-list-test',
  title: '测试书籍',
  subtitle: '第1268章 测试章节',
  activityLabel: '上次阅读 · 1小时前',
  coverVariant: LibraryCoverVariant.dusk,
  status: LibraryBookStatus.ongoing,
  hasAttentionIndicator: true,
  tags: const <LibraryMetadataTagViewData>[LibraryMetadataTagViewData(label: '测试数据源', tone: LibraryMetadataTone.accent)],
);

Widget _host({
  required LibraryBookListPresentation presentation,
  LibraryBookListItemViewData? book,
  ValueChanged<LibraryBookListItemViewData>? onOpenBook,
  ValueChanged<LibraryBookListItemViewData>? onBookMore,
}) {
  return ProviderScope(
    child: MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compactPagePadding),
          child: LibraryBookList(
            books: <LibraryBookListItemViewData>[book ?? _book],
            presentation: presentation,
            onOpenBook: onOpenBook ?? (_) {},
            onBookMore: onBookMore ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pump();
}
