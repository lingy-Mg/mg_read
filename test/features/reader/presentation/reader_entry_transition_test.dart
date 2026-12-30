/// 阅读器入场承载层测试。
///
/// 职责：
/// - 验证首帧、慢加载、失败、返回与减少动态效果的宿主交接。
/// - 只通过 Widget Finder 和公开阅读器契约驱动会话。
///
/// 注意：
/// - 测试不依赖真实 Runtime、网络、正文持久化或平台动画时钟。
///
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/presentation/reader_destination_page.dart';
import 'package:mg_read/features/reader/presentation/reader_entry_transition.dart';
import 'package:mg_read/features/reader/presentation/reader_host_page.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

import '../../../core/diagnostics/diagnostics_testkit.dart';
import '../../../support/visual_evidence.dart';

part 'reader_visual_evidence_part.dart';
part 'reader_snack_bar_isolation_part.dart';

void main() {
  _registerReaderSnackBarIsolation();
  for (final comic in [false, true]) {
    for (final action in ['system', 'toolbar', 'escape']) {
      testWidgets('${comic ? 'comic' : 'novel'} $action back closes only the reader above a discovery detail', (tester) async {
        final textObserver = _RecordingObserver();
        final comicObserver = _RecordingComicObserver();
        final request = comic
            ? _comicRequest(observer: comicObserver)
            : _request(dataSource: const _ImmediateDataSource(), observer: textObserver);
        await _openReaderAboveDetail(tester, request);
        if (comic) {
          await _presentComicImage(tester);
        } else {
          await _pumpReader(tester);
          await tester.pumpAndSettle();
        }
        expect(find.byKey(const Key('reader-entry-back')), findsNothing);

        switch (action) {
          case 'system':
            await tester.binding.handlePopRoute();
          case 'toolbar':
            await tester.tapAt(tester.getCenter(find.byType(comic ? ComicReaderView : TextReaderView)));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(Key(comic ? 'comic-reader-back-action' : 'reader-back-action')));
          case 'escape':
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await tester.pumpAndSettle();
        expect(comic ? comicObserver.exitRequests : textObserver.exitRequests, 1);
        expect(find.byType(ReaderDestinationPage), findsNothing);
        expect(find.text('书籍详情'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('书籍详情'), findsNothing);
        expect(find.text('分类列表'), findsOneWidget);
      });
    }
  }

  testWidgets('a slow exit observer cannot close a newer overlay or handle the same exit twice', (tester) async {
    final observer = _DelayedExitObserver();
    final navigator = await _openReaderAboveDetail(tester, _request(dataSource: const _ImmediateDataSource(), observer: observer));
    await _pumpReader(tester);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.binding.handlePopRoute();
    expect(observer.requests, 1);

    unawaited(navigator.push<void>(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('新页面')))));
    await tester.pumpAndSettle();
    observer.ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('新页面'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TextReaderView), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('书籍详情'), findsOneWidget);
  });

  testWidgets('exiting during discovery preparation discards the late session without reopening the reader', (tester) async {
    final result = Completer<ReaderLaunchRequest>();
    final source = _DisposableComicDataSource();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: navigator,
          theme: AppTheme.light(),
          home: const Scaffold(body: Text('详情')),
        ),
      ),
    );
    final route = navigator.currentState!.push<void>(
      MaterialPageRoute<void>(builder: (_) => ReaderDestinationPage.fromSource(prepareSource: () => result.future)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reader-entry-back')));
    await tester.pumpAndSettle();
    await route;
    result.complete(_comicRequest(dataSource: source));
    await tester.pumpAndSettle();
    expect(source.disposeCalls, 1);
    expect(find.text('详情'), findsOneWidget);
    expect(find.byType(ReaderEntryTransition), findsNothing);
  });

  testWidgets('route preparation uses immersive black fallback system bars', (WidgetTester tester) async {
    final systemUi = _recordReaderSystemUi();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: ReaderEntryPreparationSurface(failed: false, onRetry: null, onExit: () {}),
      ),
    );
    await tester.pump();

    expect(systemUi.first['keepScreenOn'], isFalse);
    expect(systemUi.first['immersiveMode'], isTrue);
    final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.byType(AnnotatedRegion<SystemUiOverlayStyle>));
    expect(region.value.statusBarColor, Colors.black);
    expect(region.value.systemNavigationBarColor, Colors.black);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(systemUi.last['immersiveMode'], isFalse);
  });

  testWidgets('text loading holds immersion until the first content handoff', (WidgetTester tester) async {
    final systemUi = _recordReaderSystemUi();
    final dataSource = _ControlledDataSource();
    await tester.pumpWidget(_readerApp(_request(dataSource: dataSource)));
    await tester.pump();

    expect(systemUi.first['keepScreenOn'], isFalse);
    expect(systemUi.first['immersiveMode'], isTrue);
    expect(systemUi.last['immersiveMode'], isTrue);
    expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsWidgets);
    expect(find.byKey(const ValueKey<String>('default-cover-kind-novel')), findsOneWidget);

    dataSource.complete();
    await _pumpReader(tester);
    expect(systemUi.last['immersiveMode'], isFalse);
  });

  testWidgets('reader entry keeps its baseline outside the application theme', (WidgetTester tester) async {
    final _ControlledDataSource dataSource = _ControlledDataSource();
    await tester.pumpWidget(_readerApp(_request(dataSource: dataSource), appTheme: AppTheme.dark()));
    await tester.pump();

    final BuildContext entryContext = tester.element(find.byKey(const Key('reader-entry-back')));
    expect(Theme.of(entryContext).brightness, Brightness.light);
    expect(Theme.of(entryContext).colorScheme.primary, const Color(0xFFCC8836));
    dataSource.complete();
  });

  testWidgets('comic loading holds immersion until the first image handoff', (WidgetTester tester) async {
    final systemUi = _recordReaderSystemUi();
    final dataSource = _ControlledComicDataSource();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: dataSource)));
    await tester.pump();

    expect(systemUi.first['keepScreenOn'], isFalse);
    expect(systemUi.first['immersiveMode'], isTrue);
    expect(systemUi.last['immersiveMode'], isTrue);
    expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsWidgets);
    expect(find.byKey(const ValueKey<String>('default-cover-kind-manga')), findsOneWidget);

    dataSource.completeImage();
    await _presentComicImage(tester);
    expect(systemUi.last['immersiveMode'], isFalse);
  });

  testWidgets('a ready comic chapter can open while its image is stalled', (WidgetTester tester) async {
    final source = _ControlledComicDataSource();
    final observer = _RecordingComicObserver();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: source, observer: observer), reduceMotion: true));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('reader-entry-open-comic')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reader-entry-back')), findsNothing);
    expect(find.byKey(const Key('comic-reader-content-surface')).hitTestable(), findsOneWidget);
    expect(observer.firstFrames, isEmpty);

    source.completeImage();
    await _presentComicImage(tester);
    expect(observer.firstFrames, hasLength(1));
  });

  testWidgets('an empty comic catalog reaches its empty state', (WidgetTester tester) async {
    final observer = _RecordingComicObserver();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: _EmptyComicDataSource(), observer: observer), reduceMotion: true));
    await tester.pumpAndSettle();

    expect(find.text('暂无章节').hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('reader-entry-back')), findsNothing);
    expect(observer.firstFrames, isEmpty);
    await tester.tap(find.text('返回').hitTestable());
    await tester.pumpAndSettle();
    expect(observer.exitRequests, 1);
  });

  testWidgets('hands off the first text frame once without a blank reader', (WidgetTester tester) async {
    final _RecordingObserver observer = _RecordingObserver();
    await tester.pumpWidget(_readerApp(_request(dataSource: const _ImmediateDataSource(), observer: observer)));

    await _pumpReader(tester);

    expect(find.textContaining('第一章正文'), findsOneWidget);
    expect(find.byKey(const Key('reader-entry-back')), findsNothing);
    expect(observer.firstFrames, hasLength(1));
    expect(find.text('正在准备正文'), findsNothing);
  });

  testWidgets('TV back dismisses the reader toolbar before requesting one route exit', (tester) async {
    final observer = _RecordingObserver();
    await tester.pumpWidget(
      TvModeScope(
        enabled: true,
        onChanged: (_) {},
        child: _readerApp(_request(dataSource: const _ImmediateDataSource(), observer: observer), reduceMotion: true),
      ),
    );
    await _pumpReader(tester);
    final back = find.byKey(const ValueKey<String>('reader-back-action')).hitTestable();
    expect(back, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(back, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(back, findsNothing);
    expect(observer.exitRequests, 0);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(observer.exitRequests, 1);
  });

  testWidgets('keeps the supplied cover visible while text is still loading', (WidgetTester tester) async {
    final _ControlledDataSource dataSource = _ControlledDataSource();
    final _RecordingObserver observer = _RecordingObserver();
    await tester.pumpWidget(_readerApp(_request(dataSource: dataSource, observer: observer)));
    await tester.pump(const Duration(milliseconds: 480));

    expect(find.byKey(const Key('reader-entry-status')), findsNothing);
    expect(find.textContaining('第一章正文'), findsNothing);

    await tester.tap(find.byKey(const Key('reader-entry-back')));
    await tester.pump();
    expect(observer.exitRequests, 1);
    dataSource.complete();
  });

  testWidgets('renders the entry cover from local bytes without network loading', (WidgetTester tester) async {
    await tester.pumpWidget(_readerApp(_request(dataSource: _ControlledDataSource(), coverBytes: _onePixelPng)));
    await tester.pump();

    final Finder cover = find.byWidgetPredicate((Widget widget) => widget is Image && widget.image is MemoryImage);
    expect(cover, findsOneWidget);
    expect(tester.getTopLeft(cover), Offset.zero);
    expect(tester.getSize(cover), tester.getSize(find.byType(ReaderEntryTransition)));
    expect(tester.widget<Image>(cover).fit, BoxFit.contain);
    final ImageProvider<Object> initialProvider = tester.widget<Image>(cover).image;
    await tester.pump(const Duration(milliseconds: 16));
    expect(identical(tester.widget<Image>(cover).image, initialProvider), isTrue);
    expect(find.byKey(const Key('reader-entry-status')), findsNothing);
  });

  testWidgets('keeps initial failures in the carrier and retries the reader', (WidgetTester tester) async {
    final _FailThenSucceedDataSource dataSource = _FailThenSucceedDataSource();
    await tester.pumpWidget(_readerApp(_request(dataSource: dataSource)));

    await _pumpReader(tester);
    expect(find.byKey(const Key('reader-entry-retry')), findsOneWidget);

    dataSource.succeedOnNextRequest = true;
    await tester.tap(find.byKey(const Key('reader-entry-retry')));
    await _pumpReader(tester);
    expect(find.textContaining('第一章正文'), findsOneWidget);
  });

  testWidgets('large text on a short cover screen keeps the exit clear and retry reachable', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 182));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_readerApp(_request(dataSource: _FailThenSucceedDataSource(), coverBytes: _onePixelPng)));
    await _pumpReader(tester);
    final exit = find.byKey(const Key('reader-entry-back'));
    final status = find.byKey(const Key('reader-entry-status'));
    expect(tester.getBottomLeft(exit).dy, lessThanOrEqualTo(tester.getTopLeft(status).dy));
    final retry = find.byKey(const Key('reader-entry-retry'));
    await tester.ensureVisible(retry);
    await tester.pump();
    expect(exit.hitTestable(), findsOneWidget);
    expect(retry.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduce motion completes the handoff without waiting for a tween', (WidgetTester tester) async {
    await tester.pumpWidget(_readerApp(_request(dataSource: const _ImmediateDataSource()), reduceMotion: true));

    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('第一章正文'), findsOneWidget);
    expect(find.byKey(const Key('reader-entry-back')), findsNothing);
  });

  testWidgets('ReaderHostPage dispatches comics to ComicReaderView', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: ReaderHostPage(request: _comicRequest())));

    expect(find.byType(ComicReaderView), findsOneWidget);
    expect(find.byType(TextReaderView), findsNothing);
  });

  testWidgets('ReaderHostPage forwards novel preload and cached cover', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderHostPage(
          request: _request(dataSource: const _ImmediateDataSource(), chapterPreloadCount: 4, coverBytes: _onePixelPng),
        ),
      ),
    );

    final view = tester.widget<TextReaderView>(find.byType(TextReaderView));
    expect(view.chapterPreloadCount, 4);
    expect(view.coverBytes, same(_onePixelPng));
  });

  testWidgets('ReaderHostPage forwards the comic preload window', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: ReaderHostPage(request: _comicRequest(chapterPreloadCount: 4))));

    expect(tester.widget<ComicReaderView>(find.byType(ComicReaderView)).chapterPreloadCount, 4);
  });

  testWidgets('disposes a comic session data source when the entry host unmounts', (WidgetTester tester) async {
    final source = _DisposableComicDataSource();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: source)));
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await source.disposed.future.timeout(const Duration(seconds: 5));
    expect(source.disposeCalls, 1);
  });

  testWidgets('comic handoff waits for the first real image and keeps exit', (WidgetTester tester) async {
    final source = _ControlledComicDataSource();
    final observer = _RecordingComicObserver();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: source, observer: observer)));
    await tester.pump(const Duration(milliseconds: 480));

    expect(find.byKey(const Key('reader-entry-back')), findsOneWidget);
    // Widget tests have no reader-platform channel. Its recoverable platform
    // failure must not replace a still-loading first comic image with the
    // body-unavailable carrier.
    expect(find.byKey(const Key('reader-entry-status')), findsNothing);
    expect(observer.firstFrames, isEmpty);

    source.completeImage();
    await _presentComicImage(tester);

    expect(observer.firstFrames, hasLength(1));
    expect(find.byKey(const Key('reader-entry-back')), findsNothing);
    await tester.tap(find.byKey(const ValueKey<String>('comic-reader-content-surface')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('comic-reader-back-action')));
    await tester.pump();
    expect(observer.exitRequests, 1);
  });

  testWidgets('comic loading renders the supplied real cover bytes', (WidgetTester tester) async {
    final source = _ControlledComicDataSource();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: source, coverBytes: _onePixelPng)));
    await tester.pump();

    final Finder cover = find.byWidgetPredicate((Widget widget) => widget is Image && widget.image is MemoryImage);
    expect(cover, findsOneWidget);
    expect(tester.getTopLeft(cover), Offset.zero);
    expect(tester.getSize(cover), tester.getSize(find.byType(ReaderEntryTransition)));
    expect(find.byKey(const Key('reader-entry-back')), findsOneWidget);

    source.completeImage();
  });

  testWidgets('comic loading reuses one cover provider throughout animation rebuilds', (WidgetTester tester) async {
    final source = _ControlledComicDataSource();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: source, coverBytes: _onePixelPng)));
    await tester.pump();

    final Finder cover = find.byWidgetPredicate((Widget widget) => widget is Image && widget.image is MemoryImage);
    final ImageProvider<Object> initialProvider = tester.widget<Image>(cover).image;

    await tester.pump(const Duration(milliseconds: 16));
    expect(identical(tester.widget<Image>(cover).image, initialProvider), isTrue);
    await tester.pump(const Duration(milliseconds: 160));
    expect(identical(tester.widget<Image>(cover).image, initialProvider), isTrue);

    source.completeImage();
  });

  testWidgets('comic initial image failure keeps the real cover until retry succeeds', (WidgetTester tester) async {
    final source = _FailThenSucceedComicDataSource();
    final observer = _RecordingComicObserver();
    await tester.pumpWidget(_readerApp(_comicRequest(dataSource: source, observer: observer, coverBytes: _onePixelPng)));
    await tester.runAsync(() async {
      final cover = find.byWidgetPredicate((widget) => widget is Image && widget.image is MemoryImage);
      final image = tester.widget<Image>(cover);
      await precacheImage(image.image, tester.element(cover));
    });
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('reader-entry-retry')), findsOneWidget);
    expect(find.text('正文暂时无法打开'), findsOneWidget);
    expect(find.byWidgetPredicate((Widget widget) => widget is Image && widget.image is MemoryImage), findsOneWidget);
    expect(observer.firstFrames, isEmpty);

    source.succeedOnNextRequest = true;
    await tester.tap(find.byKey(const Key('reader-entry-retry')));
    await _presentComicImage(tester);

    expect(observer.firstFrames, hasLength(1));
    expect(find.byKey(const Key('reader-entry-retry')), findsNothing);
  });

  testWidgets('comic destination completes diagnostics and exits its route', (WidgetTester tester) async {
    final kit = DiagnosticsTestkit();
    final observer = _RecordingComicObserver();
    addTearDown(kit.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          diagnosticsManagerProvider.overrideWithValue(kit.manager),
          libraryReaderLauncherProvider.overrideWithValue(_ComicLauncher(_comicRequest(observer: observer))),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: TextButton(
                key: const Key('open-comic-reader'),
                onPressed: () => Navigator.of(
                  context,
                ).push<void>(MaterialPageRoute<void>(builder: (_) => const ReaderDestinationPage(bookId: 'reader-entry-test-comic'))),
                child: const Text('打开漫画'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open-comic-reader')));
    await _presentComicImage(tester);

    expect(observer.firstFrames, hasLength(1));
    final terminal = kit.sink.events.lastWhere(
      (event) =>
          event.eventName.startsWith('${AppDiagnosticEvents.readerLaunch.name}.') &&
          event.parentSpanId == null &&
          event.phase == DiagnosticPhase.terminal,
    );
    expect(terminal.attributes.values['readerMode'], DiagnosticStringValue('comic'));

    await tester.tap(find.byKey(const ValueKey<String>('comic-reader-content-surface')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('comic-reader-back-action')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('open-comic-reader')), findsOneWidget);
    expect(observer.exitRequests, 1);
  });
  _registerReaderVisualEvidence();
}

List<Map<Object?, Object?>> _recordReaderSystemUi() {
  final calls = <Map<Object?, Object?>>[];
  const channel = MethodChannel('novel_reader_ui/system');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    switch (call.method) {
      case 'getCapabilities':
        return <String, bool>{'keepScreenOn': true, 'immersiveMode': true};
      case 'setReaderSystemUi':
        calls.add(Map<Object?, Object?>.from(call.arguments as Map));
        return null;
    }
    return null;
  });
  addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  return calls;
}

