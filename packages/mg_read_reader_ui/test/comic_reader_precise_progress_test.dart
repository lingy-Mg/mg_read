import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:novel_reader_ui/src/ui/comic/comic_image_tile.dart';

void main() {
  test(
    'a failed comic progress write releases the next write and read',
    () async {
      final queue = ComicReaderProgressWriteQueue();
      final failed = expectLater(
        queue.enqueue('book', () async => throw StateError('write failed')),
        throwsStateError,
      );
      var saved = false;
      final nextWrite = queue.enqueue('book', () async {
        saved = true;
      });
      await queue.waitFor('book');
      expect(saved, isTrue);
      await nextWrite;
      await failed;
    },
  );

  testWidgets(
    'local comic restores and debounces exact progress after decoding unknown-size image',
    (WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      const ComicReaderProgress initial = ComicReaderProgress(
        chapterId: 'chapter-1',
        imageId: 'image-1',
        imageFraction: .45,
      );
      final _MemoryComicStore store = _MemoryComicStore(initial);
      const _LocalComicSource source = _LocalComicSource();
      expect(source, isA<ComicReaderPreciseProgressDataSource>());
      final ComicReaderController controller = ComicReaderController();
      addTearDown(controller.dispose);

      Widget reader(Key key, {double topInset = 0}) => MaterialApp(
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: EdgeInsets.only(top: topInset)),
            child: ComicReaderView(
              key: key,
              bookId: 'local-book',
              dataSource: source,
              stateStore: store,
              controller: controller,
              chapterPreloadCount: 0,
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        reader(const ValueKey<String>('first'), topInset: 27),
      );
      await tester.pumpAndSettle();

      final Finder tile = find.byType(ComicProgressiveImageTile);
      expect(tile, findsOneWidget);
      expect(tester.getSize(tile).height, closeTo(1600, 1));
      expect(controller.snapshot.progress?.imageId, 'image-1');
      expect(controller.snapshot.progress?.imageFraction, closeTo(.45, .01));
      final Rect firstTileRect = tester.getRect(tile);
      final Rect firstViewportRect = tester.getRect(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
      );
      expect(
        firstTileRect.top + firstTileRect.height * .45,
        closeTo(firstViewportRect.top + 600 * .34, 2),
      );

      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byKey(
            const ValueKey<String>('comic-reader-content-surface'),
          ),
          matching: find.byType(Scrollable),
        ),
      );
      scrollable.position.jumpTo(scrollable.position.pixels + 120);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
      final double jumpedFraction =
          controller.snapshot.progress?.imageFraction ?? 0;
      expect(jumpedFraction, greaterThan(.45));

      await tester.drag(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
        const Offset(0, -100),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
      final double scrolledFraction =
          controller.snapshot.progress?.imageFraction ?? 0;
      expect(scrolledFraction, greaterThan(jumpedFraction));
      await tester.pump(const Duration(milliseconds: 900));
      expect(store.savedProgress?.imageId, 'image-1');
      expect(
        store.savedProgress?.imageFraction,
        closeTo(scrolledFraction, .02),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        reader(const ValueKey<String>('cold-reopen'), topInset: 0),
      );
      await tester.pumpAndSettle();
      expect(controller.snapshot.progress?.imageId, 'image-1');
      expect(
        controller.snapshot.progress?.imageFraction,
        closeTo(scrolledFraction, .02),
      );
      final Rect restoredTileRect = tester.getRect(tile);
      final Rect restoredViewportRect = tester.getRect(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
      );
      expect(
        restoredTileRect.top + restoredTileRect.height * scrolledFraction,
        closeTo(restoredViewportRect.top + 600 * .34, 2),
      );

      for (final double topInset in <double>[27, 0, 27, 0]) {
        await tester.pumpWidget(
          reader(const ValueKey<String>('cold-reopen'), topInset: topInset),
        );
        await tester.pumpAndSettle();
        expect(
          controller.snapshot.progress?.imageFraction,
          closeTo(scrolledFraction, .0001),
        );
        final Rect tileRect = tester.getRect(tile);
        final Rect viewportRect = tester.getRect(
          find.byKey(const ValueKey<String>('comic-reader-content-surface')),
        );
        expect(
          tileRect.top + tileRect.height * scrolledFraction,
          closeTo(viewportRect.top + 600 * .34, 2),
        );
      }
      for (final double height in <double>[520, 600, 540, 600]) {
        tester.view.physicalSize = Size(400, height);
        await tester.pumpAndSettle();
        expect(
          controller.snapshot.progress?.imageFraction,
          closeTo(scrolledFraction, .0001),
        );
        final Rect tileRect = tester.getRect(tile);
        final Rect viewportRect = tester.getRect(
          find.byKey(const ValueKey<String>('comic-reader-content-surface')),
        );
        expect(
          tileRect.top + tileRect.height * scrolledFraction,
          closeTo(viewportRect.top + viewportRect.height * .34, 2),
        );
      }
      await tester.pump(const Duration(milliseconds: 900));
      expect(
        store.savedProgress?.imageFraction,
        closeTo(scrolledFraction, .0001),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'pending exact restore survives inset changes and rapid exit before image decode',
    (WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(3840, 2160)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      const double savedFraction = .4491960032259;
      const ComicReaderProgress saved = ComicReaderProgress(
        chapterId: 'chapter-1',
        imageId: 'image-4',
        imageFraction: savedFraction,
      );
      final _MemoryComicStore store = _MemoryComicStore(saved);
      final Completer<void> imageBytesGate = Completer<void>();
      final _LocalComicSource source = _LocalComicSource(
        waitForImage: (_) => imageBytesGate.future,
        images: [
          for (var index = 0; index < 4; index++)
            ComicImageInfo(id: 'image-${index + 1}', index: index),
        ],
      );
      final ComicReaderController controller = ComicReaderController();
      addTearDown(controller.dispose);

      Widget reader(Key key, {required double topInset}) => MaterialApp(
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(padding: EdgeInsets.only(top: topInset)),
            child: ComicReaderView(
              key: key,
              bookId: 'local-book',
              dataSource: source,
              stateStore: store,
              controller: controller,
              chapterPreloadCount: 0,
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        reader(const ValueKey<String>('delayed-first'), topInset: 27),
      );
      for (var frame = 0; frame < 12 && !controller.snapshot.isReady; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(controller.snapshot.chapter?.id, 'chapter-1');
      expect(controller.snapshot.progress?.imageId, 'image-4');
      expect(
        controller.snapshot.progress?.imageFraction,
        closeTo(savedFraction, .000001),
      );

      // Change the status-bar inset while the restored image is still gated.
      await tester.pumpWidget(
        reader(const ValueKey<String>('delayed-first'), topInset: 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(controller.snapshot.progress?.imageId, 'image-4');
      expect(
        controller.snapshot.progress?.imageFraction,
        closeTo(savedFraction, .000001),
      );

      // Let the normal debounce fire and then leave before bytes are available.
      await tester.pump(const Duration(milliseconds: 900));
      expect(store.savedProgress?.imageId, 'image-4');
      expect(
        store.savedProgress?.imageFraction,
        closeTo(savedFraction, .000001),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(store.savedProgress?.imageId, 'image-4');
      expect(
        store.savedProgress?.imageFraction,
        closeTo(savedFraction, .000001),
      );

      imageBytesGate.complete();
      await tester.pumpWidget(
        reader(const ValueKey<String>('decoded-cold-reopen'), topInset: 0),
      );
      await tester.pumpAndSettle();
      final Finder restoredTile = find.byWidgetPredicate(
        (Widget widget) =>
            widget is ComicProgressiveImageTile && widget.image.id == 'image-4',
      );
      expect(restoredTile, findsOneWidget);
      final Rect tileRect = tester.getRect(restoredTile);
      final Rect viewportRect = tester.getRect(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
      );
      expect(tileRect.height, closeTo(1280 * 4, 2));
      expect(controller.snapshot.progress?.imageId, 'image-4');
      expect(
        controller.snapshot.progress?.imageFraction,
        closeTo(savedFraction, .000001),
      );
      expect(
        tileRect.top + tileRect.height * savedFraction,
        closeTo(viewportRect.top + viewportRect.height * .34, 3),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('late image heights preserve the restored reading point', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const saved = ComicReaderProgress(
      chapterId: 'chapter-1',
      imageId: 'image-2',
      imageFraction: .05,
    );
    final store = _MemoryComicStore(saved);
    final firstImage = Completer<void>();
    final targetImage = Completer<void>();
    final lastImage = Completer<void>();
    final imageGates = {
      'image-1': firstImage.future,
      'image-2': targetImage.future,
      'image-3': lastImage.future,
    };
    final source = _LocalComicSource(
      waitForImage: (id) => imageGates[id],
      images: const [
        ComicImageInfo(id: 'image-1', index: 0, width: 100, height: 100),
        ComicImageInfo(id: 'image-2', index: 1),
        ComicImageInfo(id: 'image-3', index: 2, width: 100, height: 700),
      ],
    );
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_gatedComicReader(source, store, controller));
    await tester.pumpAndSettle();

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    final targetTile = find.byWidgetPredicate(
      (widget) =>
          widget is ComicProgressiveImageTile &&
          widget.image.id == saved.imageId,
    );
    void expectReadingPoint() {
      final rect = tester.getRect(targetTile);
      expect(
        rect.top + rect.height * saved.imageFraction,
        closeTo(600 * .34, 1),
      );
    }

    expectReadingPoint();
    targetImage.complete();
    await tester.pumpAndSettle();
    expect(tester.getSize(targetTile).height, closeTo(1600, 1));
    expectReadingPoint();

    // One page expands by the same amount that another shrinks.
    final extent = position.maxScrollExtent;
    firstImage.complete();
    lastImage.complete();
    await tester.pumpAndSettle();
    expect(position.maxScrollExtent, closeTo(extent, .01));
    expectReadingPoint();
    expect(controller.snapshot.progress?.imageId, saved.imageId);
    expect(controller.snapshot.progress?.imageFraction, saved.imageFraction);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(store.savedProgress?.imageFraction, saved.imageFraction);
  });

  testWidgets(
    'slow earlier images leave a download slot for the resume image',
    (tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const saved = ComicReaderProgress(
        chapterId: 'chapter-1',
        imageId: 'image-6',
        imageFraction: .45,
      );
      final stalled = Completer<void>();
      final startedImages = <String>[];
      final source = _LocalComicSource(
        images: [
          for (var index = 0; index < 7; index++)
            ComicImageInfo(id: 'image-${index + 1}', index: index),
        ],
        waitForImage: (imageId) {
          startedImages.add(imageId);
          return imageId == saved.imageId ? null : stalled.future;
        },
      );
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _gatedComicReader(source, _MemoryComicStore(saved), controller),
      );
      await tester.pumpAndSettle();
      final resumeTile = find.byWidgetPredicate(
        (widget) =>
            widget is ComicProgressiveImageTile &&
            widget.image.id == saved.imageId,
      );
      expect(startedImages, contains(saved.imageId));
      expect(startedImages.take(2), [saved.imageId, 'image-7']);
      expect(tester.getSize(resumeTile).height, closeTo(1600, 1));
      expect(controller.snapshot.progress?.imageFraction, saved.imageFraction);

      stalled.complete();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'an image expanding at the chapter start keeps resume at the top',
    (tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryComicStore(null);
      final imageReady = Completer<void>();
      final source = _LocalComicSource(waitForImage: (_) => imageReady.future);
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_gatedComicReader(source, store, controller));
      await tester.pumpAndSettle();
      imageReady.complete();
      await tester.pumpAndSettle();

      final position = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(position.pixels, position.minScrollExtent);
      await tester.pump(const Duration(milliseconds: 900));
      expect(store.savedProgress?.imageFraction, 0);

      position.jumpTo(400);
      await tester.pump(const Duration(milliseconds: 900));
      expect(store.savedProgress?.imageFraction, greaterThan(0));
      position.jumpTo(position.minScrollExtent);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(store.savedProgress?.imageFraction, 0);

      await tester.pumpWidget(_gatedComicReader(source, store, controller));
      await tester.pumpAndSettle();
      final reopened = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      expect(reopened.pixels, reopened.minScrollExtent);
    },
  );

  testWidgets('a reopened comic waits for the position saved on exit', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _SlowComicStore(
      const ComicReaderProgress(
        chapterId: 'chapter-1',
        imageId: 'image-1',
        imageFraction: .2,
      ),
    );
    const source = _LocalComicSource();
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_gatedComicReader(source, store, controller));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    position.jumpTo(position.pixels + 320);
    await tester.pump(const Duration(milliseconds: 100));
    final moved = controller.snapshot.progress!.imageFraction;
    expect(moved, greaterThan(.2));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(store.writeStarted, isTrue);
    final reopened = ComicReaderController();
    addTearDown(reopened.dispose);
    await tester.pumpWidget(_gatedComicReader(source, store, reopened));
    await tester.pumpAndSettle();
    final beforeWrite = reopened.snapshot.progress;

    store.finishWrite();
    await tester.pumpAndSettle();
    expect(beforeWrite, isNull);
    expect(reopened.snapshot.progress?.imageFraction, closeTo(moved, .0001));
  });

  testWidgets('the end of a short viewport records the final image', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 150)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const source = _LocalComicSource(
      images: [
        ComicImageInfo(id: 'image-1', index: 0),
        ComicImageInfo(id: 'image-2', index: 1),
      ],
    );
    final store = _MemoryComicStore(null);
    final controller = ComicReaderController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_gatedComicReader(source, store, controller));
    await tester.pumpAndSettle();

    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    expect(position.pixels, position.minScrollExtent);
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(store.savedProgress?.imageId, 'image-2');
    expect(store.savedProgress?.imageFraction, 1);
  });

  testWidgets(
    'scrolling before a restored image loads saves the new position',
    (tester) async {
      tester.view
        ..physicalSize = const Size(400, 600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = _MemoryComicStore(
        const ComicReaderProgress(
          chapterId: 'chapter-1',
          imageId: 'image-2',
          imageFraction: .45,
        ),
      );
      final targetImage = Completer<void>();
      final source = _LocalComicSource(
        waitForImage: (id) => id == 'image-2' ? targetImage.future : null,
        images: const [
          ComicImageInfo(id: 'image-1', index: 0),
          ComicImageInfo(id: 'image-2', index: 1),
          ComicImageInfo(id: 'image-3', index: 2),
        ],
      );
      final controller = ComicReaderController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_gatedComicReader(source, store, controller));
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const ValueKey<String>('comic-reader-content-surface')),
        const Offset(0, -140),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 900));
      expect(store.savedProgress?.imageId, 'image-2');
      final fraction = store.savedProgress!.imageFraction;
      expect(fraction, greaterThan(.6));

      targetImage.complete();
      await tester.pumpAndSettle();
      final targetTile = find.byWidgetPredicate(
        (widget) =>
            widget is ComicProgressiveImageTile && widget.image.id == 'image-2',
      );
      final rect = tester.getRect(targetTile);
      expect(rect.top + rect.height * fraction, closeTo(600 * .34, 1));
      expect(
        controller.snapshot.progress?.imageFraction,
        closeTo(fraction, .001),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(store.savedProgress?.imageFraction, closeTo(fraction, .001));
    },
  );

  testWidgets(
    'comic sources without stable progress support save the chapter start',
    (WidgetTester tester) async {
      const ComicReaderProgress savedAtImage = ComicReaderProgress(
        chapterId: 'chapter-1',
        imageId: 'image-1',
        imageFraction: .45,
      );
      final _MemoryComicStore store = _MemoryComicStore(savedAtImage);
      final ComicReaderController controller = ComicReaderController();
      addTearDown(controller.dispose);
      expect(
        const _BaseComicSource(),
        isNot(isA<ComicReaderPreciseProgressDataSource>()),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderView(
            bookId: 'remote-book',
            dataSource: const _BaseComicSource(),
            stateStore: store,
            controller: controller,
            chapterPreloadCount: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(store.savedProgress?.imageFraction, 0);
    },
  );
}

Widget _gatedComicReader(
  ComicReaderDataSource source,
  ComicReaderStateStore store,
  ComicReaderController controller,
) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: ComicReaderView(
    bookId: 'book',
    dataSource: source,
    stateStore: store,
    controller: controller,
    chapterPreloadCount: 0,
  ),
);

