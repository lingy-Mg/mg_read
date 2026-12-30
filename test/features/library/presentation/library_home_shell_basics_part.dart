/// Library home shell structure, shelf modes, and refresh behavior.
part of 'library_home_shell_test.dart';

void _registerLibraryHomeShellBasics() {
  testWidgets('extends the home artwork behind the system inset while keeping the header below it', (WidgetTester tester) async {
    await tester.pumpWidget(_host(topInset: 24));
    await settleWidgetImages(tester);

    expect(tester.getRect(find.byKey(const Key('library-home-top-backdrop'))).top, 0);
    final Rect topBar = tester.getRect(find.byType(LibraryHomeTopBar));
    final Rect cover = tester.getRect(find.byKey(const Key('continue-reading-flat-cover')));
    expect(topBar.top, 16);
    expect(cover.top, topBar.top + 8);
  });

  testWidgets('renders the home hierarchy with progress and book semantics', (WidgetTester tester) async {
    await tester.pumpWidget(_host());
    await settleWidgetImages(tester);

    expect(find.descendant(of: find.byType(LibraryHomeTopBar), matching: find.text('首页')), findsNothing);
    expect(find.textContaining('界面预览'), findsNothing);
    expect(find.byKey(const Key('continue-reading-cta')), findsOneWidget);
    expect(find.text('诡秘之主'), findsAtLeastNWidgets(2));
    expect(find.text('最近阅读'), findsOneWidget);
    expect(find.text('管理我的数据源'), findsNothing);
    expect(find.byType(AppBottomNavigation), findsOneWidget);
    expect(find.byWidgetPredicate((Widget widget) => widget is Semantics && widget.properties.label == '阅读进度 72%'), findsOneWidget);
    expect(
      find.byWidgetPredicate((Widget widget) => widget is Semantics && widget.properties.label == '诡秘之主，小说，第1268章 不可名状的低语，1小时前，有更新'),
      findsOneWidget,
    );
    expect(tester.widget<Scaffold>(find.byType(Scaffold)).extendBody, isTrue);
  });

  testWidgets('uses the current cover behind the complete top area', (WidgetTester tester) async {
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(_host());
    await settleWidgetImages(tester);

    final Rect backdrop = tester.getRect(find.byKey(const Key('library-home-top-backdrop')));
    final Rect topBar = tester.getRect(find.byType(LibraryHomeTopBar));
    final Rect readingSurface = tester.getRect(find.byKey(const Key('continue-reading-surface')));

    expect(find.byKey(const Key('library-home-top-backdrop-cover')), findsOneWidget);
    expect(find.byKey(const Key('library-home-top-bottom-fade')), findsOneWidget);
    expect(find.byKey(const Key('library-home-reading-readability-scrim')), findsOneWidget);
    expect(tester.widget<ColoredBox>(find.byKey(const Key('library-home-top-backdrop'))), isA<ColoredBox>());
    final LibraryBookCover backdropCover = tester.widget<LibraryBookCover>(find.byKey(const Key('library-home-top-backdrop-cover')));
    expect(backdropCover.alignment, Alignment.center);
    expect(backdropCover.fit, BoxFit.cover);
    expect(backdropCover.showLetterboxBackground, isFalse);
    expect(backdropCover.isBlurred, isFalse);
    expect(backdropCover.clipToBounds, isFalse);
    expect(backdrop.left, 0);
    expect(backdrop.right, 390);
    final visibleTopBar = topBar.intersect(const Rect.fromLTWH(0, 0, 390, 844));
    expect(backdrop.intersect(topBar), visibleTopBar);
    expect(backdrop.contains(topBar.bottomRight), isTrue);
    expect(backdrop.contains(readingSurface.topLeft), isTrue);
    expect(backdrop.bottom, greaterThanOrEqualTo(readingSurface.bottom));
    expect(backdrop.right, greaterThanOrEqualTo(readingSurface.right));
  });

  testWidgets('shows preparation only on the selected shelf entry', (WidgetTester tester) async {
    await tester.pumpWidget(_host(preparingBookId: 'fixture-heavenly-path'));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final preparingRow = find.byWidgetPredicate(
      (Widget widget) => widget is LibraryBookListItem && widget.data.id == 'fixture-heavenly-path' && widget.isPreparing,
    );
    expect(preparingRow, findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is LibraryBookListItem && widget.data.id != 'fixture-heavenly-path' && widget.isPreparing,
      ),
      findsNothing,
    );
  });

  testWidgets('opens the book-detail intent from a long press', (WidgetTester tester) async {
    LibraryBookListItemViewData? selectedBook;
    await tester.pumpWidget(_host(callbacks: LibraryHomeCallbacks(onBookLongPress: (book) => selectedBook = book)));
    await settleWidgetImages(tester);

    await tester.longPress(find.byType(LibraryBookListItem).first);

    expect(selectedBook?.id, 'fixture-lord-of-mysteries');
  });

  testWidgets('empty results can reset the filter without leaving the shelf', (tester) async {
    await _setViewport(tester, const Size(390, 704));
    await tester.pumpWidget(_host(data: _largeLibraryHomeData(3)));
    await settleWidgetImages(tester);
    await tester.tap(find.text('书架'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('library-filter-completed')));
    await tester.pumpAndSettle();
    expect(find.text('没有符合当前筛选条件的书籍'), findsOneWidget);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('性能测试书 0'), findsWidgets);
    expect(find.byTooltip('书籍更多操作'), findsWidgets);
  });

  testWidgets('history and source management work without a local import or TV entry', (WidgetTester tester) async {
    final opened = <String>[];
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(onReadingHistory: () => opened.add('history'), onManageSources: () => opened.add('sources')),
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    expect(find.text('本地导入'), findsNothing);
    expect(find.text('切换到 TV 模式'), findsNothing);
    await tester.tap(find.text('阅读记录'));
    await settleWidgetImages(tester);
    expect(find.byType(BottomSheet), findsNothing);
    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    await tester.tap(find.text('管理数据源'));
    await settleWidgetImages(tester);
    expect(opened, ['history', 'sources']);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('switches between list and card modes from the top menu', (WidgetTester tester) async {
    final semantics = tester.ensureSemantics();
    final List<LibraryHomeLayoutMode> savedModes = <LibraryHomeLayoutMode>[];
    await tester.pumpWidget(
      _host(
        onLayoutModeChanged: (LibraryHomeLayoutMode mode) async {
          savedModes.add(mode);
        },
      ),
    );
    await settleWidgetImages(tester);

    expect(find.byType(LibraryBookSliverList), findsOneWidget);
    expect(find.byType(LibraryBookSliverGrid), findsNothing);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    expect(tester.getSemantics(find.text('列表')).flagsCollection.isSelected, Tristate.isTrue);
    expect(tester.getSemantics(find.text('卡片')).flagsCollection.isSelected, Tristate.isFalse);
    await tester.tap(find.text('列表'));
    await tester.pumpAndSettle();
    expect(savedModes, isEmpty);
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.text('卡片'));
    await settleWidgetImages(tester);

    expect(savedModes, <LibraryHomeLayoutMode>[LibraryHomeLayoutMode.card]);
    expect(find.byType(LibraryBookSliverGrid), findsOneWidget);
    expect(find.byType(LibraryBookSliverList), findsNothing);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    expect(tester.getSemantics(find.text('卡片')).flagsCollection.isSelected, Tristate.isTrue);
    await tester.tap(find.text('列表'));
    await settleWidgetImages(tester);
    expect(savedModes, <LibraryHomeLayoutMode>[LibraryHomeLayoutMode.card, LibraryHomeLayoutMode.list]);
    expect(find.byType(LibraryBookSliverList), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('restores list mode when the card preference cannot be saved', (WidgetTester tester) async {
    await tester.pumpWidget(
      _host(
        onLayoutModeChanged: (LibraryHomeLayoutMode mode) async {
          throw StateError('settings unavailable');
        },
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    await tester.tap(find.text('卡片'));
    await settleWidgetImages(tester);

    expect(find.byType(LibraryBookSliverList), findsOneWidget);
    expect(find.byType(LibraryBookSliverGrid), findsNothing);
    expect(find.text('首页布局偏好保存失败，已恢复原模式。'), findsOneWidget);
  });

  testWidgets('card mode preserves book open, long press, and private actions', (WidgetTester tester) async {
    LibraryBookListItemViewData? openedBook;
    LibraryBookListItemViewData? longPressedBook;
    LibraryBookListItemViewData? privateBook;
    await tester.pumpWidget(
      _host(
        initialLayoutMode: LibraryHomeLayoutMode.card,
        callbacks: LibraryHomeCallbacks(
          onOpenBook: (LibraryBookListItemViewData book) => openedBook = book,
          onBookLongPress: (LibraryBookListItemViewData book) => longPressedBook = book,
          onSetBookPrivate: (LibraryBookListItemViewData book) async {
            privateBook = book;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    final Finder firstCard = find.byType(LibraryBookGridItem).first;
    await tester.tap(firstCard);
    expect(openedBook?.id, 'fixture-lord-of-mysteries');
    await tester.longPress(firstCard);
    expect(longPressedBook?.id, 'fixture-lord-of-mysteries');

    final Finder cardMenu = find.byKey(const Key('library-grid-book-overflow-menu-fixture-lord-of-mysteries'));
    await tester.tap(cardMenu);
    await settleWidgetImages(tester);
    final Finder gridPrivacy = find.byKey(const Key('library-grid-book-action-fixture-lord-of-mysteries-set-private'));
    await tester.tap(gridPrivacy);
    await tester.pump(AppMotion.destinationTransition);
    await settleWidgetImages(tester);
    expect(privateBook?.id, 'fixture-lord-of-mysteries');
  });

  testWidgets('card mode can place title and author inside the cover', (WidgetTester tester) async {
    await tester.pumpWidget(
      _host(initialLayoutMode: LibraryHomeLayoutMode.card, initialCoverMetadataMode: LibraryHomeCoverMetadataMode.insideCover),
    );
    await settleWidgetImages(tester);

    expect(find.byKey(const Key('library-grid-book-overlay-title-fixture-lord-of-mysteries')), findsOneWidget);
    expect(find.byKey(const Key('library-grid-book-overlay-subtitle-fixture-lord-of-mysteries')), findsOneWidget);
  });

  testWidgets('card metadata mode follows the latest app-owned setting', (WidgetTester tester) async {
    final ValueNotifier<LibraryHomeCoverMetadataMode> metadataMode = ValueNotifier<LibraryHomeCoverMetadataMode>(
      LibraryHomeCoverMetadataMode.insideCover,
    );
    addTearDown(metadataMode.dispose);
    await tester.pumpWidget(_host(initialLayoutMode: LibraryHomeLayoutMode.card, coverMetadataModeListenable: metadataMode));
    await settleWidgetImages(tester);

    expect(tester.widget<LibraryBookSliverGrid>(find.byType(LibraryBookSliverGrid)).metadataMode, LibraryHomeCoverMetadataMode.insideCover);

    metadataMode.value = LibraryHomeCoverMetadataMode.belowCover;
    await settleWidgetImages(tester);

    expect(tester.widget<LibraryBookSliverGrid>(find.byType(LibraryBookSliverGrid)).metadataMode, LibraryHomeCoverMetadataMode.belowCover);
  });

  testWidgets('card menu stays subtle until hover or expansion', (WidgetTester tester) async {
    await tester.pumpWidget(
      _host(
        initialLayoutMode: LibraryHomeLayoutMode.card,
        callbacks: LibraryHomeCallbacks(onSetBookPrivate: (_) async {}),
      ),
    );
    await settleWidgetImages(tester);

    final Finder surface = find.byKey(const Key('library-grid-book-menu-surface-fixture-lord-of-mysteries'));
    BoxDecoration decoration() => tester.widget<AnimatedContainer>(surface).decoration! as BoxDecoration;
    double iconOpacity() => tester.widget<AnimatedOpacity>(find.descendant(of: surface, matching: find.byType(AnimatedOpacity))).opacity;

    final BoxDecoration defaultDecoration = decoration();
    expect(defaultDecoration.boxShadow, isEmpty);
    expect(iconOpacity(), 0.68);

    final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(surface));
    await tester.pump(AppMotion.micro);

    final BoxDecoration hoveredDecoration = decoration();
    expect(hoveredDecoration.color!.a, greaterThan(defaultDecoration.color!.a));
    expect(hoveredDecoration.boxShadow, isNotEmpty);
    expect(iconOpacity(), 1);

    await tester.tap(surface);
    await settleWidgetImages(tester);
    await mouse.moveTo(Offset.zero);
    await tester.pump(AppMotion.micro);

    expect(find.byKey(const Key('library-grid-book-action-fixture-lord-of-mysteries-set-private')), findsOneWidget);
    expect(decoration().boxShadow, isNotEmpty);
    expect(iconOpacity(), 1);
    await mouse.removePointer();
  });

  testWidgets('card mode preserves preparation, filtering, and deletion', (WidgetTester tester) async {
    LibraryBookListItemViewData? deletedBook;
    await _setViewport(tester, const Size(390, 844));
    await tester.pumpWidget(
      _host(
        initialLayoutMode: LibraryHomeLayoutMode.card,
        preparingBookId: 'fixture-heavenly-path',
        callbacks: LibraryHomeCallbacks(
          onDeleteBook: (LibraryBookListItemViewData book) async {
            deletedBook = book;
          },
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is LibraryBookGridItem && widget.data.id == 'fixture-heavenly-path' && widget.isPreparing,
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('library-filter-completed')));
    await settleWidgetImages(tester);
    expect(
      find.byWidgetPredicate((Widget widget) => widget is LibraryBookGridItem && widget.data.status == LibraryBookStatus.ongoing),
      findsNothing,
    );

    final LibraryBookGridItem completedCard = tester.widget<LibraryBookGridItem>(find.byType(LibraryBookGridItem).first);
    await tester.ensureVisible(find.byKey(Key('library-grid-book-overflow-menu-${completedCard.data.id}')));
    await tester.tap(find.byKey(Key('library-grid-book-overflow-menu-${completedCard.data.id}')));
    await settleWidgetImages(tester);
    await tester.tap(find.byKey(Key('library-grid-book-action-${completedCard.data.id}-delete')));
    await settleWidgetImages(tester);
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '移出'));
    await tester.pump(AppMotion.destinationTransition);
    await settleWidgetImages(tester);
    expect(deletedBook?.id, completedCard.data.id);
  });

  testWidgets('confirms bookshelf deletion before invoking the delete action', (WidgetTester tester) async {
    LibraryBookListItemViewData? deletedBook;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onDeleteBook: (LibraryBookListItemViewData book) async {
            deletedBook = book;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.drag(find.byType(LibraryBookListItem).first, const Offset(-220, 0));
    await settleWidgetImages(tester);

    expect(find.text('移出'), findsOneWidget);
    await tester.tap(find.text('移出'));
    await settleWidgetImages(tester);

    expect(find.text('移出书架？'), findsOneWidget);
    expect(find.textContaining('已保存的内容和进度会保留'), findsOneWidget);
    expect(deletedBook, isNull);

    await tester.tap(find.widgetWithText(FilledButton, '移出'));
    await tester.pump();

    expect(deletedBook, isNull);
    expect(tester.widget<LibraryBookRemovalTransition>(find.byType(LibraryBookRemovalTransition).first).isRemoving, isTrue);
    await tester.pump(AppMotion.destinationTransition);
    await tester.pump();

    expect(deletedBook?.id, 'fixture-lord-of-mysteries');
    expect(find.text('已从书架移出《诡秘之主》'), findsOneWidget);
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).behavior, SnackBarBehavior.floating);
  });

  testWidgets('restores a failed deletion in its original list position', (WidgetTester tester) async {
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onDeleteBook: (LibraryBookListItemViewData book) async {
            throw StateError('durable removal unavailable');
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.drag(find.byType(LibraryBookListItem).first, const Offset(-220, 0));
    await settleWidgetImages(tester);
    await tester.tap(find.text('移出'));
    await settleWidgetImages(tester);
    await tester.tap(find.widgetWithText(FilledButton, '移出'));
    await tester.pump(AppMotion.destinationTransition);
    await settleWidgetImages(tester);

    expect(find.text('诡秘之主'), findsAtLeastNWidgets(1));
    expect(find.text('移出书架失败，请稍后重试。'), findsOneWidget);
    expect(tester.widget<LibraryBookRemovalTransition>(find.byType(LibraryBookRemovalTransition).first).isRemoving, isFalse);
  });

  testWidgets('top menu closes cleanly when interrupted', (WidgetTester tester) async {
    await tester.pumpWidget(_host());
    await settleWidgetImages(tester);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byKey(const Key('library-top-overflow-menu')), findsOneWidget);

    await tester.tapAt(const Offset(16, 80));
    await tester.pump(AppMotion.destinationTransition);
    expect(find.byKey(const Key('library-top-overflow-menu')), findsNothing);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pump(const Duration(milliseconds: 40));
    expect(find.byKey(const Key('library-top-overflow-menu')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(AppMotion.destinationTransition);
    expect(find.byKey(const Key('library-top-overflow-menu')), findsNothing);
  });

  testWidgets('menus honor reduce motion without retaining an overlay', (WidgetTester tester) async {
    await tester.pumpWidget(_host(disableAnimations: true));
    await settleWidgetImages(tester);

    await tester.tap(find.byKey(const Key('library-top-overflow-trigger')));
    await tester.pump();
    expect(find.byKey(const Key('library-top-overflow-menu')), findsOneWidget);

    await tester.tapAt(const Offset(16, 80));
    await tester.pump();
    expect(find.byKey(const Key('library-top-overflow-menu')), findsNothing);
  });

  testWidgets('offers refresh from the bookshelf more menu', (WidgetTester tester) async {
    LibraryBookListItemViewData? refreshedBook;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onRefreshBook: (LibraryBookListItemViewData book) async {
            refreshedBook = book;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.text('书架'));
    await settleWidgetImages(tester);
    await _openHomeBookMenu(tester);
    await tester.tap(find.text('刷新书籍'));
    await settleWidgetImages(tester);

    expect(refreshedBook?.id, 'fixture-lord-of-mysteries');
    expect(find.text('《诡秘之主》已刷新'), findsOneWidget);
  });

  testWidgets('offers a manual shelf refresh from the top-right more menu', (WidgetTester tester) async {
    var refreshCount = 0;
    await tester.pumpWidget(
      _host(
        onRefresh: () async {
          refreshCount++;
        },
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.byTooltip('更多操作'));
    await settleWidgetImages(tester);
    await tester.tap(find.text('刷新书架'));
    await settleWidgetImages(tester);

    expect(refreshCount, 1);
  });

  testWidgets('uses the manual shelf refresh callback for mobile pull-to-refresh', (WidgetTester tester) async {
    var refreshCount = 0;
    await tester.pumpWidget(
      _host(
        onRefresh: () async {
          refreshCount++;
        },
      ),
    );
    await settleWidgetImages(tester);

    await tester.drag(find.byKey(const Key('library-home-content')), const Offset(0, 420));
    await settleWidgetImages(tester);

    expect(refreshCount, 1);
  });

  testWidgets('shows a copyable modal with the original reason when bookshelf refresh fails', (WidgetTester tester) async {
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onRefreshBook: (LibraryBookListItemViewData book) => Future<void>.error(StateError('source returned HTTP 503')),
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.text('书架'));
    await settleWidgetImages(tester);
    await _openHomeBookMenu(tester);
    await tester.tap(find.text('刷新书籍'));
    await tester.pump();
    await tester.pump(AppMotion.destinationTransition);

    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(find.text('刷新书籍失败'), findsOneWidget);
    expect(find.text('Bad state: source returned HTTP 503'), findsOneWidget);
    expect(find.byKey(const Key('app-operation-error-copy')), findsOneWidget);
    expect(find.text('刷新书籍失败，请稍后重试。'), findsNothing);
  });

  testWidgets('offers cover blur from the bookshelf more menu', (WidgetTester tester) async {
    LibraryBookListItemViewData? toggledBook;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onToggleBookCoverBlur: (LibraryBookListItemViewData book) async {
            toggledBook = book;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.text('书架'));
    await settleWidgetImages(tester);
    final LibraryBookSliverList shelfList = tester.widget<LibraryBookSliverList>(find.byType(LibraryBookSliverList));
    expect(shelfList.presentation, same(LibraryBookListPresentation.shelf));
    expect(shelfList.actions.map((action) => action.id), contains('toggle-cover-blur'));
    await _openHomeBookMenu(tester);
    expect(find.text('模糊封面'), findsOneWidget);
    await tester.tap(find.text('模糊封面'));
    await settleWidgetImages(tester);

    expect(toggledBook?.id, 'fixture-lord-of-mysteries');
    expect(find.text('已模糊《诡秘之主》的封面'), findsOneWidget);
  });

  testWidgets('renders a blurred cover when the shelf item is marked blurred', (WidgetTester tester) async {
    final data = LibraryHomeViewData(
      isPresentationFixture: true,
      continueReading: null,
      books: <LibraryBookListItemViewData>[
        LibraryBookListItemViewData(
          id: 'blurred-cover-book',
          title: '隐私封面',
          coverVariant: LibraryCoverVariant.dusk,
          coverAssetPath: 'assets/fixtures/home_covers/lord_of_mysteries_small.png',
          status: LibraryBookStatus.local,
          isCoverBlurred: true,
        ),
      ],
    );
    await tester.pumpWidget(_host(data: data));
    await settleWidgetImages(tester);

    final Finder cover = find.byType(LibraryBookCover);
    expect(find.descendant(of: cover, matching: find.byType(ImageFiltered)), findsOneWidget);
  });

  testWidgets('shows a cover refresh animation until the bookshelf refresh completes', (WidgetTester tester) async {
    final Completer<void> refreshCompleter = Completer<void>();
    var refreshRequested = false;
    await tester.pumpWidget(
      _host(
        callbacks: LibraryHomeCallbacks(
          onRefreshBook: (LibraryBookListItemViewData book) {
            refreshRequested = true;
            return refreshCompleter.future;
          },
        ),
      ),
    );
    await settleWidgetImages(tester);

    await tester.tap(find.text('书架'));
    await settleWidgetImages(tester);
    await _openHomeBookMenu(tester);
    await tester.tap(find.text('刷新书籍'));
    await tester.pump(AppMotion.destinationTransition);

    expect(refreshRequested, isTrue);
    expect(find.byWidgetPredicate((Widget widget) => widget is LibraryBookListItem && widget.isRefreshing), findsOneWidget);
    final Finder refreshLabel = find.byWidgetPredicate((Widget widget) => widget is Semantics && widget.properties.label == '诡秘之主 的封面刷新中');
    expect(refreshLabel, findsOneWidget);
    expect(find.descendant(of: refreshLabel, matching: find.byKey(const Key('cover-load-progress'))), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    refreshCompleter.complete();
    await settleWidgetImages(tester);

    expect(refreshLabel, findsNothing);
  });
}
