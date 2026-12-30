/// 书架和发现共用的阅读器路由目标。
///
/// 职责：
/// - 从书架 ID 或发现页提供的准备回调解析持久化阅读会话。
/// - 复用唯一的 reader.launch 诊断 span 与文本首帧或漫画首图完成信号。
/// - 把已解析会话交给入场承载层，不向路由传递正文或 Runtime 状态。
///
/// 注意：
/// - 路由销毁、失败与重复解析必须结束既有启动 span。
/// - 视觉入场不创建额外 owner span，真实正文或图片首帧才是成功语义。
///
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:novel_reader_ui/novel_reader_ui.dart';

import 'package:mg_read/core/diagnostics/diagnostics.dart';
import 'package:mg_read/features/library/application/library_page_controller.dart';
import 'package:mg_read/features/library/application/library_catalog_refresh_coordinator.dart';
import 'package:mg_read/features/reader/application/library_reader_launcher.dart';
import 'package:mg_read/features/reader/application/reader_launch_failure.dart';
import 'package:mg_read/features/reader/application/reader_launch_request.dart';
import 'package:mg_read/features/reader/application/shelf_reader_launch_coordinator.dart';
import 'package:mg_read/features/reader/presentation/reader_entry_transition.dart';

DiagnosticObjectValue _stageAttributes(String stage, String resultState, {String? errorCode, Duration? duration}) =>
    DiagnosticObjectValue(<String, DiagnosticValue>{
      'stage': DiagnosticValue.string(stage),
      'resultState': DiagnosticValue.string(resultState),
      if (duration != null) 'durationMicros': DiagnosticValue.int64(duration.inMicroseconds),
      if (errorCode != null) 'errorCode': DiagnosticValue.string(errorCode),
    });

/// Resolves a persistent reader without passing source payloads in route settings.
class ReaderDestinationPage extends ConsumerStatefulWidget {
  const ReaderDestinationPage({required String this.bookId, super.key}) : prepareSource = null;

  const ReaderDestinationPage.fromSource({required Future<ReaderLaunchRequest> Function() this.prepareSource, super.key}) : bookId = null;

  /// Stable, app-owned bookshelf identifier carried by the route.
  final String? bookId;
  final Future<ReaderLaunchRequest> Function()? prepareSource;

  @override
  ConsumerState<ReaderDestinationPage> createState() => _ReaderDestinationPageState();
}

class _ReaderDestinationPageState extends ConsumerState<ReaderDestinationPage> {
  late final DiagnosticsManager _diagnostics;
  late final LibraryReaderLauncher _launcher;
  late final LibraryPageController _libraryPageController;
  late final ShelfReaderLaunchCoordinator _shelfCoordinator;
  DiagnosticSpanHandle? _launchSpan;
  Stopwatch? _launchStopwatch;
  ModalRoute<dynamic>? _route;
  ReaderLaunchRequest? _request;
  DiagnosticSpanHandle? _readerMountStage;
  Object? _error;
  var _generation = 0;
  var _usesShelfCoordinator = false;
  var _readerMode = 'unknown';
  var _catalogRefreshToken = 0;

  // Only a prepared shelf route has a coordinated launch span. Discovery
  // resolves its stable ID inside the route so back and retry remain usable.
  String get _shelfId => widget.bookId!;
  String get _sourceKind => widget.prepareSource == null ? 'shelf' : 'discovery';

