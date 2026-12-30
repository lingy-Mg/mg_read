import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';
import 'package:novel_reader_ui/src/platform/reader_platform.dart';

void main() {
  test(
    'uses a compact default top margin without rewriting explicit values',
    () {
      expect(TextReaderPreferences.defaults.topPadding, 8);
      expect(
        const TextReaderPreferences(topPadding: 24).normalized().topPadding,
        24,
      );
      expect(
        const TextReaderPreferences(topPadding: 40).normalized().topPadding,
        40,
      );
      expect(
        const TextReaderPreferences(topPadding: 64).normalized().topPadding,
        64,
      );
    },
  );

  test('preserves zero spacing and margins as the no-distance option', () {
    const TextReaderPreferences preferences = TextReaderPreferences(
      paragraphSpacing: 0,
      horizontalPadding: 0,
      topPadding: 0,
      bottomPadding: 0,
    );
    final TextReaderPreferences normalized = preferences.normalized();

    expect(normalized.paragraphSpacing, 0);
    expect(normalized.horizontalPadding, 0);
    expect(normalized.topPadding, 0);
    expect(normalized.bottomPadding, 0);
  });

  test('keeps arbitrary font sizes within the supported continuous range', () {
    expect(
      const TextReaderPreferences(fontSize: 23.5).normalized().fontSize,
      23.5,
    );
    expect(const TextReaderPreferences(fontSize: 12).normalized().fontSize, 16);
    expect(const TextReaderPreferences(fontSize: 40).normalized().fontSize, 32);
  });

  test(
    'enables common page-turn shortcuts by default and can disable them',
    () {
      expect(TextReaderPreferences.defaults.pageTurnShortcuts, isTrue);
      expect(
        TextReaderPreferences.defaults
            .copyWith(pageTurnShortcuts: false)
            .pageTurnShortcuts,
        isFalse,
      );
    },
  );

  test('defaults display brightness to the system and keeps manual values', () {
    expect(
      TextReaderPreferences.defaults.brightnessMode,
      ReaderBrightnessMode.system,
    );
    expect(
      TextReaderPreferences.defaults.normalized(),
      TextReaderPreferences.defaults,
    );
    expect(
      const TextReaderPreferences(
        brightness: .01,
        brightnessMode: ReaderBrightnessMode.manual,
      ).normalized(),
      const TextReaderPreferences(
        brightness: .05,
        brightnessMode: ReaderBrightnessMode.manual,
      ),
    );
  });

  testWidgets(
    'changing brightness and paper preserves the exact scroll offset',
    (tester) async {
      final controller = TextReaderController();
      final store = _MemoryStore(
        const TextReaderPreferences(
          navigationMode: ReaderNavigationMode.verticalScroll,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TextReaderView(
            bookId: 'vertical-preview',
            controller: controller,
            dataSource: const _ThemeDataSource(paragraphCount: 70),
            stateStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final body = find.byKey(const ValueKey('reader-content-surface'));
      final scroll = find.descendant(
        of: body,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scroll).position;
      position.jumpTo(413);
      await tester.pumpAndSettle();
      await controller.showControls();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reader-toolbar-settings')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('reader-settings-brightness-slider')),
      );
      await tester.pumpAndSettle();
      expect(store.preferences.brightnessMode, ReaderBrightnessMode.manual);
      expect(position.pixels, closeTo(413, .1));
      await tester.tap(find.byKey(const ValueKey('reader-settings-paper')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('流云'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(store.preferences.background, ReaderBackgroundPreset.clouds);
      expect(
        tester.state<ScrollableState>(scroll).position.pixels,
        closeTo(413, .1),
      );
    },
  );

  testWidgets('landscape scrolls one column under a fixed settings header', (
    tester,
  ) async {
    const viewport = Size(640, 300);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextReaderController();
    final store = _MemoryStore(TextReaderPreferences.defaults);
    await tester.pumpWidget(_reader(store, controller));
    await tester.pumpAndSettle();
    await controller.showControls();
    await tester.pumpAndSettle();
    final settings = find.byKey(const Key('reader-toolbar-settings'));
    await tester.tap(settings);
    await tester.pumpAndSettle();

    expect(settings, findsNothing);
    expect(find.text('自动阅读').hitTestable(), findsOneWidget);
    final brightness = find.byKey(
      const ValueKey('reader-settings-brightness-slider'),
    );
    expect(brightness.hitTestable(), findsOneWidget);
    final close = find.byKey(const ValueKey('reader-settings-done'));
    expect(close.hitTestable(), findsOneWidget);
    final headerButton = tester.getRect(close);
    expect(headerButton.top, greaterThanOrEqualTo(viewport.height * .1));
    final size = find.byKey(const ValueKey('reader-settings-font-size-value'));
    final paging = find.text('无动画');
    final paper = find.byKey(const ValueKey('reader-settings-paper'));
    final more = find.text('更多');
    expect(
      tester.getCenter(size).dy,
      greaterThan(tester.getCenter(brightness).dy),
    );
    expect(tester.getCenter(paging).dy, greaterThan(tester.getCenter(size).dy));
    expect(
      tester.getCenter(paper).dy,
      greaterThan(tester.getCenter(paging).dy),
    );
    expect(more.hitTestable(), findsNothing);
    await tester.drag(paging, const Offset(0, -220));
    await tester.pumpAndSettle();
    expect(tester.getRect(close), headerButton);
    expect(close.hitTestable(), findsOneWidget);
    expect(find.text('自动阅读').hitTestable(), findsOneWidget);
    expect(find.text('远景').hitTestable(), findsOneWidget);
    expect(find.text('排版').hitTestable(), findsOneWidget);
    expect(more.hitTestable(), findsOneWidget);
    await tester.ensureVisible(paper);
    await tester.pumpAndSettle();
    await tester.tap(paper);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('远景'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('远景'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Back from the paper picker keeps the previous scroll position.
    expect(more.hitTestable(), findsOneWidget);
    expect(tester.getRect(close), headerButton);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('自动阅读速度'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsNothing);
    expect(brightness, findsNothing);
    await controller.showControls();
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsOneWidget);
    expect(
      store.preferences.background,
      ReaderBackgroundPreset.distantLandscape,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('one tap starts auto-reading without leaving menus on screen', (
    tester,
  ) async {
    final controller = TextReaderController();
    await tester.pumpWidget(
      _reader(_MemoryStore(TextReaderPreferences.defaults), controller),
    );
    await tester.pumpAndSettle();
    await controller.showControls();
    await tester.pumpAndSettle();
    final settings = find.byKey(const Key('reader-toolbar-settings'));
    await tester.tap(settings);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动阅读'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(controller.snapshot.isAutoReading, isTrue);
    expect(settings.hitTestable(), findsNothing);
    expect(
      find.byKey(const ValueKey('reader-settings-brightness-slider')),
      findsNothing,
    );
    await controller.stopAutoReading();
    await tester.pumpAndSettle();
  });

  testWidgets('labels the bottom margin and page footer debug regions', (
    WidgetTester tester,
  ) async {
    final TextReaderController controller = TextReaderController();
    await tester.pumpWidget(
      _reader(
        _MemoryStore(const TextReaderPreferences(bottomPadding: 40)),
        controller,
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    await controller.showControls();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-toolbar-settings')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更多'));
    await tester.pumpAndSettle();
    expect(find.text('排版调试模式'), findsNothing);
    await tester.tap(find.text('高级选项'));
    await tester.pumpAndSettle();

    final Finder debugMode = find.ancestor(
      of: find.text('排版调试模式'),
      matching: find.byType(SwitchListTile),
    );
    await tester.tap(
      find.descendant(of: debugMode, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(find.text('底部边距 40 px'), findsOneWidget);
    expect(find.text('页脚叠加层 bottom 10 px'), findsOneWidget);
  });

  testWidgets(
    'places default text content eight dp after the Android safe area',
    (WidgetTester tester) async {
      final TextReaderController controller = TextReaderController();
      await tester.pumpWidget(
        MaterialApp(
          builder: (BuildContext context, Widget? child) {
            final MediaQueryData mediaQuery = MediaQuery.of(context);
            return MediaQuery(
              data: mediaQuery.copyWith(
                padding: const EdgeInsets.only(top: 24),
                viewPadding: const EdgeInsets.only(top: 24),
              ),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: TextReaderView(
            bookId: 'top-margin-book',
            controller: controller,
            dataSource: const _ThemeDataSource(),
            stateStore: _MemoryStore(TextReaderPreferences.defaults),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(find.text('第一章').first).dy, 32);
    },
  );

  test('normalizes legacy and night last-theme values safely', () {
    expect(
      const TextReaderPreferences(
        theme: ReaderThemePreset.eyeCare,
      ).normalized().lastNonNightTheme,
      ReaderThemePreset.eyeCare,
    );
    expect(
      const TextReaderPreferences(
        theme: ReaderThemePreset.night,
      ).normalized().lastNonNightTheme,
      ReaderThemePreset.day,
    );
    expect(
      const TextReaderPreferences(
        theme: ReaderThemePreset.eyeCare,
        lastNightTheme: ReaderThemePreset.deepNight,
      ).normalized().lastNightTheme,
      ReaderThemePreset.deepNight,
    );
    expect(
      const TextReaderPreferences(
        theme: ReaderThemePreset.deepNight,
      ).normalized().lastNightTheme,
      ReaderThemePreset.deepNight,
    );
    expect(
      const TextReaderPreferences(
        theme: ReaderThemePreset.eyeCare,
        lastNightTheme: ReaderThemePreset.eyeCare,
      ).normalized().lastNightTheme,
      ReaderThemePreset.night,
    );
    expect(
      const TextReaderPreferences(
        theme: ReaderThemePreset.night,
        lastNonNightTheme: ReaderThemePreset.deepNight,
      ).normalized().lastNonNightTheme,
      ReaderThemePreset.day,
    );
    for (final ReaderThemePreset theme in <ReaderThemePreset>[
      ReaderThemePreset.oled,
      ReaderThemePreset.midnight,
      ReaderThemePreset.forestNight,
    ]) {
      expect(
        TextReaderPreferences(theme: theme).normalized().lastNonNightTheme,
        ReaderThemePreset.day,
      );
    }
  });

  testWidgets('restores the last non-night theme after a reader re-entry', (
    WidgetTester tester,
  ) async {
    final _MemoryStore store = _MemoryStore(
      const TextReaderPreferences(theme: ReaderThemePreset.eyeCare),
    );
    final TextReaderController firstController = TextReaderController();
    await tester.pumpWidget(_reader(store, firstController));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    await firstController.showControls();
    await tester.pump();
    await tester.tap(find.byKey(const Key('reader-toolbar-night-theme')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(store.preferences.theme, ReaderThemePreset.night);
    expect(store.preferences.lastNonNightTheme, ReaderThemePreset.eyeCare);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    final TextReaderController secondController = TextReaderController();
    await tester.pumpWidget(_reader(store, secondController));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    await secondController.showControls();
    await tester.pump();
    await tester.tap(find.byKey(const Key('reader-toolbar-night-theme')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(store.preferences.theme, ReaderThemePreset.eyeCare);
    expect(store.preferences.lastNonNightTheme, ReaderThemePreset.eyeCare);
  });

  testWidgets('toggles to the last selected night theme from the reader bar', (
    WidgetTester tester,
  ) async {
    final _MemoryStore store = _MemoryStore(
      const TextReaderPreferences(lastNightTheme: ReaderThemePreset.deepNight),
    );
    final TextReaderController controller = TextReaderController();
    await tester.pumpWidget(_reader(store, controller));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
    await controller.showControls();
    await tester.pump();

    await tester.tap(find.byKey(const Key('reader-toolbar-night-theme')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(store.preferences.theme, ReaderThemePreset.deepNight);
    expect(find.text('日间'), findsOneWidget);

    await tester.tap(find.byKey(const Key('reader-toolbar-night-theme')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(store.preferences.theme, ReaderThemePreset.day);
    expect(find.text('夜间'), findsOneWidget);
  });

  testWidgets(
    'center tap exits immersive mode before settings and restores the preference',
    (WidgetTester tester) async {
      final ReaderPlatform previousPlatform = ReaderPlatform.instance;
      final _RecordingReaderPlatform platform = _RecordingReaderPlatform();
      ReaderPlatform.instance = platform;
      try {
        // The coordinator is process-global; establish a known platform state
        // so this regression remains independent of earlier widget tests.
        final Object testHolder = Object();
        await ScreenAwakeCoordinator.instance.acquire(
          testHolder,
          keepScreenOn: false,
          immersiveMode: true,
        );
        await ScreenAwakeCoordinator.instance.release(testHolder);
        platform.requests.clear();
        final _MemoryStore store = _MemoryStore(
          const TextReaderPreferences(keepScreenOn: false, immersiveMode: true),
        );
        final TextReaderController controller = TextReaderController();
        await tester.pumpWidget(_reader(store, controller));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('reader-content-surface')),
        );
        await tester.pumpAndSettle();

        final int immersiveRequest = platform.requests.lastIndexOf('0/1');
        expect(
          immersiveRequest,
          greaterThanOrEqualTo(0),
          reason: platform.requests.toString(),
        );

        await tester.tap(find.byKey(const Key('reader-toolbar-settings')));
        await tester.pumpAndSettle();
        final int settingsExit = platform.requests.lastIndexOf('0/0');
        expect(settingsExit, greaterThan(immersiveRequest));
        expect(
          platform.requests.where((String request) => request == '0/0').length,
          1,
        );
        expect(store.preferences.immersiveMode, isTrue);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await controller.hideControls();
        await tester.pumpAndSettle();
        expect(platform.requests.lastIndexOf('0/1'), greaterThan(settingsExit));
        expect(store.preferences.immersiveMode, isTrue);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        ReaderPlatform.instance = previousPlatform;
      }
    },
  );
}

Widget _reader(_MemoryStore store, TextReaderController controller) =>
    MaterialApp(
      home: TextReaderView(
        bookId: 'theme-book',
        controller: controller,
        dataSource: const _ThemeDataSource(),
        stateStore: store,
      ),
    );

final class _MemoryStore implements TextReaderStateStore {
  _MemoryStore(this.preferences);

  TextReaderPreferences preferences;

  @override
  Future<TextReaderPreferences?> loadPreferences() async => preferences;

  @override
  Future<void> savePreferences(TextReaderPreferences value) async {
    preferences = value;
  }

  @override
  Future<List<ReaderBookmark>> loadBookmarks(String bookId) async =>
      const <ReaderBookmark>[];

  @override
  Future<void> addBookmark(ReaderBookmark bookmark) async {}

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}

  @override
  Future<ReaderProgress?> loadProgress(String bookId) async => null;

  @override
  Future<void> saveProgress(String bookId, ReaderProgress progress) async {}
}

final class _RecordingReaderPlatform extends ReaderPlatform {
  final List<String> requests = <String>[];

  @override
  Future<ReaderPlatformCapabilities> capabilities() async =>
      const ReaderPlatformCapabilities(keepScreenOn: true, immersiveMode: true);

  @override
  Future<void> setReaderSystemUi({
    required bool keepScreenOn,
    required bool immersiveMode,
    bool allowScreenDimming = false,
  }) async {
    requests.add('${keepScreenOn ? 1 : 0}/${immersiveMode ? 1 : 0}');
  }
}

final class _ThemeDataSource implements TextReaderDataSource {
  const _ThemeDataSource({this.paragraphCount = 1});
  final int paragraphCount;

  static const _chapter = ReaderChapterInfo(
    id: 'chapter-1',
    index: 0,
    title: '第一章',
  );

  @override
  Future<ReaderBookInfo> loadBookInfo(String bookId) async =>
      ReaderBookInfo(id: bookId, title: '主题测试');

  @override
  Future<ChapterCatalogPage> loadChapterCatalog(
    String bookId, {
    String? cursor,
    int pageSize = 100,
  }) async => ChapterCatalogPage(
    items: const <ReaderChapterInfo>[_chapter],
    total: 1,
    hasMore: false,
  );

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
    chapterId: 'chapter-1',
    title: '第一章',
    paragraphs: <TextParagraph>[
      for (var i = 1; i <= paragraphCount; i++)
        TextParagraph(id: 'paragraph-$i', text: '正文'),
    ],
  );
}
