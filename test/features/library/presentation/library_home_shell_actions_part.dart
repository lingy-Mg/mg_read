/// Library home shell privacy, navigation, and first-run actions.
part of 'library_home_shell_test.dart';

void _registerLibraryHomeShellActions() {
  testWidgets('offers privacy actions from book swipe actions and home overflow menu', (WidgetTester tester) async {
    LibraryBookListItemViewData? privateBook;
    var privateShelfOpenCount = 0;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onSetBookPrivate: (book) async {
            privateBook = book;
          },
          onPrivacyLibraryRequested: () {
            privateShelfOpenCount++;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.drag(find.byType(LibraryBookListItem).first, const Offset(-220, 0));
    await settleWidgetImages(tester);
    expect(find.text('隐私'), findsOneWidget);
    await tester.tap(find.text('隐私'));
    await settleWidgetImages(tester);
    expect(privateBook?.id, 'fixture-lord-of-mysteries');
    expect(find.textContaining('设为隐私书籍'), findsOneWidget);
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).behavior, SnackBarBehavior.floating);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    expect(find.text('隐私书架'), findsOneWidget);
    await tester.tap(find.text('隐私书架'));
    await settleWidgetImages(tester);
    expect(privateShelfOpenCount, 1);
  });

  testWidgets('long pressing the home destination reveals privacy mode before opening it', (WidgetTester tester) async {
    var privateShelfOpenCount = 0;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onPrivacyLibraryRequested: () {
            privateShelfOpenCount++;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.longPress(find.byKey(const Key('app-nav-home')));
    await tester.pump();

    expect(find.byKey(const Key('private-library-reveal')), findsOneWidget);
    expect(find.bySemanticsLabel('正在进入隐私模式'), findsOneWidget);
    expect(privateShelfOpenCount, 0);

    await tester.pump(const Duration(milliseconds: 260));
    expect(privateShelfOpenCount, 0);

    await tester.pump(const Duration(milliseconds: 300));
    expect(privateShelfOpenCount, 1);
    expect(find.byKey(const Key('private-library-reveal')), findsOneWidget);

    await tester.pump(AppMotion.destinationTransition);
    await tester.pump();
    expect(find.byKey(const Key('private-library-reveal')), findsNothing);
  });

  testWidgets('reduced motion opens privacy mode immediately on home long press', (WidgetTester tester) async {
    var privateShelfOpenCount = 0;
    await tester.pumpWidget(
      _host(disableAnimations: true, callbacks: LibraryHomeCallbacks(onPrivacyLibraryRequested: () => privateShelfOpenCount++)),
    );
    await settleWidgetImages(tester);

    await tester.longPress(find.byKey(const Key('app-nav-home')));
    await tester.pump();

    expect(privateShelfOpenCount, 1);
    expect(find.byKey(const Key('private-library-reveal')), findsNothing);
  });

  testWidgets('privacy reveal blocks taps until Back or Escape cancels it, then allows another attempt', (tester) async {
    await _setViewport(tester, const Size(390, 844));
    var opened = 0;
    var navigations = 0;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(onPrivacyLibraryRequested: () => opened++, onNavigationSelected: (_) => navigations++),
      ),
    );
    await settleWidgetImages(tester);
    final home = find.byKey(const Key('app-nav-home'));
    final discovery = tester.getCenter(find.byKey(const Key('app-nav-discover')));
    for (final keyboard in [false, true]) {
      await tester.longPress(home);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.tapAt(discovery);
      expect(navigations, 0);
      if (keyboard) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      } else {
        await tester.binding.handlePopRoute();
      }
      await settleWidgetImages(tester);
      expect(find.byKey(const Key('private-library-reveal')), findsNothing, reason: keyboard ? 'Escape' : 'Back');
      expect(opened, 0);
    }
    await tester.tapAt(discovery);
    expect(navigations, 1);
    await tester.longPress(home);
    await settleWidgetImages(tester);
    await tester.pump(AppMotion.destinationTransition);
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('all five shelf shortcuts fit the row and a reverse swipe closes them without launching a book', (tester) async {
    await _setViewport(tester, const Size(390, 844));
    var details = 0;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onBookDetail: (_) => details++,
          onRefreshBook: (_) async {},
          onSetBookPrivate: (_) async {},
          onToggleBookCoverBlur: (_) async {},
          onDeleteBook: (_) async {},
        ),
      ),
    );
    await settleWidgetImages(tester);
    final row = find.byType(LibraryBookListItem).first;
    final bounds = tester.getRect(row);
    await tester.drag(row, const Offset(-240, 0));
    await settleWidgetImages(tester);
    Finder action(String id) => find.byKey(ValueKey('library-book-swipe-action-$id'));
    for (final id in ['detail', 'refresh', 'set-private', 'toggle-cover-blur', 'delete']) {
      final rect = tester.getRect(action(id));
      expect(rect.left, greaterThanOrEqualTo(bounds.left));
      expect(rect.right, lessThanOrEqualTo(bounds.right + .1));
      expect(rect.width, greaterThanOrEqualTo(AppSpacing.minimumTouchTarget));
      expect(action(id).hitTestable(), findsOneWidget);
    }
    await tester.drag(action('detail'), const Offset(240, 0));
    await settleWidgetImages(tester);
    expect(action('detail'), findsNothing);
    expect(details, 0);
    await tester.drag(row, const Offset(-240, 0));
    await settleWidgetImages(tester);
    await tester.tap(action('detail'));
    await settleWidgetImages(tester);
    expect(details, 1);
  });

  testWidgets('continue reading and bottom navigation invoke replaceable callbacks', (WidgetTester tester) async {
    int continueReadingCount = 0;
    AppNavigationDestination? selectedDestination;

    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onContinueReading: () {
            continueReadingCount += 1;
          },
          onNavigationSelected: (AppNavigationDestination destination) {
            selectedDestination = destination;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.byKey(const Key('continue-reading-cta')));
    expect(continueReadingCount, 1);

    await tester.tap(find.byKey(const Key('app-nav-discover')));
    await settleWidgetImages(tester);
    expect(selectedDestination, AppNavigationDestination.discover);
  });

  testWidgets('keeps the theme toggle and opens local import from the bottom menu', (WidgetTester tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    var importCount = 0;
    await _setViewport(tester, const Size(390, 900));
    await tester.pumpWidget(
      _host(
        onToggleTheme: () {},
        callbacks: LibraryHomeCallbacks(onImportLocal: () => importCount++),
      ),
    );
    await settleWidgetImages(tester);

    expect(find.byTooltip('搜索书籍'), findsNothing);
    expect(find.byTooltip('更多操作'), findsOneWidget);
    expect(find.byKey(const Key('theme-mode-toggle')), findsOneWidget);
    expect(find.byTooltip('导入本地书籍'), findsNothing);
    expect(find.text('导入本地书籍'), findsNothing);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    expect(tester.getRect(find.byType(BottomSheet)).bottom, 900);
    expect(find.bySemanticsLabel('导入本地书籍'), findsOneWidget);
    await tester.tap(find.text('本地导入'));
    await settleWidgetImages(tester);
    expect(importCount, 1);
    expect(find.byType(BottomSheet), findsNothing);
    semantics.dispose();
  });

  testWidgets('renders the first-run welcome guide without preview data', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: LibraryHomeShell(
          data: LibraryHomeViewData.empty(),
          isRefreshing: false,
          onRefresh: () async {},
          callbacks: const LibraryHomeCallbacks(),
        ),
      ),
    );
    await settleWidgetImages(tester);

    expect(find.text('开始你的阅读旅程'), findsNothing);
    expect(find.text('当前还没有阅读记录'), findsNothing);
    expect(find.text('添加你的\n第一本书'), findsOneWidget);
    expect(find.text('发现好书'), findsOneWidget);
    expect(find.text('管理数据源'), findsOneWidget);
    expect(find.byKey(const Key('first-run-import-cta')), findsNothing);
    expect(find.textContaining('界面预览'), findsNothing);
    expect(find.byKey(const Key('library-first-run-welcome')), findsOneWidget);
    expect(find.byKey(const Key('library-status-filter-bar')), findsNothing);

    await tester.tap(find.text('书架'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('first-run-discover-cta')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('first-run-manage-sources')).hitTestable(), findsOneWidget);
  });

  testWidgets('keeps the empty home heading and actions on the same row below the safe area', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 900));
    await tester.pumpWidget(_host(data: LibraryHomeViewData.empty(), topInset: 24));
    await settleWidgetImages(tester);

    final Finder topBar = find.byType(LibraryHomeTopBar);
    final Rect title = tester.getRect(find.descendant(of: topBar, matching: find.text('首页')));
    final Rect more = tester.getRect(find.byKey(const Key('library-top-overflow-trigger')));
    final Rect sections = tester.getRect(find.byKey(const Key('library-list-heading-row')));
    expect(title.center.dy, closeTo(more.center.dy, 0.1));
    expect(more.top, greaterThanOrEqualTo(24));
    expect(sections.top - tester.getRect(topBar).bottom, AppSpacing.compact);
  });
}
