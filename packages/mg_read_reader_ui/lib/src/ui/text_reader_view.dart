/// 文本阅读器主视图。
/// 章节等待有上限；失败保留原阅读锚点并允许重试原跳转目标。
///
/// 职责：
/// - 组合正文排版、章节分页、阅读工具栏与设置入口。
/// - 将章节缓存参数交给宿主能力，并保持网络、持久化和全局任务状态在宿主侧。
/// - 按宿主给定的有界数量顺序预加载后续小说章节，只为相邻一章执行空闲排版。
/// - 阅读前台空闲时低频补载更远章节，主动加载和快速预加载始终优先且共享请求去重。
/// - 横向滑动/无动画翻页复用固定背景；覆盖与仿真翻页才让背景随页片参与动画。
/// - 依赖 PageView 的自动页面重绘边界，并只为固定背景和自定义动画页片增加必要隔离。
/// - 将已预排的下一章第一页作为连续页片，动画停止后再提交跨章状态。
/// - 跨章提交重建不保留 PageStorage 页码的控制器，并在目标页挂载前保留交接页。
/// - 跨章回退时屏蔽 PageView 重建产生的过期页回调，保持上一章真实尾页。
/// - 相邻章节在首屏静默窗口后按单页时间片预排，任何真实交互立即让出 UI isolate。
/// - 处理触摸、鼠标、滚轮和键盘的阅读交互。
/// - 目录打开后分批补齐全部章节，并将当前章节定位到可视区域中部。
/// - 将章节状态查询合并进阅读器会话缓存，目录重开只补查尚未覆盖的章节。
/// - 显式跳章操作收起阅读 chrome，未就绪的章节统一在正文层显示加载态。
/// - 首章和跳章失败均展示可复制的原始错误链；重试仍由会话持有。
/// - 隔离工具栏和目录动作 Tooltip 的 OverlayPortal 语义，保持 Windows AXTree 稳定。
///
/// 注意：
/// - 阅读器不拥有网络、数据库或宿主路由；数据和退出请求通过公开契约交互。
/// - 设置弹层打开时，根层输入锁会拦截底层阅读手势；点击正文区域只关闭设置。
///
library;

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/content_limits.dart';
import '../api/contracts.dart';
import '../api/controller.dart';
import '../api/models.dart';
import '../core/auto_reading_coordinator.dart';
import '../core/chapter_access_coordinator.dart';
import '../pagination/text_paginator.dart';
import '../pagination/reader_text_layout.dart';
import '../pagination/layout_cache.dart';
import '../platform/reader_platform.dart';
import '../platform/screen_awake_coordinator.dart';
import 'comments/reader_comment_strings.dart';
import 'comments/reader_comment_widgets.dart';
import 'chapter/reader_chapter_state_badge.dart';
import 'effects/reader_page_effect.dart';
import 'fonts/reader_font_controller.dart';
import 'reader_accessible_tooltip.dart';
import 'reader_body_text.dart';
import 'reader_control_ink.dart';
import 'reader_failure_details.dart';
import 'reader_keyboard_input.dart';
import 'reader_source_strip.dart';
import 'reader_strings.dart';
import 'reader_theme.dart';
import 'settings/reader_settings_sheet.dart';
import 'settings/reader_settings_tokens.dart';

part 'text_reader_session.dart';
part 'text_reader_chapter_recovery.dart';
part 'text_reader_pagination.dart';
part 'text_reader_logical_navigation.dart';
part 'text_reader_progress_navigation.dart';
part 'text_reader_adjacent_pagination.dart';
part 'text_reader_chapter_prefetch.dart';
part 'text_reader_comments.dart';
part 'text_reader_persistence.dart';
part 'text_reader_root_widgets.dart';
part 'text_reader_content_widgets.dart';
part 'text_reader_page_effect_widgets.dart';
part 'text_reader_vertical_content_widgets.dart';
part 'text_reader_chrome_widgets.dart';
part 'text_reader_cache_dialog.dart';
part 'text_reader_library_sheet.dart';
part 'text_reader_library_details.dart';
part 'text_reader_library_catalog.dart';
part 'text_reader_library_bookmarks.dart';
part 'text_reader_status_widgets.dart';

