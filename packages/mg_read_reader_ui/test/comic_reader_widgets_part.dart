/// Comic reader widget chrome, navigation, and session behavior.
part of 'comic_reader_test.dart';

Future<void> _decodeFirstComicImage(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final image = find.byKey(
    const ValueKey('comic-reader-image-chapter-1-image-1'),
  );
  final provider = tester.widget<Image>(image).image;
  final context = tester.element(image);
  await tester.runAsync(
    () => precacheImage(provider, context).timeout(const Duration(seconds: 4)),
  );
  await tester.pumpAndSettle();
}

void _registerComicWidgetTests() {
  testWidgets(
    'empty comic bookmarks explain where to save and close without exiting the book',
    (tester) async {
      final store = _MemoryComicStateStore();
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: _FakeComicSource(),
            stateStore: store,
            chapterPreloadCount: 0,
          ),
        ),
      );
      await _decodeFirstComicImage(tester);
      await tester.tap(find.byKey(const Key('comic-reader-content-surface')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('comic-reader-bookmarks')));
      await tester.pumpAndSettle();
      expect(find.text('暂无书签'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭书签'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byType(ComicReaderView), findsOneWidget);
    },
  );

  testWidgets('long pressing a displayed comic page reloads only that image', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = _ReloadableComicSource();
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          stateStore: _MemoryComicStateStore(),
          chapterPreloadCount: 0,
        ),
      ),
    );
    await _decodeFirstComicImage(tester);
    final image = find.byKey(const Key('comic-reader-image-chapter-1-image-1'));
    final before = tester.widget<Image>(image).image;
    source.loadedImages.clear();

    await tester.longPressAt(tester.getCenter(image));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载'));
    await _decodeFirstComicImage(tester);

    expect(source.reloadedImages, ['image-1']);
    expect(source.loadedImages, isEmpty);
    expect(source.reloadedChapters, isEmpty);
    expect(tester.widget<Image>(image).image, isNot(same(before)));
  });

  testWidgets(
    'chapter menu reloads visible and offscreen images from the same reading position',
    (tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final source = _ReloadableComicSource();
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: source,
            stateStore: _MemoryComicStateStore(),
            controller: controller,
            chapterPreloadCount: 0,
          ),
        ),
      );
      await _decodeFirstComicImage(tester);
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(480);
      await tester.pumpAndSettle();
      final before = controller.snapshot.progress!;
      expect(before.imageId, 'image-2');
      final visible = find.byKey(
        const Key('comic-reader-image-chapter-1-image-2'),
      );
      final provider = tester.widget<Image>(visible).image;
      final last = find.byKey(
        const Key('comic-reader-image-chapter-1-image-5'),
      );
      expect(last, findsNothing);
      source.loadedImages.clear();

      await controller.showControls();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新加载当前章节'));
      await tester.pumpAndSettle();

      expect(source.reloadedChapters, ['chapter-1']);
      expect(
        source.loadedImages,
        unorderedEquals([
          'image-1',
          'image-2',
          'image-3',
          'image-4',
          'image-5',
        ]),
      );
      expect(tester.widget<Image>(visible).image, isNot(same(provider)));
      final after = controller.snapshot.progress!;
      expect(after.imageId, before.imageId);
      expect(after.imageFraction, closeTo(before.imageFraction, .01));
    },
  );

  testWidgets(
    'a 9 MiB page passes the view metadata gate and becomes readable',
    (tester) async {
      final observer = _RecordingComicObserver();
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: _LargeImageComicSource(),
            stateStore: _MemoryComicStateStore(),
            observer: observer,
          ),
        ),
      );
      await _decodeFirstComicImage(tester);
      expect(observer.firstContentCount, 1);
      expect(find.bySemanticsLabel('漫画图片 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('comic reader adds the current book without leaving the page', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: _FakeComicSource(),
          stateStore: _MemoryComicStateStore(),
          onAddToBookshelf: (bookId) async => requests.add(bookId),
        ),
      ),
    );
    await _decodeFirstComicImage(tester);
    await tester.tap(
      find.byKey(const ValueKey('comic-reader-content-surface')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入书架'));
    await tester.pumpAndSettle();
    expect(requests, ['book']);
    expect(find.text('已加入书架'), findsOneWidget);
    expect(find.bySemanticsLabel('漫画图片 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('repeated settings done closes only the panel above the comic', (
    tester,
  ) async {
    final observer = _RecordingComicObserver();
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(body: Text('作品详情')),
        initialRoute: '/read',
        routes: {
          '/read': (_) => ComicReaderView(
            bookId: 'book',
            dataSource: _FakeComicSource(),
            stateStore: _MemoryComicStateStore(),
            observer: observer,
          ),
        },
      ),
    );
    await _decodeFirstComicImage(tester);
    await tester.tap(
      find.byKey(const ValueKey('comic-reader-content-surface')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('comic-reader-settings')));
    await tester.pumpAndSettle();
    final done = tester
        .widget<InkWell>(find.byKey(const ValueKey('comic-settings-done')))
        .onTap!;
    done();
    done();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ComicReaderView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('作品详情'), findsOneWidget);
    expect(observer.exitCount, 0);
  });

  testWidgets('comic reader exposes stable actions and sends exit observer', (
    WidgetTester tester,
  ) async {
    final observer = _RecordingComicObserver();
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: _FakeComicSource(),
          stateStore: _MemoryComicStateStore(),
          observer: observer,
        ),
      ),
    );
    await _decodeFirstComicImage(tester);
    expect(observer.firstContentCount, 1);
    expect(observer.firstPresentation?.anchor?.imageId, 'image-1');
    expect(observer.firstPresentation?.cacheHit, isTrue);
    expect(
      find.byKey(const ValueKey<String>('comic-reader-content-surface')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('漫画图片 1'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('comic-reader-content-surface')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('comic-reader-back-action')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('comic-reader-add-bookmark')),
      findsOneWidget,
    );
    final Finder primaryBar = find.byKey(
      const ValueKey<String>('comic-reader-primary-top-bar'),
    );
    final Finder sourceStrip = find.byKey(
      const ValueKey<String>('comic-reader-source-strip'),
    );
    expect(sourceStrip, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('comic-reader-source-name')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('comic-reader-source-url-region')),
      findsOneWidget,
    );
    expect(find.text('测试漫画源'), findsOneWidget);
    expect(find.text('打开原网页'), findsOneWidget);
    expect(find.text('加入书架'), findsNothing);
    expect(
      tester
          .getRect(
            find.byKey(const ValueKey<String>('comic-reader-source-name')),
          )
          .width,
      lessThan(104),
    );
    expect(tester.getRect(sourceStrip).top, tester.getRect(primaryBar).bottom);
    final Material stripMaterial = tester.widget<Material>(
      find.descendant(of: sourceStrip, matching: find.byType(Material)).first,
    );
    expect(stripMaterial.color, const Color(0xFF17191B));
    expect(
      find.byKey(const ValueKey<String>('comic-reader-catalog')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('comic-reader-bookmarks')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('comic-reader-settings')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('comic-reader-back-action')),
    );
    await tester.pump();
    expect(observer.exitCount, 1);
    expect(observer.firstContentCount, 1);
  });

  testWidgets(
    'comic turn controls support direct choices, nested back and returning to the toolbar',
    (WidgetTester tester) async {
      final store = _MemoryComicStateStore();
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            controller: controller,
            dataSource: _FakeComicSource(),
            stateStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('comic-reader-settings')),
      );
      await tester.pumpAndSettle();

      expect(find.text('单手模式'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('comic-settings-turns')));
      await tester.pumpAndSettle();
      expect(find.text('90%'), findsOneWidget);
      await tester.tap(find.text('50%'));
      await tester.pumpAndSettle();
      expect(store.preferences?.pageTurnFraction, .5);
      await tester.tap(find.text('左右区域'));
      await tester.pumpAndSettle();
      expect(store.preferences?.pageTurnLayout, ComicPageTurnLayout.horizontal);
      await tester.tap(find.text('单手模式'));
      await tester.tap(find.text('80%'));
      await tester.pumpAndSettle();
      expect(store.preferences?.singleHandMode, isTrue);
      expect(store.preferences?.pageTurnFraction, .8);
      await tester.tap(find.text('上下区域'));
      await tester.pumpAndSettle();
      expect(store.preferences?.singleHandMode, isFalse);
      expect(store.preferences?.pageTurnLayout, ComicPageTurnLayout.vertical);
      await tester.tap(find.text('点击与按键翻页'));
      await tester.pumpAndSettle();
      expect(store.preferences?.pageTurnShortcuts, isFalse);
      expect(find.text('单手模式'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('漫画宽度'), findsOneWidget);
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(controller.snapshot.controlsVisible, isTrue);
    },
  );

  testWidgets(
    'large text supports live brightness, page turn navigation and done on a narrow screen',
    (tester) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryComicStateStore();
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.8),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: ComicReaderView(
            bookId: 'book',
            controller: controller,
            dataSource: _FakeComicSource(),
            stateStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('comic-reader-content-surface')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('comic-reader-settings')));
      await tester.pumpAndSettle();
      final brightness = find.byKey(const ValueKey('comic-reader-brightness'));
      await tester.tapAt(tester.getCenter(brightness));
      await tester.pumpAndSettle();
      final value = store.preferences!.brightness;
      expect(value, closeTo(.625, .01));
      expect(find.text('${(value * 100).round()}%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic-settings-turns')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('80%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('80%'));
      await tester.pumpAndSettle();
      expect(store.preferences?.pageTurnFraction, .8);
      await tester.tap(find.byTooltip('返回').last);
      await tester.pumpAndSettle();
      expect(find.text('漫画宽度'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(store.preferences?.brightness, value);
    },
  );

  testWidgets(
    'TV comic catalog gives the current chapter remote focus after paging',
    (tester) async {
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(navigationMode: NavigationMode.directional),
              child: ComicReaderView(
                bookId: 'book',
                dataSource: _PagedComicCatalogSource(),
                controller: controller,
                stateStore: _MemoryComicStateStore(
                  progress: const ComicReaderProgress(
                    chapterId: 'chapter-76',
                    imageId: 'image-1',
                    chapterIndex: 75,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('comic-reader-catalog')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      FocusNode chapter(int index) => Focus.of(
        tester.element(
          find
              .descendant(
                of: find.byKey(
                  ValueKey('comic-reader-catalog-chapter-chapter-$index'),
                ),
                matching: find.byType(Text),
              )
              .first,
        ),
      );
      expect(chapter(76).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(chapter(77).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.snapshot.chapter?.id, 'chapter-77');
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isTrue);
    },
  );

  testWidgets('comic catalog completes pages and centers the current chapter', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 700)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final source = _PagedComicCatalogSource();
    final controller = ComicReaderController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          controller: controller,
          stateStore: _MemoryComicStateStore(
            progress: const ComicReaderProgress(
              chapterId: 'chapter-76',
              imageId: 'image-1',
              chapterIndex: 75,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.snapshot.chapter?.id, 'chapter-76');

    await tester.tap(
      find.byKey(const ValueKey<String>('comic-reader-content-surface')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('comic-reader-catalog')),
    );
    await tester.pumpAndSettle();

    expect(source.catalogCursors, <String?>[null, '50', '100']);
    expect(find.text('共 120 话'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('comic-reader-catalog-scrollbar')),
      findsOneWidget,
    );
    final ScrollableState catalogScrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(
              const ValueKey<String>('comic-reader-catalog-scrollbar'),
            ),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(catalogScrollable.position.pixels, greaterThan(0));
    final Finder currentChapter = find.byKey(
      const ValueKey<String>('comic-reader-catalog-chapter-chapter-76'),
    );
    expect(currentChapter, findsOneWidget);
    expect(tester.widget<ListTile>(currentChapter).selected, isTrue);
    expect(
      find.descendant(
        of: currentChapter,
        matching: find.text('1 张 · 未读 · 已缓存 1/1'),
      ),
      findsOneWidget,
    );
    final Rect chapterRect = tester.getRect(currentChapter);
    expect(
      MediaQuery.textScalerOf(tester.element(currentChapter)).scale(14),
      closeTo(25.2, .01),
    );
    expect(chapterRect.top, greaterThan(100));
    expect(chapterRect.bottom, lessThan(700));
    await tester.tap(find.byTooltip('关闭目录'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(controller.snapshot.chapter?.id, 'chapter-76');
  });

  testWidgets('opens an explicit chapter beyond the first catalog page', (
    tester,
  ) async {
    final source = _PagedComicCatalogSource();
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          controller: controller,
          initialChapterIndex: 75,
          chapterPreloadCount: 0,
          stateStore: _MemoryComicStateStore(
            progress: const ComicReaderProgress(
              chapterId: 'chapter-1',
              imageId: 'image-1',
              chapterIndex: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.snapshot.chapter?.id, 'chapter-76');
    expect(source.catalogCursors, <String?>[null]);
  });

  testWidgets('retries a moved resume chapter without writing a fallback', (
    tester,
  ) async {
    final source = _PagedComicCatalogSource()..failNextCatalogPage = true;
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    final store = _MemoryComicStateStore(
      progress: const ComicReaderProgress(
        chapterId: 'chapter-76',
        chapterIndex: 51,
        imageId: 'image-1',
        imageFraction: .4,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          controller: controller,
          chapterPreloadCount: 0,
          stateStore: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.snapshot.failure, isNotNull);
    await tester.pump(const Duration(milliseconds: 900));
    expect(store.progressWrites, isEmpty);

    await tester.tap(find.widgetWithText(FilledButton, '重试'));
    await tester.pumpAndSettle();
    expect(controller.snapshot.chapter?.id, 'chapter-76');
    expect(controller.snapshot.progress?.chapterIndex, 75);
    expect(controller.snapshot.progress?.imageFraction, .4);
  });

  testWidgets(
    'TV comic opens controls without scrolling and back dismisses before exit',
    (tester) async {
      final observer = _RecordingComicObserver();
      final controller = ComicReaderController();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(navigationMode: NavigationMode.directional),
              child: ComicReaderView(
                bookId: 'book',
                dataSource: _LongComicSource(),
                stateStore: _MemoryComicStateStore(),
                observer: observer,
                controller: controller,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final start = position.pixels;
      final surface = find.byKey(const Key('comic-reader-content-surface'));
      Future<void> wheel(double dy) async {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(surface),
            scrollDelta: Offset(0, dy),
          ),
        );
        await tester.pumpAndSettle();
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        Focus.of(
          tester.element(find.byIcon(Icons.bookmarks_outlined)),
        ).hasFocus,
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      await wheel(120);
      expect(position.pixels, start);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(observer.exitCount, 0);
      await wheel(120);
      expect(position.pixels, greaterThan(start));
      for (final kind in [
        PointerDeviceKind.trackpad,
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
      ]) {
        final previous = position.pixels;
        await tester.drag(surface, const Offset(0, -140), kind: kind);
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(previous), reason: kind.name);
      }
      final previous = position.pixels;
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(previous));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(observer.exitCount, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('rapid page shortcuts each advance a viewport-relative step', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: _LongComicSource(),
          stateStore: _MemoryComicStateStore(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final start = position.pixels;
    for (var index = 0; index < 3; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    }
    await tester.pumpAndSettle();
    expect(
      position.pixels - start,
      closeTo(position.viewportDimension * .9 * 3, 1),
    );
    final previous = position.pixels;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      position.pixels - previous,
      closeTo(position.viewportDimension * .9, 1),
    );
  });

  testWidgets(
    'a faster comic swipe travels farther immediately after release',
    (tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: _LongComicSource(),
            stateStore: _MemoryComicStateStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final surface = find.byKey(
        const ValueKey<String>('comic-reader-content-surface'),
      );
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: surface, matching: find.byType(Scrollable)),
          )
          .position;

      Future<double> travelAfterRelease(double speed) async {
        position.jumpTo(position.minScrollExtent);
        await tester.pump();
        await tester.fling(surface, const Offset(0, -240), speed);
        final double releaseOffset = position.pixels;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        return position.pixels - releaseOffset;
      }

      final double fastTravel = await travelAfterRelease(9000);
      final double veryFastTravel = await travelAfterRelease(15500);

      expect(
        veryFastTravel,
        greaterThan(fastTravel + position.viewportDimension),
      );
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'visible comic pages start decoding and show feedback during a fast swipe',
    (tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: _LongComicSource(),
            stateStore: _MemoryComicStateStore(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final surface = find.byKey(
        const ValueKey<String>('comic-reader-content-surface'),
      );
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: surface, matching: find.byType(Scrollable)),
          )
          .position;
      await tester.fling(surface, const Offset(0, -240), 15500);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump();
      expect(position.isScrollingNotifier.value, isTrue);

      final viewport = tester.getRect(surface);
      final images = tester.widgetList<Image>(
        find.descendant(of: surface, matching: find.byType(Image)),
      );
      final widget = images.firstWhere(
        (image) => viewport.contains(tester.getCenter(find.byWidget(image))),
      );
      final image = find.byKey(widget.key!);
      final context = tester.element(image);
      final status = await widget.image.obtainCacheStatus(
        configuration: createLocalImageConfiguration(context),
      );
      expect(status?.tracked, isTrue);
      expect(tester.semantics.find(image).label, contains('正在加载图片'));

      // Wait for the in-flight decode without advancing the fling's clock.
      await tester.runAsync(
        () => precacheImage(
          widget.image,
          context,
        ).timeout(const Duration(seconds: 4)),
      );
      await tester.pump();
      final rendered = tester.widget<RawImage>(
        find.descendant(of: image, matching: find.byType(RawImage)),
      );
      expect(rendered.image, isNotNull);
      expect(position.isScrollingNotifier.value, isTrue);
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('tapping the comic reader middle area closes visible controls', (
    WidgetTester tester,
  ) async {
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: _FakeComicSource(),
          stateStore: _MemoryComicStateStore(),
          controller: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('comic-reader-content-surface')),
    );
    await tester.pump();
    expect(controller.snapshot.controlsVisible, isTrue);
    final regionWithControls = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        );
    expect(regionWithControls.value.statusBarColor, const Color(0xFF17191B));
    expect(
      regionWithControls.value.systemNavigationBarColor,
      const Color(0xFF17191B),
    );
    expect(
      find.byKey(
        const ValueKey<String>('comic-reader-controls-interaction-lock'),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(
        const ValueKey<String>('comic-reader-controls-interaction-lock'),
      ),
    );
    await tester.pump();
    expect(controller.snapshot.controlsVisible, isFalse);
    final regionWithoutControls = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        );
    expect(regionWithoutControls.value.statusBarColor, Colors.transparent);
    expect(
      regionWithoutControls.value.systemNavigationBarColor,
      Colors.transparent,
    );
    expect(
      find.byKey(
        const ValueKey<String>('comic-reader-controls-interaction-lock'),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'comic edge taps turn pages, center opens controls, and drag still scrolls',
    (WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: _LongComicSource(),
            stateStore: _MemoryComicStateStore(),
            controller: controller,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder surface = find.byKey(
        const ValueKey<String>('comic-reader-content-surface'),
      );
      final Rect surfaceRect = tester.getRect(surface);
      final ScrollPosition position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;

      await tester.tapAt(
        Offset(surfaceRect.center.dx, surfaceRect.bottom - 24),
      );
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final double afterDownTap = position.pixels;
      expect(afterDownTap, greaterThan(0));
      expect(controller.snapshot.controlsVisible, isFalse);

      await tester.tapAt(Offset(surfaceRect.center.dx, surfaceRect.top + 24));
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(position.pixels, lessThan(afterDownTap));
      expect(controller.snapshot.controlsVisible, isFalse);

      await tester.tapAt(surfaceRect.center);
      await tester.pump();
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.tap(
        find.byKey(
          const ValueKey<String>('comic-reader-controls-interaction-lock'),
        ),
      );
      await tester.pump();

      final double beforeDrag = position.pixels;
      await tester.drag(surface, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(beforeDrag));
      expect(controller.snapshot.controlsVisible, isFalse);
    },
  );

  testWidgets('next comic chapter responds while chapter metadata resolves', (
    WidgetTester tester,
  ) async {
    final source = _DelayedChapterInfoComicSource();
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          stateStore: _MemoryComicStateStore(),
          controller: controller,
        ),
      ),
    );
    for (
      var frame = 0;
      frame < 30 && controller.snapshot.chapter?.id != 'chapter-1';
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.snapshot.chapter?.id, 'chapter-1');

    unawaited(controller.nextChapter());
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('comic-reader-chapter-loading')),
      findsOneWidget,
    );
    expect(controller.snapshot.isLoading, isTrue);

    source.completeNextChapter();
    for (
      var frame = 0;
      frame < 30 && controller.snapshot.chapter?.id != 'chapter-2';
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.snapshot.chapter?.id, 'chapter-2');
    expect(controller.snapshot.isLoading, isFalse);
  });

  testWidgets('retrying a failed next chapter retries that chapter', (
    WidgetTester tester,
  ) async {
    final source = _FailingNextChapterComicSource();
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          stateStore: _MemoryComicStateStore(),
          controller: controller,
        ),
      ),
    );

    for (var frame = 0; frame < 60 && source.chapter2Calls < 1; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(source.chapter2Calls, greaterThanOrEqualTo(1));
    expect(controller.snapshot.chapter?.id, 'chapter-1');

    unawaited(controller.nextChapter());
    for (
      var frame = 0;
      frame < 60 && (source.chapter2Calls < 2 || controller.snapshot.isLoading);
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(source.chapter2Calls, greaterThanOrEqualTo(2));
    expect(controller.snapshot.chapter?.id, 'chapter-1');
    expect(controller.snapshot.failure, isNotNull);
    expect(controller.snapshot.isLoading, isFalse);

    await controller.refreshCurrentChapter();
    for (
      var frame = 0;
      frame < 60 && controller.snapshot.chapter?.id != 'chapter-2';
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(source.chapter2Calls, 3);
    expect(controller.snapshot.chapter?.id, 'chapter-2');
    expect(controller.snapshot.failure, isNull);
  });

  testWidgets('late chapter metadata cannot override the latest selection', (
    tester,
  ) async {
    final source = _DelayedChapterInfoComicSource();
    final controller = ComicReaderController();
    final store = _MemoryComicStateStore();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          stateStore: store,
          controller: controller,
          chapterPreloadCount: 0,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final next = controller.nextChapter();
    await tester.pump();
    expect(controller.snapshot.isLoading, isTrue);
    await controller.openChapter('chapter-1');
    await tester.pumpAndSettle();
    source.completeNextChapter();
    await next;
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 900));

    expect(controller.snapshot.chapter?.id, 'chapter-1');
    expect(
      store.progressWrites.map((progress) => progress.chapterId),
      everyElement('chapter-1'),
    );
  });

  testWidgets('retry keeps the target when chapter lookup fails', (
    tester,
  ) async {
    final source = _DelayedChapterInfoComicSource();
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderView(
          bookId: 'book',
          dataSource: source,
          stateStore: _MemoryComicStateStore(),
          controller: controller,
          chapterPreloadCount: 0,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final next = controller.nextChapter();
    await tester.pump();
    source.failNextChapter();
    await next;
    await tester.pumpAndSettle();
    expect(controller.snapshot.chapter?.id, 'chapter-1');
    expect(controller.snapshot.failure, isNotNull);

    final retry = controller.refreshCurrentChapter();
    await tester.pump();
    source.completeNextChapter();
    await retry;
    await tester.pumpAndSettle();
    expect(controller.snapshot.chapter?.id, 'chapter-2');
    expect(controller.snapshot.failure, isNull);
  });

  testWidgets(
    'opening a saved middle chapter only stitches following chapters',
    (WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final source = _TrackedAdjacentComicSource();
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'book',
            dataSource: source,
            controller: controller,
            stateStore: _MemoryComicStateStore(
              progress: const ComicReaderProgress(
                chapterId: 'chapter-2',
                imageId: 'chapter-2-image-1',
                chapterIndex: 1,
              ),
            ),
          ),
        ),
      );
      for (int frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(
        source.requestedChapters,
        containsAll(<String>['chapter-2', 'chapter-3']),
      );
      expect(source.requestedChapters, isNot(contains('chapter-1')));

      final ScrollPosition position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(position.maxScrollExtent - 200);
      await tester.pump(const Duration(milliseconds: 100));
      expect(source.requestedChapters, contains('chapter-4'));

      position.jumpTo(0);
      await tester.pump();
      position.jumpTo(1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.snapshot.chapter?.id, 'chapter-2');

      position.jumpTo(position.maxScrollExtent - 1200);
      await tester.pump();
      position.jumpTo(position.pixels + 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.snapshot.chapter?.id, 'chapter-4');

      position.jumpTo(position.maxScrollExtent - 200);
      await tester.pump(const Duration(milliseconds: 100));
      expect(source.requestedChapters, contains('chapter-5'));

      position.jumpTo(0);
      await tester.pump();
      position.jumpTo(1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.snapshot.chapter?.id, 'chapter-3');
    },
  );
}

