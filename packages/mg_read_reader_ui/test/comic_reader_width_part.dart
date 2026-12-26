/// Comic width preferences, tablet layout and semantic anchor regression tests.
part of 'comic_reader_test.dart';

void _registerComicWidthTests() {
  test('comic width defaults to full width and normalizes invalid values', () {
    expect(ComicReaderPreferences.defaults.contentWidthFraction, 1);
    for (final value in <double>[double.nan, double.infinity]) {
      expect(
        ComicReaderPreferences(
          contentWidthFraction: value,
        ).normalized().contentWidthFraction,
        1,
      );
    }
    expect(
      const ComicReaderPreferences(
        contentWidthFraction: 0,
      ).normalized().contentWidthFraction,
      .1,
    );
    expect(
      const ComicReaderPreferences(
        contentWidthFraction: 2,
      ).normalized().contentWidthFraction,
      1,
    );
    final preferences = ComicReaderPreferences.defaults.copyWith(
      contentWidthFraction: .65,
    );
    expect(preferences.normalized().contentWidthFraction, .65);
    expect(preferences, isNot(ComicReaderPreferences.defaults));
    expect(preferences.copyWith(), preferences);
    expect(preferences.copyWith().hashCode, preferences.hashCode);
  });

  testWidgets('scrolling over fractional image edges leaves no white row', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1077, 990)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const key = ValueKey('comic-paint');
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: ComicReaderView(
            bookId: 'book',
            dataSource: _CachedPagesSource(),
            stateStore: _MemoryComicStateStore(),
            chapterPreloadCount: 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final pages = find.byType(ComicProgressiveImageTile);
    final images = find.descendant(of: pages, matching: find.byType(Image));
    for (final element in images.evaluate().take(2)) {
      final provider = (element.widget as Image).image;
      await tester.runAsync(() => precacheImage(provider, element));
    }
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    for (final offset in [18.0, 18.25, 18.5]) {
      scroll.jumpTo(offset);
      await tester.pumpAndSettle();
      final seam = (tester.getTopLeft(pages.at(1)).dy * 3).round();
      final rows = await tester.runAsync(() async {
        final frame = await boundary.toImage(pixelRatio: 3);
        try {
          final bytes = (await frame.toByteData())!;
          return [
            for (var y = seam - 3; y <= seam + 3; y++)
              bytes.getUint32((y * frame.width + frame.width ~/ 2) * 4),
          ];
        } finally {
          frame.dispose();
        }
      });
      // Both pages are solid blue. The background is white.
      expect(rows, everyElement(0x336699FF), reason: 'offset $offset');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'tablet comic width updates, persists and retains the reading anchor',
    (tester) async {
      tester.view
        ..physicalSize = const Size(1200, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryComicStateStore(
        progress: const ComicReaderProgress(
          chapterId: 'chapter-1',
          imageId: 'image-5',
          imageFraction: .4,
        ),
      );
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      final source = _LongComicSource();
      Widget reader(Key key) => MaterialApp(
        home: ComicReaderView(
          key: key,
          bookId: 'book',
          dataSource: source,
          stateStore: store,
          controller: controller,
        ),
      );
      Finder image() => find.byType(ComicProgressiveImageTile).first;
      await tester.pumpWidget(reader(const ValueKey('first-session')));
      await tester.pumpAndSettle();
      expect(tester.getSize(image()).width, 1200);
      await tester.drag(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
        const Offset(0, -1800),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(600, 450));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('comic-reader-settings')),
      );
      await tester.pumpAndSettle();
      final anchoredImage = find.byWidgetPredicate(
        (widget) =>
            widget is ComicProgressiveImageTile &&
            tester
                .getRect(find.byWidget(widget))
                .contains(const Offset(600, 306)),
      );
      final anchorId = tester
          .widget<ComicProgressiveImageTile>(anchoredImage)
          .image
          .id;
      final anchorRect = tester.getRect(anchoredImage);
      final anchorFraction = (306 - anchorRect.top) / anchorRect.height;
      expect(find.text('漫画宽度'), findsOneWidget);
      expect(find.text('100%（不限制）'), findsOneWidget);
      final slider = find.byKey(
        const ValueKey<String>('comic-reader-content-width'),
      );
      await tester.tapAt(tester.getCenter(slider));
      await tester.pumpAndSettle();
      final fraction = store.preferences!.contentWidthFraction;
      expect(fraction, closeTo(.55, .01));
      final rect = tester.getRect(image());
      expect(rect.width, closeTo(1200 * fraction, .1));
      expect(rect.center.dx, closeTo(600, .1));
      expect(rect.height, closeTo(rect.width, .1));
      expect(controller.snapshot.progress!.imageId, anchorId);
      expect(
        controller.snapshot.progress!.imageFraction,
        closeTo(anchorFraction, .01),
      );

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      // A new session loads the host-saved width rather than a view-local value.
      await tester.pumpWidget(reader(const ValueKey('second-session')));
      await tester.pumpAndSettle();
      expect(tester.getSize(image()).width, closeTo(1200 * fraction, .1));
      tester.view.physicalSize = const Size(900, 1200);
      await tester.pumpAndSettle();
      expect(tester.getSize(image()).width, closeTo(900 * fraction, .1));
      expect(tester.getRect(image()).center.dx, closeTo(450, .1));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