Widget _readerApp(ReaderLaunchRequest request, {bool reduceMotion = false, ThemeData? appTheme}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: appTheme ?? AppTheme.light(),
  builder: (BuildContext context, Widget? child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
    child: child!,
  ),
  home: ReaderEntryTransition(request: request),
);

Future<NavigatorState> _openReaderAboveDetail(WidgetTester tester, ReaderLaunchRequest request) async {
  final key = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        navigatorKey: key,
        theme: AppTheme.light(),
        home: const Scaffold(body: Text('分类列表')),
      ),
    ),
  );
  final navigator = key.currentState!;
  unawaited(showModalBottomSheet<void>(context: tester.element(find.text('分类列表')), builder: (_) => const Text('书籍详情')));
  await tester.pumpAndSettle();
  unawaited(
    navigator.push<void>(MaterialPageRoute<void>(builder: (_) => ReaderDestinationPage.fromSource(prepareSource: () async => request))),
  );
  await tester.pump();
  return navigator;
}

class _DelayedExitObserver extends ReaderObserver {
  final ready = Completer<void>();
  int requests = 0;

  @override
  Future<void> onExitRequested(ReaderProgress? progress) {
    requests++;
    return ready.future;
  }
}

Future<void> _presentComicImage(WidgetTester tester) async {
  final body = find.byKey(const Key('comic-reader-image-comic-chapter-1-comic-image-1'));
  for (var frame = 0; frame < 30 && body.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  final image = tester.widget<Image>(body);
  final context = tester.element(body);
  await tester.runAsync(() => precacheImage(image.image, context).timeout(const Duration(seconds: 4)));
  await tester.pumpAndSettle();
}

Future<void> _pumpReader(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 160));
  await tester.pump(const Duration(milliseconds: 220));
  await tester.pump(const Duration(milliseconds: 220));
}