/// A complete, embeddable text reading surface.
///
/// The host supplies content and persistence interfaces. Navigation out of the
/// reader is reported through [ReaderObserver.onExitRequested].
class TextReaderView extends StatefulWidget {
  /// Creates an embeddable reader connected to host data and persistence.
  const TextReaderView({
    super.key,
    required this.bookId,
    required this.dataSource,
    required this.stateStore,
    this.seed,
    this.coverBytes,
    this.chapterPreloadCount = 1,
    this.observer,
    this.controller,
    this.extensions = const ReaderExtensions(),
    this.catalogRefreshToken = 0,
  }) : assert(chapterPreloadCount >= 0 && chapterPreloadCount <= 5);

  /// Stable host identifier for the book being read.
  final String bookId;

  /// Asynchronous source for metadata, catalog, and chapter content.
  final TextReaderDataSource dataSource;

  /// Host-owned persistence for progress, preferences, and bookmarks.
  final TextReaderStateStore stateStore;

  /// Optional host projection used to avoid duplicate metadata/content reads.
  final ReaderSessionSeed? seed;

  /// Optional host-resolved cover bytes for reader-owned detail surfaces.
  ///
  /// The reader only decodes this local payload. It never fetches
  /// [ReaderBookInfo.coverUrl], because source URLs may be authenticated or
  /// expire after the host resolves them.
  final List<int>? coverBytes;

  /// Number of following chapters to load speculatively, excluding current.
  ///
  /// Supported values are 0 through 5. Content loading remains sequential and
  /// best effort; only the immediately adjacent chapter may be pre-paginated.
  final int chapterPreloadCount;

  /// Optional notification sink for lifecycle, errors, and exit requests.
  final ReaderObserver? observer;

  /// Optional host-owned command controller; internally created when absent.
  final TextReaderController? controller;

  /// Optional capabilities such as the read-only comment feed.
  final ReaderExtensions extensions;

  /// Monotonic host signal for an already-open background catalog append.
  final int catalogRefreshToken;

  @override
  State<TextReaderView> createState() => _TextReaderViewState();
}