class _BaseComicSource implements ComicReaderDataSource {
  const _BaseComicSource();

  static final Uint8List _imageBytes = Uint8List.fromList(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAGQAAAGQCAIAAADX9FK4AAADRElEQVR4nO3SMRHAMBADQTsIAydgDSYU/gp3u7WqG+3zvYuZZ7hDrMazArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxxLrDswKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArHEusOzArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKxArECsQKx1twPpDAExH2uY50AAAAASUVORK5CYII=',
    ),
  );

  @override
  Future<ComicBookInfo> loadBookInfo(String bookId) async =>
      ComicBookInfo(id: bookId, title: '本地样本');

  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 50,
  }) async => ComicChapterCatalogPage(
    items: <ComicChapterInfo>[
      ComicChapterInfo(id: 'chapter-1', title: '第一章', index: 0, imageCount: 1),
    ],
    total: 1,
    hasMore: false,
  );

  @override
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index) async =>
      const ComicChapterInfo(
        id: 'chapter-1',
        title: '第一章',
        index: 0,
        imageCount: 1,
      );

  @override
  Future<ComicChapterContent> loadChapterContent(
    String bookId,
    String chapterId,
  ) async => ComicChapterContent(
    chapterId: chapterId,
    title: '第一章',
    images: const <ComicImageInfo>[ComicImageInfo(id: 'image-1', index: 0)],
  );

  @override
  Future<Uint8List> loadImageBytes(
    String bookId,
    String chapterId,
    String imageId,
  ) async => Uint8List.fromList(_imageBytes);
}