NovelReaderLaunchRequest _request({
  required TextReaderDataSource dataSource,
  ReaderObserver? observer,
  List<int>? coverBytes,
  int chapterPreloadCount = 1,
}) => NovelReaderLaunchRequest(
  bookId: 'reader-entry-test-book',
  dataSource: dataSource,
  stateStore: const _StateStore(),
  chapterPreloadCount: chapterPreloadCount,
  observer: observer,
  entryCoverBytes: coverBytes,
);

ComicReaderLaunchRequest _comicRequest({
  ComicReaderDataSource? dataSource,
  ComicReaderObserver? observer,
  List<int>? coverBytes,
  int chapterPreloadCount = 1,
}) => ComicReaderLaunchRequest(
  bookId: 'reader-entry-test-comic',
  dataSource: dataSource ?? _ImmediateComicDataSource(),
  stateStore: const _ComicStateStore(),
  chapterPreloadCount: chapterPreloadCount,
  observer: observer,
  entryCoverBytes: coverBytes,
);

const List<int> _onePixelPng = <int>[
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  1,
  8,
  6,
  0,
  0,
  0,
  31,
  21,
  196,
  137,
  0,
  0,
  0,
  13,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  248,
  207,
  192,
  240,
  31,
  0,
  5,
  0,
  1,
  255,
  137,
  153,
  61,
  29,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130,
];

