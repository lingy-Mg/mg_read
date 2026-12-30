import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';

void main() {
  testWidgets('repeated catalog done closes only the panel above the novel', (
    tester,
  ) async {
    final controller = TextReaderController();
    addTearDown(controller.dispose);
    final observer = _ToolbarObserver(() {});
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(body: Text('作品详情')),
        initialRoute: '/read',
        routes: {
          '/read': (_) => TextReaderView(
            bookId: 'catalog',
            dataSource: _DelayedToolbarChapterDataSource(2),
            stateStore: const _ToolbarChapterStateStore(),
            controller: controller,
            observer: observer,
          ),
        },
      ),
    );
    await _pumpUntil(tester, () => controller.snapshot.isReady);
    await controller.showControls();
    await tester.pumpAndSettle();
    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle();
    final done = tester
        .widget<TextButton>(find.byKey(const ValueKey('reader-library-done')))
        .onPressed!;
    done();
    done();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(TextReaderView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('作品详情'), findsOneWidget);
    expect(observer.exits, 0);
  });

  for (final back in [false, true]) {
    testWidgets(
      back
          ? 'leaving the reader during immersive settings preparation cannot reopen the sheet'
          : 'cancelling pending immersive settings keeps the book and its toolbar',
      (tester) async {
        final previous = ReaderPlatform.instance;
        final platform = _DelayedSystemBars();
        ReaderPlatform.instance = platform;
        final controller = TextReaderController();
        try {
          // The coordinator spans tests. Finish a real transition on this
          // test's clock before delaying the reader's own restore request.
          final holder = Object();
          try {
            await ScreenAwakeCoordinator.instance.acquire(
              holder,
              keepScreenOn: false,
              immersiveMode: true,
            );
          } finally {
            await ScreenAwakeCoordinator.instance.release(holder);
          }
          platform.delayRestore = true;
          await tester.pumpWidget(
            MaterialApp(
              home: const Scaffold(body: Text('作品详情')),
              initialRoute: '/read',
              routes: {
                '/read': (_) => TextReaderView(
                  bookId: 'immersive',
                  dataSource: _DelayedToolbarChapterDataSource(2),
                  stateStore: const _ToolbarChapterStateStore(
                    preferences: TextReaderPreferences(
                      keepScreenOn: false,
                      immersiveMode: true,
                    ),
                  ),
                  controller: controller,
                ),
              },
            ),
          );
          await _pumpUntil(tester, () => controller.snapshot.isReady);
          await tester.pumpAndSettle();
          await controller.showControls();
          await tester.pumpAndSettle();
          final settings = find.byKey(const Key('reader-toolbar-settings'));
          await tester.tap(settings);
          await tester.pump();
          if (back) {
            await tester.binding.handlePopRoute();
            await tester.pump();
            platform.restore.complete();
            await tester.pumpAndSettle();
            expect(find.text('作品详情'), findsOneWidget);
            expect(find.byType(BottomSheet), findsNothing);
            return;
          }
          await tester.tap(
            find.byKey(const Key('reader-settings-interaction-lock')),
          );
          await tester.pumpAndSettle();
          platform.restore.complete();
          await tester.pumpAndSettle();
          expect(find.byType(TextReaderView), findsOneWidget);
          expect(find.byType(BottomSheet), findsNothing);
          expect(settings.hitTestable(), findsOneWidget);
          await tester.tap(settings);
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(settings.hitTestable(), findsOneWidget);
        } finally {
          if (!platform.restore.isCompleted) platform.restore.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          controller.dispose();
          ReaderPlatform.instance = previous;
        }
      },
    );
  }

  testWidgets(
    'TV novel gives arrows and OK to visible controls, then returns to reading',
    (tester) async {
      final controller = TextReaderController();
      final navigator = GlobalKey<NavigatorState>();
      final observer = _ToolbarObserver(() => navigator.currentState!.pop());
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('书架')),
          initialRoute: '/read',
          routes: {
            '/read': (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(navigationMode: NavigationMode.directional),
              child: Scaffold(
                body: TextReaderView(
                  bookId: 'remote',
                  dataSource: _DelayedToolbarChapterDataSource(2),
                  stateStore: const _ToolbarChapterStateStore(),
                  controller: controller,
                  observer: observer,
                ),
              ),
            ),
          },
        ),
      );
      await _pumpUntil(tester, () => controller.snapshot.chapter?.index == 1);
      await tester.pumpAndSettle();
      final reading = FocusManager.instance.primaryFocus;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
      await tester.pumpAndSettle();
      expect(controller.snapshot.controlsVisible, isTrue);
      final back = Focus.of(
        tester.element(find.byIcon(Icons.arrow_back_ios_new_rounded)),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(back.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(back.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
      expect(controller.snapshot.chapter?.index, 1);
      expect(controller.snapshot.controlsVisible, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(observer.exits, 0);
      expect(controller.snapshot.controlsVisible, isFalse);
      expect(FocusManager.instance.primaryFocus, same(reading));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(observer.exits, 1);
      expect(find.text('书架'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  for (final scenario in <_ToolbarChapterScenario>[
    const _ToolbarChapterScenario(
      name: 'next',
      targetIndex: 2,
      buttonKey: 'reader-toolbar-next-chapter',
    ),
    const _ToolbarChapterScenario(
      name: 'previous',
      targetIndex: 0,
      buttonKey: 'reader-toolbar-previous-chapter',
    ),
  ]) {
    testWidgets(
      'toolbar ${scenario.name} chapter closes controls and shows loading',
      (WidgetTester tester) async {
        final _DelayedToolbarChapterDataSource dataSource =
            _DelayedToolbarChapterDataSource(scenario.targetIndex);
        final TextReaderController controller = TextReaderController();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TextReaderView(
                bookId: 'toolbar-${scenario.name}-chapter-book',
                controller: controller,
                dataSource: dataSource,
                stateStore: const _ToolbarChapterStateStore(),
              ),
            ),
          ),
        );
        final Finder readerSurface = find.byKey(
          const ValueKey<String>('reader-content-surface'),
        );
        await _pumpUntil(
          tester,
          () =>
              controller.snapshot.chapter?.index == 1 &&
              readerSurface.evaluate().isNotEmpty,
        );
        await dataSource.primeTargetMiss();

        await tester.tapAt(tester.getCenter(readerSurface));
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(
            const ValueKey<String>('reader-controls-interaction-lock'),
          ),
          findsOneWidget,
        );

        expect(
          find.byKey(const ValueKey('reader-book-progress-label')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Slider>(find.byType(Slider).first)
              .semanticFormatterCallback!(0.5),
          contains('全书 50.0%'),
        );
        await tester.tap(find.byKey(ValueKey<String>(scenario.buttonKey)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(
            const ValueKey<String>('reader-controls-interaction-lock'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('reader-chapter-loading-mask')),
          findsOneWidget,
        );
        expect(find.text('正在加载章节…'), findsOneWidget);

        dataSource.completeTarget();
        await _pumpUntil(
          tester,
          () => controller.snapshot.chapter?.index == scenario.targetIndex,
        );
        expect(
          find.byKey(const ValueKey<String>('reader-chapter-loading-mask')),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 16));
        controller.dispose();
      },
    );
  }
}

final class _DelayedSystemBars extends ReaderPlatform {
  final restore = Completer<void>();
  bool delayRestore = false;

  @override
  Future<ReaderPlatformCapabilities> capabilities() async =>
      const ReaderPlatformCapabilities(immersiveMode: true);

  @override
  Future<void> setReaderSystemUi({
    required bool keepScreenOn,
    required bool immersiveMode,
    bool allowScreenDimming = false,
  }) async {
    if (!immersiveMode && delayRestore) await restore.future;
  }
}

class _ToolbarObserver extends ReaderObserver {
  _ToolbarObserver(this.close);
  final VoidCallback close;
  int exits = 0;

  @override
  void onExitRequested(ReaderProgress? progress) {
    exits++;
    close();
  }
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 80 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(condition(), isTrue);
}

final class _ToolbarChapterScenario {
  const _ToolbarChapterScenario({
    required this.name,
    required this.targetIndex,
    required this.buttonKey,
  });

  final String name;
  final int targetIndex;
  final String buttonKey;
}

final class _DelayedToolbarChapterDataSource implements TextReaderDataSource {
  _DelayedToolbarChapterDataSource(this.targetIndex);

  static const List<ReaderChapterInfo> _chapters = <ReaderChapterInfo>[
    ReaderChapterInfo(id: 'chapter-1', title: '第一章', index: 0),
    ReaderChapterInfo(id: 'chapter-2', title: '第二章', index: 1),
    ReaderChapterInfo(id: 'chapter-3', title: '第三章', index: 2),
  ];

  final int targetIndex;
  final Completer<TextChapterContent> _target = Completer<TextChapterContent>();
  int _targetAttempts = 0;

  Future<void> primeTargetMiss() async {
    if (_targetAttempts > 0) return;
    try {
      await loadChapterContent('toolbar-prime-book', _chapters[targetIndex].id);
    } on ReaderFailure {
      // The first miss models an unavailable adjacent chapter. The toolbar
      // action below owns the visible retry and its loading state.
    }
  }

  void completeTarget() {
    if (_target.isCompleted) return;
    _target.complete(_contentFor(targetIndex));
  }

  @override
  Future<ReaderBookInfo> loadBookInfo(String bookId) async => ReaderBookInfo(
    id: bookId,
    title: '工具栏跨章测试书',
    chapterCount: _chapters.length,
  );

  @override
  Future<ChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 100,
  }) async => ChapterCatalogPage(
    items: _chapters,
    total: _chapters.length,
    hasMore: false,
  );

  @override
  Future<ReaderChapterInfo> loadChapterAtIndex(
    String bookId,
    int index,
  ) async => _chapters[index];

  @override
  Future<TextChapterContent> loadChapterContent(
    String bookId,
    String chapterId,
  ) {
    final int index = _chapters.indexWhere(
      (ReaderChapterInfo chapter) => chapter.id == chapterId,
    );
    if (index == targetIndex) {
      _targetAttempts++;
      if (_targetAttempts == 1) {
        return Future<TextChapterContent>.error(
          const ReaderFailure(ReaderFailureKind.data, '模拟相邻预取尚未取得章节'),
        );
      }
      return _target.future;
    }
    return Future<TextChapterContent>.value(_contentFor(index));
  }

  TextChapterContent _contentFor(int index) => TextChapterContent(
    chapterId: _chapters[index].id,
    title: _chapters[index].title,
    paragraphs: <TextParagraph>[
      TextParagraph(id: 'paragraph-${index + 1}', text: '第 ${index + 1} 章正文。'),
    ],
  );
}

final class _ToolbarChapterStateStore implements TextReaderStateStore {
  const _ToolbarChapterStateStore({this.preferences});

  final TextReaderPreferences? preferences;

  @override
  Future<List<ReaderBookmark>> loadBookmarks(String bookId) async =>
      const <ReaderBookmark>[];

  @override
  Future<TextReaderPreferences?> loadPreferences() async => preferences;

  @override
  Future<ReaderProgress?> loadProgress(String bookId) async =>
      const ReaderProgress(
        chapterId: 'chapter-2',
        paragraphId: 'paragraph-2',
        chapterIndex: 1,
      );

  @override
  Future<void> addBookmark(ReaderBookmark bookmark) async {}

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}

  @override
  Future<void> savePreferences(TextReaderPreferences preferences) async {}

  @override
  Future<void> saveProgress(String bookId, ReaderProgress progress) async {}
}