  @override
  void initState() {
    super.initState();
    _diagnostics = ref.read(diagnosticsManagerProvider);
    _launcher = ref.read(libraryReaderLauncherProvider);
    _libraryPageController = ref.read(libraryPageControllerProvider.notifier);
    _shelfCoordinator = ref.read(shelfReaderLaunchCoordinatorProvider.notifier);
    final prepared = widget.bookId == null ? null : _shelfCoordinator.takePrepared(_shelfId);
    if (prepared != null) {
      _usesShelfCoordinator = true;
      _installRequest(prepared, _coordinatedStageReporter(_shelfCoordinator));
    } else {
      unawaited(_resolve());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  Future<void> _resolve() async {
    final generation = ++_generation;
    _startLaunchSpan();
    final stageReporter = _ReaderLaunchStageReporter(diagnostics: _diagnostics, parentTraceContext: _launchSpan?.traceContext);
    setState(() {
      _request = null;
      _error = null;
    });
    try {
      final request = await stageReporter.measure('mapping', widget.prepareSource ?? () => _launcher.launch(_shelfId));
      if (!mounted || generation != _generation) {
        await request.disposeDataSource();
        return;
      }
      _installRequest(request, stageReporter);
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      _failLaunch(error);
      setState(() => _error = error);
    }
  }

  Future<void> _leaveReader(ReaderProgress? progress) {
    return _leaveReaderRoute();
  }

  Future<void> _leaveComicReader(ComicReaderProgress? progress) {
    return _leaveReaderRoute();
  }

  Future<void> _leaveReaderRoute() {
    // The delegate may have awaited other observers. Only close this reader,
    // never the detail beneath it or a new route that covered it meanwhile.
    final route = _route;
    if (!mounted || route == null || !route.isCurrent) return Future<void>.value();
    _generation++;
    if (widget.prepareSource != null && _request != null) {
      // A shelf prewarm can have captured an older anchor while this reader
      // was active, including just after promotion from the reader menu.
      _shelfCoordinator.evictWarm(_request!.bookId);
    }
    final navigator = route.navigator;
    if (navigator != null && navigator.mounted && navigator.canPop()) {
      navigator.pop();
    }
    // The shelf refresh is reconciliation work after navigation. It must not
    // hold the reader route open when persistence or another loader is slow.
    unawaited(_libraryPageController.refresh());
    return Future<void>.value();
  }

  _ReaderLaunchStageReporter _coordinatedStageReporter(ShelfReaderLaunchCoordinator coordinator) => _ReaderLaunchStageReporter(
    diagnostics: _diagnostics,
    parentTraceContext: null,
    startExternalStage: (String stage) => coordinator.startStage(_shelfId, stage),
  );

  void _installRequest(ReaderLaunchRequest request, _ReaderLaunchStageReporter stageReporter) {
    _readerMode = switch (request) {
      NovelReaderLaunchRequest() => 'text',
      ComicReaderLaunchRequest() => 'comic',
    };
    final coordinator = _shelfCoordinator;
    final mappingStage = _usesShelfCoordinator ? coordinator.startStage(_shelfId, 'mapping') : null;
    final mountStage = _usesShelfCoordinator ? coordinator.startStage(_shelfId, 'readerMount') : null;
    _readerMountStage = mountStage;
    _request = switch (request) {
      NovelReaderLaunchRequest novel => NovelReaderLaunchRequest(
        bookId: novel.bookId,
        entryCoverBytes: novel.entryCoverBytes,
        dataSource: _MeasuredTextReaderDataSource(novel.dataSource, stageReporter),
        stateStore: _MeasuredTextReaderStateStore(novel.stateStore, stageReporter),
        seed: novel.seed,
        chapterPreloadCount: novel.chapterPreloadCount,
        observer: _ReaderObserverChain(<ReaderObserver>[
          ?novel.observer,
          _ReaderChapterPerformanceObserver(_diagnostics),
          _ReaderExitObserver(_leaveReader),
        ]),
        controller: novel.controller,
        extensions: novel.extensions,
        estimatedWarmBytes: novel.estimatedWarmBytes,
        preparationKind: novel.preparationKind,
        networkPreparationElapsed: novel.networkPreparationElapsed,
      ),
      ComicReaderLaunchRequest comic => ComicReaderLaunchRequest(
        bookId: comic.bookId,
        entryCoverBytes: comic.entryCoverBytes,
        dataSource: comic.dataSource,
        stateStore: comic.stateStore,
        initialChapterIndex: comic.initialChapterIndex,
        chapterPreloadCount: comic.chapterPreloadCount,
        observer: _ComicReaderObserverChain(<ComicReaderObserver>[?comic.observer, _ComicReaderExitObserver(_leaveComicReader)]),
        controller: comic.controller,
        commentFeed: comic.commentFeed,
        bookRefreshCapability: comic.bookRefreshCapability,
        onAddToBookshelf: comic.onAddToBookshelf,
        estimatedWarmBytes: comic.estimatedWarmBytes,
        preparationKind: comic.preparationKind,
        networkPreparationElapsed: comic.networkPreparationElapsed,
      ),
    };
    mappingStage?.complete(attributes: _stageAttributes('mapping', 'success'));
    if (mounted) setState(() {});
  }

  void _completeLaunch(ReaderFirstContentPresentation presentation) {
    final coordinator = _shelfCoordinator;
    if (_usesShelfCoordinator) {
      final layoutStage = coordinator.startStage(_shelfId, 'firstPageLayout');
      layoutStage?.complete(attributes: _stageAttributes('firstPageLayout', 'success', duration: presentation.layoutDuration));
      final frameStage = coordinator.startStage(_shelfId, 'firstContentFrame');
      frameStage?.complete(attributes: _stageAttributes('firstContentFrame', 'success'));
      coordinator.completeFirstContent(
        _shelfId,
        preparationKind: presentation.paginationPreparation.name,
        firstPageLayout: presentation.layoutDuration,
        windowClass: _windowClass(),
      );
      return;
    }
    final span = _launchSpan;
    final stopwatch = _launchStopwatch;
    if (span == null || stopwatch == null || span.isEnded) return;
    stopwatch.stop();
    span.complete(
      attributes: DiagnosticObjectValue(<String, DiagnosticValue>{
        'readerMode': DiagnosticValue.string('text'),
        'sourceKind': DiagnosticValue.string(_sourceKind),
        'resultState': DiagnosticValue.string('firstReadable'),
      }),
    );
    reportSlowDiagnostic(
      _diagnostics,
      subjectComponent: 'feature.reader',
      operation: 'firstReadable',
      elapsed: stopwatch.elapsed,
      threshold: AppDiagnosticThresholds.readerFirstFrame,
      outcome: DiagnosticOutcome.success,
      traceContext: span.traceContext,
    );
  }

  void _completeComicLaunch(ComicFirstContentPresentation presentation) {
    final coordinator = _shelfCoordinator;
    if (_usesShelfCoordinator) {
      final frameStage = coordinator.startStage(_shelfId, 'firstContentFrame');
      frameStage?.complete(attributes: _stageAttributes('firstContentFrame', 'success'));
      coordinator.completeFirstContent(
        _shelfId,
        preparationKind: presentation.preparationKind,
        firstPageLayout: Duration.zero,
        windowClass: _windowClass(),
      );
      return;
    }
    final span = _launchSpan;
    final stopwatch = _launchStopwatch;
    if (span == null || stopwatch == null || span.isEnded) return;
    stopwatch.stop();
    span.complete(
      attributes: DiagnosticObjectValue(<String, DiagnosticValue>{
        'readerMode': DiagnosticValue.string('comic'),
        'sourceKind': DiagnosticValue.string(_sourceKind),
        'resultState': DiagnosticValue.string('firstContentFrame'),
      }),
    );
    reportSlowDiagnostic(
      _diagnostics,
      subjectComponent: 'feature.reader',
      operation: 'firstContentFrame',
      elapsed: stopwatch.elapsed,
      threshold: AppDiagnosticThresholds.readerFirstFrame,
      outcome: DiagnosticOutcome.success,
      traceContext: span.traceContext,
    );
  }

  void _failLaunchFromReader(ReaderFailure failure) {
    if (_usesShelfCoordinator) {
      _shelfCoordinator.failFromReader(_shelfId, 'reader_failure');
      return;
    }
    _finishLaunch(outcome: DiagnosticOutcome.error, resultState: 'failure', errorCode: 'reader_failure');
  }

  void _failLaunch(Object error) {
    final failure = ReaderLaunchFailure.fromError(error);
    _finishLaunch(outcome: DiagnosticOutcome.error, resultState: 'failure', errorCode: failure.error.code.wireValue);
  }

  void _finishLaunch({required DiagnosticOutcome outcome, required String resultState, String? errorCode}) {
    final span = _launchSpan;
    final stopwatch = _launchStopwatch;
    if (span == null || stopwatch == null || span.isEnded) return;
    stopwatch.stop();
    final attributes = <String, DiagnosticValue>{
      'readerMode': DiagnosticValue.string(_readerMode),
      'sourceKind': DiagnosticValue.string(_sourceKind),
      'resultState': DiagnosticValue.string(resultState),
    };
    if (errorCode != null) {
      attributes['errorCode'] = DiagnosticValue.string(errorCode);
    }
    span.end(outcome, attributes: DiagnosticObjectValue(attributes));
    reportSlowDiagnostic(
      _diagnostics,
      subjectComponent: 'feature.reader',
      operation: 'firstReadable',
      elapsed: stopwatch.elapsed,
      threshold: AppDiagnosticThresholds.readerFirstFrame,
      outcome: outcome,
      traceContext: span.traceContext,
    );
  }

  void _startLaunchSpan() {
    final previous = _launchSpan;
    if (previous != null && !previous.isEnded) {
      previous.cancel(
        attributes: DiagnosticObjectValue(<String, DiagnosticValue>{
          'readerMode': DiagnosticValue.string(_readerMode),
          'sourceKind': DiagnosticValue.string('shelf'),
          'resultState': DiagnosticValue.string('superseded'),
        }),
      );
    }
    _launchStopwatch = Stopwatch()..start();
    _launchSpan = _diagnostics.startSpan(
      AppDiagnosticEvents.readerLaunch,
      attributes: () => DiagnosticObjectValue(<String, DiagnosticValue>{'sourceKind': DiagnosticValue.string(_sourceKind)}),
    );
  }

  @override
  void dispose() {
    if (_usesShelfCoordinator) {
      _shelfCoordinator.cancel(_shelfId, resultState: 'disposedBeforeFirstContent');
    } else {
      _finishLaunch(outcome: DiagnosticOutcome.cancelled, resultState: 'disposedBeforeFirstReadable');
    }
    super.dispose();
  }

  String _windowClass() {
    final width = MediaQuery.sizeOf(context).width;
    if (width < 520) return 'compact';
    if (width < 720) return 'medium';
    return 'expanded';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<LibraryCatalogChange>(libraryCatalogChangeProvider, (_, next) {
      if (!mounted || next.revision == 0 || !next.bookIds.contains(_request?.bookId ?? widget.bookId)) return;
      setState(() => _catalogRefreshToken = next.revision);
    });
    final request = _request;
    if (request != null) {
      final mountStage = _readerMountStage;
      if (mountStage != null && !mountStage.isEnded) {
        mountStage.complete(attributes: _stageAttributes('readerMount', 'success'));
      }
      return ReaderEntryTransition(
        request: request,
        catalogRefreshToken: _catalogRefreshToken,
        onFirstContentPresented: _completeLaunch,
        onFirstComicContentPresented: _completeComicLaunch,
        onInitialFailure: _failLaunchFromReader,
      );
    }
    final error = _error;
    if (error != null) {
      return ReaderEntryPreparationSurface(failed: true, onRetry: () => unawaited(_resolve()), onExit: () => unawaited(_leaveReader(null)));
    }
    return ReaderEntryPreparationSurface(failed: false, onRetry: null, onExit: () => unawaited(_leaveReader(null)));
  }
}

/// Emits bounded timing projections for the initial reader data path.
///
/// Stage names are fixed and intentionally carry no book, chapter, cache key,
/// title, author, URL, or content values. Their duration is recorded by the
/// diagnostics span itself.
final class _ReaderLaunchStageReporter {
  const _ReaderLaunchStageReporter({required this.diagnostics, required this.parentTraceContext, this.startExternalStage});

  final DiagnosticsManager diagnostics;
  final DiagnosticTraceContext? parentTraceContext;
  final DiagnosticSpanHandle? Function(String stage)? startExternalStage;

  Future<T> measure<T>(String stage, Future<T> Function() action) async {
    if (diagnostics.isClosed) return action();
    DiagnosticSpanHandle? span = startExternalStage?.call(stage);
    try {
      span ??= diagnostics.startSpan(
        AppDiagnosticEvents.readerLaunchStage,
        parentContext: parentTraceContext,
        attributes: () => _stageAttributes(stage, 'started'),
      );
    } on Object {
      return action();
    }
    try {
      final result = await action();
      span.complete(attributes: _stageAttributes(stage, 'success'));
      return result;
    } on Object {
      span.fail(attributes: _stageAttributes(stage, 'failure', errorCode: 'reader_stage_failed'));
      rethrow;
    }
  }
}

final class _MeasuredTextReaderDataSource implements TextReaderDataSource, ReaderCatalogRefreshDataSource, ScheduledTextReaderDataSource {
  const _MeasuredTextReaderDataSource(this._delegate, this._stages);

  final TextReaderDataSource _delegate;
  final _ReaderLaunchStageReporter _stages;

  @override
  Future<ReaderBookInfo> loadBookInfo(String bookId) => _stages.measure('metadata', () => _delegate.loadBookInfo(bookId));

  @override
  Future<void> refreshCatalog(String bookId) async {
    final delegate = _delegate;
    if (delegate case final ReaderCatalogRefreshDataSource refreshable) {
      await _stages.measure('catalogRefresh', () => refreshable.refreshCatalog(bookId));
    }
  }

  @override
  Future<ChapterCatalogPage> loadChapterCatalog(String bookId, {String? cursor, int pageSize = 100}) =>
      _stages.measure('catalogTarget', () => _delegate.loadChapterCatalog(bookId, cursor: cursor, pageSize: pageSize));

  @override
  Future<ReaderChapterInfo> loadChapterAtIndex(String bookId, int index) =>
      _stages.measure('catalogTarget', () => _delegate.loadChapterAtIndex(bookId, index));

  @override
  Future<TextChapterContent> loadChapterContent(String bookId, String chapterId) =>
      _stages.measure('localContent', () => _delegate.loadChapterContent(bookId, chapterId));

  @override
  Future<TextChapterContent> loadScheduledChapter(String bookId, String chapterId, ValueListenable<ReaderChapterPriority?> priority) {
    if (_delegate case final ScheduledTextReaderDataSource scheduled) {
      return _stages.measure('localContent', () => scheduled.loadScheduledChapter(bookId, chapterId, priority));
    }
    return loadChapterContent(bookId, chapterId);
  }
}

final class _MeasuredTextReaderStateStore implements TextReaderStateStore {
  const _MeasuredTextReaderStateStore(this._delegate, this._stages);

  final TextReaderStateStore _delegate;
  final _ReaderLaunchStageReporter _stages;

  @override
  Future<ReaderProgress?> loadProgress(String bookId) => _stages.measure('progress', () => _delegate.loadProgress(bookId));

  @override
  Future<TextReaderPreferences?> loadPreferences() => _stages.measure('preferencesLoad', _delegate.loadPreferences);

  @override
  Future<List<ReaderBookmark>> loadBookmarks(String bookId) => _stages.measure('bookmarksLoad', () => _delegate.loadBookmarks(bookId));

  @override
  Future<void> saveProgress(String bookId, ReaderProgress progress) => _delegate.saveProgress(bookId, progress);

  @override
  Future<void> savePreferences(TextReaderPreferences preferences) => _delegate.savePreferences(preferences);

  @override
  Future<void> addBookmark(ReaderBookmark bookmark) => _delegate.addBookmark(bookmark);

  @override
  Future<void> removeBookmark(String bookId, String bookmarkId) => _delegate.removeBookmark(bookId, bookmarkId);
}

final class _ReaderExitObserver extends ReaderObserver {
  const _ReaderExitObserver(this._onExitRequested);

  final Future<void> Function(ReaderProgress? progress) _onExitRequested;

  @override
  Future<void> onExitRequested(ReaderProgress? progress) => _onExitRequested(progress);
}

final class _ComicReaderExitObserver extends ComicReaderObserver {
  const _ComicReaderExitObserver(this._onExitRequested);

  final Future<void> Function(ComicReaderProgress? progress) _onExitRequested;

  @override
  Future<void> onExitRequested(ComicReaderProgress? progress) => _onExitRequested(progress);
}

/// Owns the app-side reader chapter performance span.
final class _ReaderChapterPerformanceObserver extends ReaderObserver {
  _ReaderChapterPerformanceObserver(this._diagnostics);

  final DiagnosticsManager _diagnostics;
  final Map<(ReaderChapterPerformancePhase, int), DiagnosticSpanHandle> _spans =
      <(ReaderChapterPerformancePhase, int), DiagnosticSpanHandle>{};
  final Map<(ReaderChapterPerformancePhase, int), Stopwatch> _timers = <(ReaderChapterPerformancePhase, int), Stopwatch>{};

  @override
  Future<void> onChapterPerformance(ReaderChapterPerformanceEvent event) async {
    if (_diagnostics.isClosed) return;
    final key = (event.phase, event.operationId);
    if (event.outcome == ReaderChapterPerformanceOutcome.started) {
      final old = _spans.remove(key);
      _timers.remove(key);
      try {
        old?.cancel();
        final span = _diagnostics.startSpan(AppDiagnosticEvents.readerChapterPerformance, attributes: () => _attributes(event));
        _timers[key] = Stopwatch()..start();
        _spans[key] = span;
      } on Object {
        // Diagnostics failure must not change the reader transition.
      }
      return;
    }
    final span = _spans.remove(key);
    final Stopwatch? timer = _timers.remove(key);
    if (span == null || span.isEnded) return;
    final Duration elapsed;
    if (event.duration == Duration.zero) {
      timer?.stop();
      elapsed = timer?.elapsed ?? Duration.zero;
    } else {
      elapsed = event.duration;
    }
    final attributes = _attributes(event, duration: elapsed);
    try {
      switch (event.outcome) {
        case ReaderChapterPerformanceOutcome.success:
          span.complete(attributes: attributes);
        case ReaderChapterPerformanceOutcome.error:
          span.fail(attributes: attributes);
        case ReaderChapterPerformanceOutcome.cancelled:
          span.cancel(attributes: attributes);
        case ReaderChapterPerformanceOutcome.started:
          break;
      }
    } on Object {
      // Diagnostics failure must not change the reader transition.
    }
  }

  @override
  void onSessionEnded(String bookId, ReaderProgress? progress) {
    for (final span in _spans.values) {
      if (span.isEnded) continue;
      try {
        span.cancel();
      } on Object {
        // Best-effort terminal cleanup only.
      }
    }
    _spans.clear();
    _timers.clear();
  }

  DiagnosticObjectValue _attributes(ReaderChapterPerformanceEvent event, {Duration? duration}) =>
      DiagnosticObjectValue(<String, DiagnosticValue>{
        'phase': DiagnosticValue.string(event.phase.name),
        'preparationKind': DiagnosticValue.string(event.preparationKind.name),
        'cacheHit': DiagnosticValue.boolean(event.cacheHit),
        'operationId': DiagnosticValue.int64(event.operationId),
        'pageCount': DiagnosticValue.int64(event.pageCount),
        'paragraphCount': DiagnosticValue.int64(event.paragraphCount),
        if (duration != null) 'durationMicros': DiagnosticValue.int64(duration.inMicroseconds),
      });
}

final class _ReaderObserverChain extends ReaderObserver {
  _ReaderObserverChain(Iterable<ReaderObserver> observers) : _observers = List<ReaderObserver>.unmodifiable(observers);

  final List<ReaderObserver> _observers;

  @override
  Future<void> onSessionStarted(String bookId) async {
    for (final observer in _observers) {
      await observer.onSessionStarted(bookId);
    }
  }

  @override
  Future<void> onFirstContentPresented(ReaderFirstContentPresentation presentation) async {
    for (final observer in _observers) {
      await observer.onFirstContentPresented(presentation);
    }
  }

  @override
  Future<void> onChapterPerformance(ReaderChapterPerformanceEvent event) async {
    for (final observer in _observers) {
      await observer.onChapterPerformance(event);
    }
  }

  @override
  Future<void> onSessionEnded(String bookId, ReaderProgress? progress) async {
    for (final observer in _observers) {
      await observer.onSessionEnded(bookId, progress);
    }
  }

  @override
  Future<void> onLifecycleChanged(ReaderLifecycleState state, ReaderProgress? progress) async {
    for (final observer in _observers) {
      await observer.onLifecycleChanged(state, progress);
    }
  }

  @override
  Future<void> onChapterChanged(ReaderChapterInfo chapter) async {
    for (final observer in _observers) {
      await observer.onChapterChanged(chapter);
    }
  }

  @override
  Future<void> onFailure(ReaderFailure failure) async {
    for (final observer in _observers) {
      await observer.onFailure(failure);
    }
  }

  @override
  Future<void> onExitRequested(ReaderProgress? progress) async {
    for (final observer in _observers) {
      await observer.onExitRequested(progress);
    }
  }
}

final class _ComicReaderObserverChain extends ComicReaderObserver {
  _ComicReaderObserverChain(Iterable<ComicReaderObserver> observers) : _observers = List<ComicReaderObserver>.unmodifiable(observers);

  final List<ComicReaderObserver> _observers;

  @override
  Future<void> onSessionStarted(String bookId) async {
    for (final observer in _observers) {
      await observer.onSessionStarted(bookId);
    }
  }

  @override
  Future<void> onFirstContentPresented(ComicFirstContentPresentation presentation) async {
    for (final observer in _observers) {
      await observer.onFirstContentPresented(presentation);
    }
  }

  @override
  Future<void> onSessionEnded(String bookId, ComicReaderProgress? progress) async {
    for (final observer in _observers) {
      await observer.onSessionEnded(bookId, progress);
    }
  }

  @override
  Future<void> onLifecycleChanged(ReaderLifecycleState state, ComicReaderProgress? progress) async {
    for (final observer in _observers) {
      await observer.onLifecycleChanged(state, progress);
    }
  }

  @override
  Future<void> onChapterChanged(ComicChapterInfo chapter) async {
    for (final observer in _observers) {
      await observer.onChapterChanged(chapter);
    }
  }

  @override
  Future<void> onFailure(ReaderFailure failure) async {
    for (final observer in _observers) {
      await observer.onFailure(failure);
    }
  }

  @override
  Future<void> onExitRequested(ComicReaderProgress? progress) async {
    for (final observer in _observers) {
      await observer.onExitRequested(progress);
    }
  }
}