class _RecordingObserver extends ReaderObserver {
  final List<ReaderFirstContentPresentation> firstFrames = <ReaderFirstContentPresentation>[];
  int exitRequests = 0;

  @override
  void onFirstContentPresented(ReaderFirstContentPresentation presentation) {
    firstFrames.add(presentation);
  }

  @override
  void onExitRequested(ReaderProgress? progress) {
    exitRequests++;
  }
}

class _ImmediateDataSource implements TextReaderDataSource {
  const _ImmediateDataSource();

  static const ReaderChapterInfo _chapter = ReaderChapterInfo(id: 'chapter-1', title: '第一章', index: 0);

  @override
  Future<ReaderBookInfo> loadBookInfo(String bookId) async => ReaderBookInfo(id: bookId, title: '测试书籍');

  @override
  Future<ChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 100}) async =>
      ChapterCatalogPage(items: const <ReaderChapterInfo>[_chapter], total: 1, hasMore: false);

  @override
  Future<ReaderChapterInfo> loadChapterAtIndex(String bookId, int index) async => _chapter;

  @override
  Future<TextChapterContent> loadChapterContent(String bookId, String chapterId) async => _content();
}

class _ControlledDataSource extends _ImmediateDataSource {
  final Completer<TextChapterContent> _content = Completer<TextChapterContent>();