class _TextReaderViewState extends State<TextReaderView>
    with WidgetsBindingObserver {
  static const Duration _saveDelay = Duration(milliseconds: 800);
  static const int _commentSummaryBatchSize = 100;
  // ReaderChapterAccessCoordinator accepts at most 200 IDs per request.
  // Keeping the UI batch at that boundary halves the number of sequential
  // state refreshes for a 600-chapter catalog.
  static const int _chapterStateBatchSize = 200;
  static const int _catalogCompletionPageSize = 500;
  static const int _paragraphKeyCacheLimit = 256;
  static const int _verticalRestoreMeasureBatchSize = 128;
  static const int _progressiveParagraphBatchSize = 8;
  static const Duration _adjacentQuietDelay = Duration(milliseconds: 350);
  // Product requirement explicitly confirmed by the user: the configured
  // chapter count is the fast window, while idle slow preloading intentionally
  // reaches ten times farther so the reader prepares as much future text as
  // practical. This is not a storage-cap calculation.
  static const int _slowPreloadMultiplier = 10;
  static const int _slowPreloadMinimumDelaySeconds = 10;
  static const int _slowPreloadDelayRangeSeconds = 21;
  static const double _pageFooterBottomInset = 10;
  // TextPainter measures fractional line heights, while RenderParagraph rounds
  // their painted extent to device pixels. Keep a small reserve so a page that
  // exactly fits during pagination cannot overflow by a rounding pixel.
  static const double _horizontalPageLayoutSafety = 2;
  static const double _mouseTapSlop = 18;
  // Keep the centre toolbar toggle zone narrow so taps near the page edges
  // remain deliberate page-turn actions.
  static const double _horizontalTapSideBoundary = .4;
  static const double _horizontalTapCenterBoundary = .6;
  // PointerEvent.buttons uses a bit mask; 1 denotes the primary mouse button.
  static const int _primaryMouseButton = 1;
  static const double _inlineCommentHitSize = 48;
  static const double _inlineCommentVisualSize = 30;
  static final Expando<int> _contentLayoutIdentities = Expando<int>(
    'reader-content-layout-identity',
  );
  static int _nextContentLayoutIdentity = 1;

  final TextPaginator _paginator = const TextPaginator();
  static final ReaderLayoutLru _layoutCache = ReaderLayoutLru();
  final Object _awakeHolder = Object();
  final Object _controllerBindingOwner = Object();
  final FocusNode _focusNode = FocusNode(debugLabel: 'TextReader');
  StreamSubscription<ReaderVolumeKey>? _volumeKeySubscription;
  final ScrollController _verticalController = ScrollController();
  final ScrollController _catalogScrollController = ScrollController(
    keepScrollOffset: true,
  );
  final PageStorageBucket _catalogPageStorageBucket = PageStorageBucket();
  final ValueNotifier<int> _catalogRevision = ValueNotifier<int>(0);
  final _bookshelfAction = ReaderBookshelfAction();
  final LinkedHashMap<String, TextChapterContent> _chapterCache =
      LinkedHashMap<String, TextChapterContent>();
  final Map<String, _ChapterLoad> _chapterLoads = <String, _ChapterLoad>{};
  final Set<int> _slowPreloadAttemptedIndexes = <int>{};
  final Random _slowPreloadRandom = Random();
  final Map<String, GlobalKey> _paragraphKeys = <String, GlobalKey>{};
  final Map<ReaderCommentTarget, ReaderCommentSummary> _commentSummaries =
      <ReaderCommentTarget, ReaderCommentSummary>{};
  List<double?> _verticalItemExtents = const <double?>[];
  TextChapterContent? _verticalExtentContent;
  TextReaderPreferences? _verticalExtentPreferences;
  _ReaderTextOverrides? _verticalTextOverrides;
  TextScaler? _verticalExtentTextScaler;
  TextDirection? _verticalExtentTextDirection;
  double _verticalExtentWidth = 0;
  bool _verticalExtentHasParagraphComments = false;
  bool _verticalExtentHasChapterComments = false;
  bool _commentSummariesLoading = false;
  bool _commentSummariesFailed = false;
  ReaderChapterAccessCoordinator? _chapterAccessCoordinator;
  Object? _reportedChapterAccessFailure;
  int _chapterStateRefreshGeneration = 0;

  late TextReaderController _controller;
  late bool _ownsController;
  late AppLifecycleListener _lifecycleListener;
  late final ReaderAutoReadingCoordinator _autoReadingCoordinator;
  PageController _pageController = PageController(
    initialPage: 1,
    keepPage: false,
  );
  final Set<PageController> _retiredPageControllers = <PageController>{};
  final GlobalKey<PopupMenuButtonState<_ReaderOverflowAction>>
  _readerOverflowMenuKey =
      GlobalKey<PopupMenuButtonState<_ReaderOverflowAction>>(
        debugLabel: 'reader-overflow-menu',
      );
  Timer? _saveTimer;
  Timer? _noticeTimer;
  Timer? _clockTimer;
  Timer? _wheelResetTimer;
  Timer? _adjacentQuietTimer;
  Timer? _slowChapterPreloadTimer;
  Future<void>? _catalogCompletion;

  ReaderBookInfo? _book;
  MemoryImage? _bookCoverImage;
  final List<ReaderChapterInfo> _catalog = <ReaderChapterInfo>[];
  final Map<String, ReaderChapterInfo> _catalogById =
      <String, ReaderChapterInfo>{};
  final Map<int, ReaderChapterInfo> _catalogByIndex =
      <int, ReaderChapterInfo>{};
  final Set<String> _catalogPageIds = <String>{};
  String? _catalogCursor;
  int _catalogTotal = 0;
  bool _catalogHasMore = false;
  bool _seededSparseCatalog = false;
  bool _catalogLoading = false;
  String? _centeredCatalogChapterId;
  int _catalogCenterRetryCount = 0;
  bool _pageTurnAnimating = false;
  TextChapterContent? _content;
  ReaderChapterInfo? _currentChapterInfo;
  List<ReaderPage> _pages = const <ReaderPage>[];
  List<ReaderBookmark> _bookmarks = const <ReaderBookmark>[];
  TextReaderPreferences _preferences = TextReaderPreferences.defaults;
  ReaderProgress? _progress;
  ReaderFailure? _failure;
  Future<void> Function()? _retryChapterLoad;
  final Set<VoidCallback> _chapterRequestCancellations = <VoidCallback>{};
  ReaderLayoutFingerprint? _layoutFingerprint;
  int _chapterIndex = -1;
  int _pageIndex = 0;
  int _requestGeneration = 0;
  int _sessionGeneration = 0;
  int _commentGeneration = 0;
  int _navigationGeneration = 0;
  int _verticalRestoreGeneration = 0;
  bool _loading = true;
  bool _controlsVisible = false;
  bool _bookRefreshLoading = false;
  bool _layoutDebugMode = false;
  bool _readerSettingsVisible = false;
  bool _readerOverflowMenuExpanded = false;
  bool _foreground = true;
  ReaderLifecycleState _lifecycleState = ReaderLifecycleState.foreground;
  ReaderPlatformCapabilities _platformCapabilities =
      const ReaderPlatformCapabilities();
  Future<void> _awakeWrite = Future<void>.value();
  Future<void> _brightnessWrite = Future<void>.value();
  int _brightnessGeneration = 0;
  bool _applicationBrightnessOwned = false;
  Future<void> _bookmarkWrite = Future<void>.value();
  final Map<TextReaderStateStore, Future<void>> _preferenceWritesByStore =
      Map<TextReaderStateStore, Future<void>>.identity();
  final Map<TextReaderStateStore, Map<String, Future<void>>>
  _progressWritesByStore =
      Map<TextReaderStateStore, Map<String, Future<void>>>.identity();
  Future<void>? _exitRequest;
  TextReaderPreferences? _lastSavedPreferences;
  TextReaderStateStore? _lastPreferenceStore;
  ReaderProgress? _lastSavedProgress;
  TextReaderStateStore? _lastProgressStore;
  String? _lastProgressBookId;
  bool _preferencesPreviewDirty = false;
  bool _changingChapter = false;
  bool _chapterLoadingOverlayVisible = false;
  bool _awaitingPreviousChapterTail = false;
  _HorizontalChapterHandoff? _horizontalChapterHandoff;
  bool _disposed = false;
  bool _autoScrolling = false;
  bool _restoringVerticalAnchor = false;
  bool _restoringHorizontalAnchor = false;
  int? _restoringHorizontalRawIndex;
  bool _pageTurnForward = true;
  bool _horizontalPageScrollActive = false;
  double _directDragDelta = 0;
  int? _mouseTapPointer;
  Offset? _mouseTapDownPosition;
  bool _mouseTapMoved = false;
  double? _sliderPreview;
  double _wheelDelta = 0;
  String? _noticeMessage;
  DateTime _clock = DateTime.now();
  ReaderAutoReadingPace _autoReadingPace = ReaderAutoReadingPace.normal;
  TextScaler? _dependencyTextScaler;
  String? _runtimeFontFamily;
  ReaderFontDescriptor? _runtimeFontDescriptor;
  int _fontLoadGeneration = 0;
  int _paginationGeneration = 0;
  int _contentEpoch = 0;
  int _chapterPreloadGeneration = 0;
  int _slowChapterPreloadGeneration = 0;
  int _fastChapterPreloadOperations = 0;
  bool _currentPaginationComplete = false;
  int _adjacentPreparationGeneration = 0;
  int _adjacentLayoutGeneration = 0;
  int _adjacentOperationId = 0;
  int _chapterTransitionOperationId = 0;
  bool _adjacentPreparationActive = false;
  bool _adjacentQuietWindowOpen = false;
  int _adjacentActiveOperation = 0;
  Stopwatch? _adjacentPreparationStopwatch;
  _AdjacentPreparationTarget? _adjacentPreparationTarget;
  _AdjacentPreparationTarget? _adjacentSuppressedTarget;
  _AdjacentPreparationStage _adjacentPreparationStage =
      _AdjacentPreparationStage.pending;
  int? _pendingChapterTransitionOperation;
  Stopwatch? _chapterTransitionStopwatch;
  int _progressiveParagraphCursor = 0;
  List<ReaderPage> _progressivePages = const <ReaderPage>[];
  ReaderPageContinuation? _progressiveContinuation;
  bool _firstContentNotificationScheduled = false;
  bool _firstContentNotificationSent = false;
  Duration _firstContentLayoutDuration = Duration.zero;
  ReaderPaginationPreparation _firstContentPreparation =
      ReaderPaginationPreparation.firstPage;

  ReaderObserver get _observer => widget.observer ?? const ReaderObserver();
  ReaderPalette get _palette => ReaderPalette.fromPreset(_preferences.theme);
  bool get _movingPageOwnsBackground =>
      _preferences.navigationMode == ReaderNavigationMode.horizontalPages &&
      (_preferences.pageAnimation == ReaderPageAnimation.cover ||
          _preferences.pageAnimation == ReaderPageAnimation.pageCurl);
  ReaderChapterInfo? get _currentChapter => _currentChapterInfo;
  bool get _isBookPreview =>
      !_loading && _failure == null && _progress?.isBookPreview == true;
  ReaderProgress _defaultChapterProgress() {
    final ReaderChapterInfo? firstChapter =
        _catalogByIndex[0] ?? (_catalog.isEmpty ? null : _catalog.first);
    if (firstChapter == null) return const ReaderProgress.bookPreview();
    return ReaderProgress(
      chapterId: firstChapter.id,
      paragraphId: '',
      chapterIndex: firstChapter.index,
    );
  }

  TextScaler get _textScaler => MediaQuery.textScalerOf(
    context,
  ).clamp(minScaleFactor: .85, maxScaleFactor: 1.3);

  @override
  void initState() {
    super.initState();
    _syncBookCoverImage();
    WidgetsBinding.instance.addObserver(this);
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? TextReaderController();
    _autoReadingCoordinator = ReaderAutoReadingCoordinator(
      onNextPage: _autoAdvancePage,
      onScrollBy: _autoScrollBy,
      onRunningChanged: (bool running) {
        if (!mounted || _disposed) return;
        setState(() {});
        _publishSnapshot();
      },
      onError: (Object error) => unawaited(
        _reportFailure(_asFailure(error, ReaderFailureKind.unknown)),
      ),
    );
    _configureChapterAccessCoordinator();
    _bindController();
    _volumeKeySubscription = ReaderPlatform.volumeKeyEvents.listen(
      _handleVolumeKey,
    );
    _verticalController.addListener(_handleVerticalScroll);
    _lifecycleListener = AppLifecycleListener(onStateChange: _handleLifecycle);
    _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _clock = DateTime.now());
    });
    unawaited(_loadPlatformCapabilities());
    unawaited(_initialize());
  }

  Future<void> _loadPlatformCapabilities() async {
    try {
      final ReaderPlatformCapabilities capabilities = await ReaderPlatform
          .instance
          .capabilities();
      if (_disposed) return;
      setState(() => _platformCapabilities = capabilities);
      await _syncAwake();
    } catch (error) {
      if (_disposed) return;
      await _reportFailure(_asFailure(error, ReaderFailureKind.platform));
    }
  }

  void _configureChapterAccessCoordinator() {
    final ReaderChapterStateCapability? capability =
        widget.extensions.chapterStateCapability;
    final ReaderChapterAccessCoordinator? current = _chapterAccessCoordinator;
    _chapterStateRefreshGeneration++;
    _reportedChapterAccessFailure = null;
    if (capability == null) {
      current
        ?..removeListener(_handleChapterAccessChange)
        ..dispose();
      _chapterAccessCoordinator = null;
      return;
    }
    if (current == null) {
      _chapterAccessCoordinator = ReaderChapterAccessCoordinator(
        bookId: widget.bookId,
        capability: capability,
      )..addListener(_handleChapterAccessChange);
    } else {
      current.rebind(bookId: widget.bookId, capability: capability);
    }
    unawaited(_refreshLoadedChapterStates());
  }

  void _handleChapterAccessChange() {
    if (!mounted || _disposed) return;
    final Object? failure = _chapterAccessCoordinator?.snapshot.failure;
    if (failure == null) {
      _reportedChapterAccessFailure = null;
    } else if (!identical(failure, _reportedChapterAccessFailure)) {
      _reportedChapterAccessFailure = failure;
      unawaited(_reportFailure(_asFailure(failure, ReaderFailureKind.data)));
    }
    setState(() {});
  }

  Future<void> _refreshLoadedChapterStates({
    String? chapterId,
    bool force = false,
  }) async {
    final ReaderChapterAccessCoordinator? coordinator =
        _chapterAccessCoordinator;
    if (coordinator == null || _disposed) return;
    final int refreshGeneration = ++_chapterStateRefreshGeneration;
    final List<String> ids = chapterId == null
        ? _catalog.map((ReaderChapterInfo chapter) => chapter.id).toList()
        : <String>[chapterId];
    for (var start = 0; start < ids.length; start += _chapterStateBatchSize) {
      if (_disposed ||
          refreshGeneration != _chapterStateRefreshGeneration ||
          !identical(coordinator, _chapterAccessCoordinator)) {
        return;
      }
      final int end = (start + _chapterStateBatchSize).clamp(0, ids.length);
      await coordinator.refresh(ids.sublist(start, end), force: force);
    }
  }

  Future<void> _recordChapterOpened(String chapterId) async {
    final ReaderChapterAccessCoordinator? coordinator =
        _chapterAccessCoordinator;
    if (coordinator == null) return;
    await _refreshLoadedChapterStates(chapterId: chapterId, force: true);
    if (_disposed || !identical(coordinator, _chapterAccessCoordinator)) {
      return;
    }
    await coordinator.markRead(chapterId);
  }

  @override
  void didUpdateWidget(covariant TextReaderView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.stateStore != widget.stateStore ||
        widget.extensions.onAddToBookshelf == null) {
      _bookshelfAction.reset();
    }
    if (!identical(oldWidget.coverBytes, widget.coverBytes)) {
      _syncBookCoverImage();
    }
    if (oldWidget.controller != widget.controller) {
      _controller.unbind(_controllerBindingOwner);
      if (_ownsController) _controller.dispose();
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? TextReaderController();
      _bindController();
      _publishSnapshot();
    }
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.dataSource != widget.dataSource ||
        oldWidget.stateStore != widget.stateStore) {
      final List<Future<void>> persistenceBarriers = <Future<void>>[];
      final bool sameStore = identical(oldWidget.stateStore, widget.stateStore);
      final ReaderProgress? previousProgress = _progress;
      if (previousProgress != null) {
        final Future<void> progressSave = _queueProgressSave(
          store: oldWidget.stateStore,
          bookId: oldWidget.bookId,
          progress: previousProgress,
        );
        if (sameStore && oldWidget.bookId == widget.bookId) {
          persistenceBarriers.add(progressSave);
        }
      }
      if (_preferencesPreviewDirty) {
        _preferencesPreviewDirty = false;
        final Future<void> preferenceSave = _queuePreferencesSave(
          store: oldWidget.stateStore,
          preferences: _preferences,
        );
        if (sameStore) persistenceBarriers.add(preferenceSave);
      }
      if (sameStore) {
        final Future<void>? pendingPreferenceWrite =
            _preferenceWritesByStore[oldWidget.stateStore];
        if (pendingPreferenceWrite != null &&
            !persistenceBarriers.contains(pendingPreferenceWrite)) {
          persistenceBarriers.add(pendingPreferenceWrite);
        }
      }
      unawaited(
        _restart(
          persistenceCheckpoint: persistenceBarriers.isEmpty
              ? null
              : Future.wait<void>(persistenceBarriers),
        ),
      );
    }
    if (oldWidget.bookId != widget.bookId ||
        !identical(
          oldWidget.extensions.chapterStateCapability,
          widget.extensions.chapterStateCapability,
        )) {
      _configureChapterAccessCoordinator();
    }
    if (!identical(
      oldWidget.extensions.fontRepository,
      widget.extensions.fontRepository,
    )) {
      _runtimeFontFamily = null;
      _runtimeFontDescriptor = null;
      unawaited(_loadPersistedCustomFont());
    }
    if (oldWidget.extensions.commentFeed != widget.extensions.commentFeed) {
      if (mounted) setState(() {});
      unawaited(_refreshCommentSummaries());
    }
    if (oldWidget.chapterPreloadCount != widget.chapterPreloadCount) {
      _restartSlowChapterPreload(clearAttempts: true);
      _retainCurrentChapterOnly();
      _cancelAdjacentPreparation();
      final ReaderChapterInfo? chapter = _currentChapterInfo;
      if (chapter != null) unawaited(_prefetchNext(chapter.index));
    }
    if (oldWidget.catalogRefreshToken != widget.catalogRefreshToken &&
        oldWidget.bookId == widget.bookId &&
        identical(oldWidget.dataSource, widget.dataSource)) {
      unawaited(_refreshCatalogFromHost());
    }
  }

  void _syncBookCoverImage() {
    final List<int>? bytes = widget.coverBytes;
    _bookCoverImage = bytes == null || bytes.isEmpty
        ? null
        : MemoryImage(Uint8List.fromList(bytes));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final TextScaler nextScaler = _textScaler;
    final TextScaler? previousScaler = _dependencyTextScaler;
    _dependencyTextScaler = nextScaler;
    if (previousScaler == null || previousScaler == nextScaler) return;
    _cancelAdjacentPreparation();
    if (_preferences.navigationMode == ReaderNavigationMode.verticalScroll) {
      _scheduleVerticalRestore(paragraphId: _progress?.paragraphId);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelChapterRequests();
    _retryChapterLoad = null;
    _cancelSlowChapterPreload(clearAttempts: true);
    _completeChapterTransition(ReaderChapterPerformanceOutcome.cancelled);
    _cancelAdjacentPreparation();
    WidgetsBinding.instance.removeObserver(this);
    _fontLoadGeneration++;
    _chapterStateRefreshGeneration++;
    _chapterAccessCoordinator
      ?..removeListener(_handleChapterAccessChange)
      ..dispose();
    _stopAutoReading();
    _commitPreferencePreview();
    final ReaderObserver observer = _observer;
    final String bookId = widget.bookId;
    final ReaderProgress? progress = _progress;
    final ReaderProgress? finalProgress = _progress;
    if (finalProgress != null) {
      unawaited(
        _queueProgressSave(
          store: widget.stateStore,
          bookId: widget.bookId,
          progress: finalProgress,
        ),
      );
    }
    _autoReadingCoordinator.dispose();
    _requestGeneration++;
    _sessionGeneration++;
    _navigationGeneration++;
    _saveTimer?.cancel();
    _noticeTimer?.cancel();
    _clockTimer?.cancel();
    _wheelResetTimer?.cancel();
    _volumeKeySubscription?.cancel();
    unawaited(_disableVolumeKeyHandling());
    _adjacentQuietTimer?.cancel();
    unawaited(_releaseAwake());
    unawaited(_releaseApplicationBrightness());
    unawaited(_notify(() => observer.onSessionEnded(bookId, progress)));
    _lifecycleListener.dispose();
    _verticalController
      ..removeListener(_handleVerticalScroll)
      ..dispose();
    _catalogScrollController.dispose();
    _catalogRevision.dispose();
    _bookshelfAction.dispose();
    for (final PageController controller in _retiredPageControllers) {
      controller.dispose();
    }
    _retiredPageControllers.clear();
    _pageController.dispose();
    _focusNode.dispose();
    _controller.unbind(_controllerBindingOwner);
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() {
    _chapterPreloadGeneration++;
    _restartSlowChapterPreload();
    _cancelAdjacentPreparation();
    _retainCurrentChapterOnly();
    _layoutCache.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _layoutCache.clear();
      _cancelAdjacentPreparation();
      _cancelSlowChapterPreload();
      _releaseChapterLoads(backgroundOnly: true);
    }
  }

  @override
  Widget build(BuildContext context) => _buildReaderRoot(context);

  Future<void> _showSettingsSheet() async {
    if (_readerSettingsVisible) return;
    _stopAutoReading();
    // Restore the system bars before the modal is laid out. The preference is
    // deliberately left untouched; closing the modal reconciles it again.
    await _setReaderSettingsVisible(true);
    if (!mounted || !_readerSettingsVisible) return;
    final int routeSession = _sessionGeneration;
    final String routeBookId = widget.bookId;
    final TextReaderStateStore routeStore = widget.stateStore;
    bool routeIsCurrent() =>
        _isRouteSessionCurrent(routeSession, routeBookId, store: routeStore);
    unawaited(
      showReaderSettingsSheet(
        context: context,
        preferences: _preferences,
        palette: _palette,
        platformCapabilities: _platformCapabilities,
        commentsAvailable: widget.extensions.commentFeed != null,
        autoReading: _autoReadingCoordinator.isRunning,
        autoReadingPace: _autoReadingPace,
        layoutDebugMode: _layoutDebugMode,
        fontRepository: widget.extensions.fontRepository,
        onCustomFontSelected:
            (ReaderFontDescriptor descriptor, String runtimeFamily) {
              if (!routeIsCurrent()) return;
              _applySelectedCustomFont(descriptor, runtimeFamily);
            },
        onFontError: (Object error) {
          if (!routeIsCurrent()) return;
          unawaited(_reportFailure(_asFailure(error, ReaderFailureKind.data)));
        },
        onPreferencesPreview: (TextReaderPreferences preferences) {
          if (!routeIsCurrent()) return;
          unawaited(_applyPreferences(preferences, persist: false));
        },
        onPreferencesCommit: (TextReaderPreferences preferences) {
          if (!routeIsCurrent()) return;
          unawaited(_updatePreferences(preferences));
        },
        onAutoReadingChanged: (bool enabled) {
          if (!routeIsCurrent()) return;
          if (enabled) {
            Navigator.of(context).pop();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (routeIsCurrent()) unawaited(_startAutoReading());
            });
          } else {
            _stopAutoReading();
          }
        },
        onAutoReadingPaceChanged: (ReaderAutoReadingPace pace) {
          if (!routeIsCurrent()) return;
          _autoReadingPace = pace;
          if (_autoReadingCoordinator.isRunning) {
            unawaited(_startAutoReading());
          }
        },
        onLayoutDebugModeChanged: (bool enabled) {
          if (!routeIsCurrent() || _layoutDebugMode == enabled) return;
          setState(() => _layoutDebugMode = enabled);
        },
        onCatalogPressed: () {
          if (!routeIsCurrent()) return;
          Navigator.of(context).pop();
          _showLibrarySheet(initialIndex: 1);
        },
        onBookmarksPressed: () {
          if (!routeIsCurrent()) return;
          Navigator.of(context).pop();
          _showLibrarySheet(initialIndex: 2);
        },
        onDismissed: () {
          unawaited(_setReaderSettingsVisible(false));
          if (routeIsCurrent()) _commitPreferencePreview();
        },
      ),
    );
  }

  void _toggleNightTheme() {
    _stopAutoReading();
    final ReaderThemePreset next = _isNightTheme(_preferences.theme)
        ? _preferences.lastNonNightTheme
        : _preferences.lastNightTheme;
    unawaited(_updatePreferences(_preferences.copyWith(theme: next)));
  }

  bool _isNightTheme(ReaderThemePreset theme) =>
      theme == ReaderThemePreset.night ||
      theme == ReaderThemePreset.deepNight ||
      theme == ReaderThemePreset.charcoal ||
      theme == ReaderThemePreset.oled ||
      theme == ReaderThemePreset.midnight ||
      theme == ReaderThemePreset.forestNight;
}