class _LocalComicSource extends _BaseComicSource
    implements ComicReaderPreciseProgressDataSource {
  const _LocalComicSource({
    this.waitForImage,
    this.images = const [ComicImageInfo(id: 'image-1', index: 0)],
  });
  final Future<void>? Function(String imageId)? waitForImage;
  final List<ComicImageInfo> images;

  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 50,
  }) async => ComicChapterCatalogPage(
    items: [await loadChapterAtIndex(bookId, 0)],
    total: 1,
    hasMore: false,
  );

  @override
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index) async =>
      ComicChapterInfo(
        id: 'chapter-1',
        title: '第一章',
        index: 0,
        imageCount: images.length,
      );

  @override
  Future<ComicChapterContent> loadChapterContent(
    String bookId,
    String chapterId,
  ) async =>
      ComicChapterContent(chapterId: chapterId, title: '第一章', images: images);

  @override
  Future<Uint8List> loadImageBytes(
    String bookId,
    String chapterId,
    String imageId,
  ) async {
    await waitForImage?.call(imageId);
    return super.loadImageBytes(bookId, chapterId, imageId);
  }
}

class _MemoryComicStore implements ComicReaderStateStore {
  _MemoryComicStore(this.savedProgress);

  ComicReaderProgress? savedProgress;

  @override
  Future<ComicReaderProgress?> loadProgress(String bookId) async =>
      savedProgress;

  @override
  Future<void> saveProgress(String bookId, ComicReaderProgress progress) async {
    savedProgress = progress;
  }

  @override
  Future<ComicReaderPreferences?> loadPreferences() async =>
      const ComicReaderPreferences(keepScreenOn: false);

  @override
  Future<void> savePreferences(ComicReaderPreferences preferences) async {}

  @override
  Future<List<ComicReaderBookmark>> loadBookmarks(String bookId) async =>
      const <ComicReaderBookmark>[];

  @override
  Future<void> addBookmark(ComicReaderBookmark bookmark) async {}

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}
}

class _SlowComicStore extends _MemoryComicStore {
  _SlowComicStore(super.savedProgress);

  final _write = Completer<void>();
  bool writeStarted = false;

  void finishWrite() => _write.complete();

  @override
  Future<void> saveProgress(String bookId, ComicReaderProgress progress) async {
    writeStarted = true;
    await _write.future;
    await super.saveProgress(bookId, progress);
  }
}