  @override
  Future<TextChapterContent> loadChapterContent(String bookId, String chapterId) => _content.future;

  void complete() {
    if (!_content.isCompleted) _content.complete(_contentValue());
  }
}

class _FailThenSucceedDataSource extends _ImmediateDataSource {
  bool succeedOnNextRequest = false;

  @override
  Future<TextChapterContent> loadChapterContent(String bookId, String chapterId) async {
    if (!succeedOnNextRequest) throw StateError('expected reader test failure');
    return _content();
  }
}

TextChapterContent _content() => TextChapterContent(
  chapterId: 'chapter-1',
  title: '第一章',
  paragraphs: <TextParagraph>[TextParagraph(id: 'paragraph-1', text: '第一章正文。用于验证首次交接。')],
);

TextChapterContent _contentValue() => _content();

class _StateStore implements TextReaderStateStore {
  const _StateStore();

  @override
  Future<void> addBookmark(ReaderBookmark bookmark) async {}

  @override
  Future<ReaderProgress?> loadProgress(String bookId) async => null;

  @override
  Future<List<ReaderBookmark>> loadBookmarks(String bookId) async => const <ReaderBookmark>[];

  @override
  Future<TextReaderPreferences?> loadPreferences() async => const TextReaderPreferences(keepScreenOn: false);

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}

  @override
  Future<void> savePreferences(TextReaderPreferences preferences) async {}

  @override
  Future<void> saveProgress(String bookId, ReaderProgress progress) async {}
}