class _ReloadableComicSource extends _FakeComicSource
    implements
        ComicReaderImageReloadDataSource,
        ComicReaderChapterReloadDataSource,
        ComicReaderPreciseProgressDataSource {
  static const _chapter = ComicChapterInfo(
    id: 'chapter-1',
    title: '第一章',
    index: 0,
    imageCount: 5,
  );
  final loadedImages = <String>[];
  final reloadedImages = <String>[];
  final reloadedChapters = <String>[];

  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 50,
  }) async =>
      ComicChapterCatalogPage(items: [_chapter], total: 1, hasMore: false);

  @override
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index) async =>
      _chapter;

  @override
  Future<ComicChapterContent> loadChapterContent(
    String bookId,
    String chapterId,
  ) async => ComicChapterContent(
    chapterId: chapterId,
    title: '第一章',
    images: [
      for (var index = 0; index < 5; index++)
        ComicImageInfo(
          id: 'image-${index + 1}',
          index: index,
          width: 1,
          height: 1,
        ),
    ],
  );

  @override
  Future<ComicChapterContent> reloadChapterContent(
    String bookId,
    String chapterId,
  ) {
    reloadedChapters.add(chapterId);
    return loadChapterContent(bookId, chapterId);
  }

  @override
  Future<Uint8List> loadImageBytes(
    String bookId,
    String chapterId,
    String imageId,
  ) {
    loadedImages.add(imageId);
    return super.loadImageBytes(bookId, chapterId, 'image-1');
  }

  @override
  Future<Uint8List> reloadImageBytes(
    String bookId,
    String chapterId,
    String imageId,
  ) {
    reloadedImages.add(imageId);
    return super.loadImageBytes(bookId, chapterId, 'image-1');
  }
}