class _ImmediateComicDataSource implements ComicReaderDataSource {
  static const ComicChapterInfo _chapter = ComicChapterInfo(id: 'comic-chapter-1', title: '漫画第一章', index: 0, imageCount: 1);

  @override
  Future<ComicBookInfo> loadBookInfo(String bookId) async => ComicBookInfo(id: bookId, title: '测试漫画');

  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 50}) async =>
      ComicChapterCatalogPage(items: const <ComicChapterInfo>[_chapter], total: 1, hasMore: false);

  @override
  Future<ComicChapterInfo> loadChapterAtIndex(String bookId, int index) async => _chapter;

  @override
  Future<ComicChapterContent> loadChapterContent(String bookId, String chapterId) async => ComicChapterContent(
    chapterId: 'comic-chapter-1',
    title: '漫画第一章',
    images: <ComicImageInfo>[ComicImageInfo(id: 'comic-image-1', index: 0, width: 1, height: 1)],
  );

  @override
  Future<Uint8List> loadImageBytes(String bookId, String chapterId, String imageId) async => Uint8List.fromList(_onePixelPng);
}

final class _ControlledComicDataSource extends _ImmediateComicDataSource {
  final Completer<Uint8List> _image = Completer<Uint8List>();

  @override
  Future<Uint8List> loadImageBytes(String bookId, String chapterId, String imageId) => _image.future;

  void completeImage() {
    if (!_image.isCompleted) {
      _image.complete(Uint8List.fromList(_onePixelPng));
    }
  }
}

final class _EmptyComicDataSource extends _ImmediateComicDataSource {
  @override
  Future<ComicChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 50}) async =>
      ComicChapterCatalogPage(items: const [], total: 0, hasMore: false);
}

final class _FailThenSucceedComicDataSource extends _ImmediateComicDataSource {
  bool succeedOnNextRequest = false;

  @override
  Future<Uint8List> loadImageBytes(String bookId, String chapterId, String imageId) async {
    if (!succeedOnNextRequest) {
      throw StateError('expected comic image failure');
    }
    return Uint8List.fromList(_onePixelPng);
  }
}

final class _DisposableComicDataSource extends _ImmediateComicDataSource implements DisposableReaderDataSource {
  final Completer<void> disposed = Completer<void>();
  int disposeCalls = 0;

  @override
  Future<void> dispose() async {
    disposeCalls++;
    if (!disposed.isCompleted) disposed.complete();
  }
}

class _ComicStateStore implements ComicReaderStateStore {
  const _ComicStateStore();

  @override
  Future<void> addBookmark(ComicReaderBookmark bookmark) async {}

  @override
  Future<List<ComicReaderBookmark>> loadBookmarks(String bookId) async => const <ComicReaderBookmark>[];

  @override
  Future<ComicReaderPreferences?> loadPreferences() async => null;

  @override
  Future<ComicReaderProgress?> loadProgress(String bookId) async => null;

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) async {}

  @override
  Future<void> savePreferences(ComicReaderPreferences preferences) async {}

  @override
  Future<void> saveProgress(String bookId, ComicReaderProgress progress) async {}
}

final class _RecordingComicObserver extends ComicReaderObserver {
  final List<ComicFirstContentPresentation> firstFrames = <ComicFirstContentPresentation>[];
  int exitRequests = 0;

  @override
  void onFirstContentPresented(ComicFirstContentPresentation presentation) {
    firstFrames.add(presentation);
  }

  @override
  void onExitRequested(ComicReaderProgress? progress) {
    exitRequests++;
  }
}

final class _ComicLauncher implements LibraryReaderLauncher {
  const _ComicLauncher(this.request);

  final ComicReaderLaunchRequest request;

  @override
  Future<ReaderLaunchRequest> launch(String libraryItemId) async => request;
}
