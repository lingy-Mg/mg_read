part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _TextReaderSession on _TextReaderViewState {
  void _bindController() {
    _controller.bind(
      owner: _controllerBindingOwner,
      openChapter: (String id) =>
          _openChapter(id, dismissControls: true, showLoadingOverlay: true),
      nextPage: _nextPage,
      previousPage: _previousPage,
      nextChapter: () =>
          _nextChapter(dismissControls: true, showLoadingOverlay: true),
      previousChapter: () =>
          _previousChapter(dismissControls: true, showLoadingOverlay: true),
      showBookPreview: () => _showBookPreview(dismissControls: true),
      toggleControls: () async => _setControlsVisible(!_controlsVisible),
      showControls: () async => _setControlsVisible(true),
      hideControls: () async => _setControlsVisible(false),
      refresh: () => _refreshCurrentChapter(
        dismissControls: true,
        showLoadingOverlay: true,
      ),
      startAutoReading: _startAutoReading,
      stopAutoReading: () async => _stopAutoReading(),
      toggleAutoReading: _toggleAutoReading,
    );
  }

  Future<void> _restart({Future<void>? persistenceCheckpoint}) async {
    _stopAutoReading();
    _cancelSlowChapterPreload(clearAttempts: true);
    _completeChapterTransition(ReaderChapterPerformanceOutcome.cancelled);
    _requestGeneration++;
    final int generation = ++_sessionGeneration;
    _cancelChapterRequests();
    _navigationGeneration++;
    _commentGeneration++;
    _fontLoadGeneration++;
    _chapterStateRefreshGeneration++;
    _saveTimer?.cancel();
    _chapterCache.clear();
    _chapterLoads.clear();
    _layoutFingerprint = null;
    _cancelAdjacentPreparation();
    _currentPaginationComplete = false;
    _contentEpoch++;
    _commentSummaries.clear();
    _commentSummariesLoading = false;
    _commentSummariesFailed = false;
    _catalog.clear();
    _catalogById.clear();
    _catalogByIndex.clear();
    _catalogPageIds.clear();
    _book = null;
    _bookmarks = const <ReaderBookmark>[];
    _catalogCursor = null;
    _catalogTotal = 0;
    _catalogHasMore = false;
    _seededSparseCatalog = false;
    _catalogLoading = false;
    _catalogCompletion = null;
    _content = null;
    _currentChapterInfo = null;
    _pages = const <ReaderPage>[];
    _progress = null;
    _failure = null;
    _retryChapterLoad = null;
    _runtimeFontFamily = null;
    _runtimeFontDescriptor = null;
    _chapterIndex = -1;
    _pageIndex = 0;
    _changingChapter = false;
    _chapterLoadingOverlayVisible = false;
    _awaitingPreviousChapterTail = false;
    _horizontalChapterHandoff = null;
    _restoringHorizontalAnchor = false;
    _restoringHorizontalRawIndex = null;
    _horizontalPageScrollActive = false;
    _controlsVisible = false;
    _readerLibraryVisible = false;
    _sliderPreview = null;
    _noticeMessage = null;
    _wheelDelta = 0;
    _wheelResetTimer?.cancel();
    _loading = true;
    _firstContentNotificationScheduled = false;
    _firstContentNotificationSent = false;
    _firstContentLayoutDuration = Duration.zero;
    _firstContentPreparation = ReaderPaginationPreparation.firstPage;
    _centeredCatalogChapterId = null;
    _catalogCenterRetryCount = 0;
    if (mounted) setState(() {});
    unawaited(_releaseAwake());
    if (persistenceCheckpoint != null) await persistenceCheckpoint;
    if (!_isSessionCurrent(generation)) return;
    await _initialize();
  }

  Future<void> _initialize() async {
    final int generation = ++_sessionGeneration;
    final ReaderObserver observer = _observer;
    final String bookId = widget.bookId;
    if (mounted) {
      setState(() {
        _loading = true;
        _failure = null;
      });
    }

    try {
      final ReaderSessionSeed? seed = widget.seed;
      final Future<ReaderBookInfo> bookFuture = seed == null
          ? widget.dataSource.loadBookInfo(widget.bookId)
          : Future<ReaderBookInfo>.value(seed.book);
      final Future<ChapterCatalogPage?> catalogFuture = seed == null
          ? widget.dataSource.loadChapterCatalog(widget.bookId)
          : Future<ChapterCatalogPage?>.value();
      final Future<ReaderProgress?> progressFuture = _safeLoadProgress(
        generation,
        observer,
      );
      final Future<TextReaderPreferences> preferencesFuture =
          _safeLoadPreferences(generation, observer);
      final List<dynamic> results = await Future.wait<dynamic>(
        <Future<dynamic>>[
          bookFuture,
          catalogFuture,
          progressFuture,
          preferencesFuture,
        ],
      );
      if (!_isSessionCurrent(generation)) return;

      _book = results[0] as ReaderBookInfo;
      if (seed == null) {
        // Enrich download/read state after first content presentation.
        _mergeCatalog(
          results[1] as ChapterCatalogPage,
          refreshChapterStates: false,
        );
      } else {
        _installSeed(seed);
      }
      final ReaderProgress? loadedProgress = results[2] as ReaderProgress?;
      // A new shelf item has no saved anchor yet. Start at chapter zero rather
      // than showing a separate metadata page with a second "开始阅读" action.
      // Normalize older preview anchors as well so that page does not return
      // when the book is opened again after an app update.
      _progress = loadedProgress == null || loadedProgress.isBookPreview
          ? _defaultChapterProgress()
          : loadedProgress;
      _preferences = results[3] as TextReaderPreferences;
      unawaited(_syncApplicationBrightness());
      unawaited(_loadPersistedCustomFont());
      // Bookmark/state/comment work is deliberately deferred until after the
      // first real text frame so it cannot compete with first-page layout.
      _bookmarks = const <ReaderBookmark>[];

      if (_progress!.isBookPreview) {
        _content = null;
        _currentChapterInfo = null;
        _chapterIndex = -1;
      } else {
        if (_catalogTotal <= 0) {
          throw const ReaderFailure(
            ReaderFailureKind.data,
            ReaderStrings.savedProgressWithoutChapters,
          );
        }
        ReaderChapterInfo? target = _catalogById[_progress!.chapterId];
        target ??= await _chapterInfoAtIndex(_progress!.chapterIndex);
        if (!_isSessionCurrent(generation)) return;
        await _openChapter(target.id, initial: true);
        if (!_isSessionCurrent(generation)) return;
      }
      _loading = false;
      _failure = null;
      if (mounted) setState(() {});
      _scheduleFirstContentPresentation(generation);
      if (_firstContentNotificationSent) {
        await _syncAwake();
      } else {
        // Screen-awake is non-essential to the first text frame. Do not let
        // a platform queue delay chapter presentation during cold start.
        unawaited(_syncAwake());
      }
      if (!_isSessionCurrent(generation)) return;
      unawaited(_notify(() => observer.onSessionStarted(bookId)));
      _publishSnapshot();
    } catch (error) {
      if (!_isSessionCurrent(generation)) return;
      final ReaderFailure failure = _asFailure(
        error,
        ReaderFailureKind.data,
        code: 'text_reader_initial_load_failed',
        location: '加载小说信息、目录或首章',
      );
      if (mounted) {
        setState(() {
          _loading = false;
          _failure = failure;
        });
      }
      _publishSnapshot();
      await _reportFailure(failure);
    }
  }

  Future<ReaderProgress?> _safeLoadProgress(
    int generation,
    ReaderObserver observer,
  ) async {
    final TextReaderStateStore store = widget.stateStore;
    final String bookId = widget.bookId;
    try {
      return await store.loadProgress(bookId);
    } catch (error) {
      if (_isSessionCurrent(generation)) {
        unawaited(
          _notify(
            () => observer.onFailure(
              _asFailure(error, ReaderFailureKind.persistence),
            ),
          ),
        );
      }
      return null;
    }
  }

  Future<TextReaderPreferences> _safeLoadPreferences(
    int generation,
    ReaderObserver observer,
  ) async {
    final TextReaderStateStore store = widget.stateStore;
    try {
      return (await store.loadPreferences() ?? TextReaderPreferences.defaults)
          .normalized();
    } catch (error) {
      if (_isSessionCurrent(generation)) {
        unawaited(
          _notify(
            () => observer.onFailure(
              _asFailure(error, ReaderFailureKind.persistence),
            ),
          ),
        );
      }
      return TextReaderPreferences.defaults;
    }
  }

  Future<List<ReaderBookmark>> _safeLoadBookmarks(
    int generation,
    ReaderObserver observer,
  ) async {
    final TextReaderStateStore store = widget.stateStore;
    final String bookId = widget.bookId;
    try {
      return List.unmodifiable(await store.loadBookmarks(bookId));
    } catch (error) {
      if (_isSessionCurrent(generation)) {
        unawaited(
          _notify(
            () => observer.onFailure(
              _asFailure(error, ReaderFailureKind.persistence),
            ),
          ),
        );
      }
      return const <ReaderBookmark>[];
    }
  }

  void _scheduleFirstContentPresentation(int generation) {
    if (_firstContentNotificationScheduled || _firstContentNotificationSent) {
      return;
    }
    _firstContentNotificationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed || _content == null) return;
      _firstContentNotificationSent = true;
      final ReaderObserver observer = _observer;
      final ReaderFirstContentPresentation presentation =
          ReaderFirstContentPresentation(
            anchor: _progress,
            paginationPreparation: _firstContentPreparation,
            layoutDuration: _firstContentLayoutDuration,
          );
      unawaited(_notify(() => observer.onFirstContentPresented(presentation)));
      unawaited(_finishDeferredFirstFrameWork(generation));
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _finishDeferredFirstFrameWork(int generation) async {
    if (!_isSessionCurrent(generation)) return;
    unawaited(_primeSeedCatalog(generation));
    // Both the toolbar and the sheet accept changes from the first visible
    // frame. Serialize the initial snapshot with those writes so it cannot
    // overwrite a new bookmark when storage responds late.
    await _queueBookmarkMutation(() async {
      if (!_isSessionCurrent(generation)) return;
      final bookmarks = await _safeLoadBookmarks(generation, _observer);
      if (!_isSessionCurrent(generation)) return;
      setState(() => _bookmarks = bookmarks);
      _catalogRevision.value++;
    });
    if (!_isSessionCurrent(generation)) return;
    // Enrich the already-visible catalog after the first real frame. This
    // includes read/download state only; it is never part of reader startup.
    unawaited(_refreshLoadedChapterStates());
    if (_content != null && _currentChapterInfo != null) {
      _scheduleProgressSave(immediate: true);
      unawaited(_prefetchNext(_currentChapterInfo!.index));
      unawaited(_refreshCommentSummaries());
      unawaited(_recordChapterOpened(_content!.chapterId));
    }
  }

  void _installSeed(ReaderSessionSeed seed) {
    if (seed.book.id != widget.bookId ||
        seed.initialChapter.id.isEmpty ||
        seed.initialChapter.index < 0 ||
        seed.initialChapter.index >= seed.catalogTotal ||
        seed.initialContent.chapterId != seed.initialChapter.id) {
      throw const ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.invalidChapterLocation,
      );
    }
    _validateChapter(
      seed.initialContent,
      expectedChapterId: seed.initialChapter.id,
    );
    _catalog
      ..clear()
      ..add(seed.initialChapter);
    _catalogById.clear();
    _catalogByIndex.clear();
    _catalogPageIds.clear();
    _catalogById[seed.initialChapter.id] = seed.initialChapter;
    _catalogByIndex[seed.initialChapter.index] = seed.initialChapter;
    _catalogTotal = seed.catalogTotal;
    _catalogHasMore = seed.catalogTotal > 1;
    _catalogCursor = null;
    _seededSparseCatalog = true;
    _cacheChapter(seed.initialContent);
  }

  Future<void> _primeSeedCatalog(int generation) async {
    if (!_seededSparseCatalog || !_isSessionCurrent(generation)) return;
    final dataSource = widget.dataSource;
    final bookId = widget.bookId;
    try {
      final page = await dataSource.loadChapterCatalog(bookId, pageSize: 100);
      if (!_isSessionCurrent(generation) ||
          !identical(dataSource, widget.dataSource) ||
          bookId != widget.bookId) {
        return;
      }
      final current = _currentChapterInfo;
      _catalog.clear();
      _catalogById.clear();
      _catalogByIndex.clear();
      _catalogPageIds.clear();
      _catalogCursor = null;
      _catalogTotal = 0;
      _catalogHasMore = false;
      _mergeCatalog(page, refreshChapterStates: false);
      if (current != null && !_catalogById.containsKey(current.id)) {
        _catalogById[current.id] = current;
        _catalogByIndex[current.index] = current;
      }
      _seededSparseCatalog = false;
    } on Object {
      // The seed remains sufficient for reading; opening the catalog retries.
    }
  }

  void _mergeCatalog(
    ChapterCatalogPage page, {
    bool refreshChapterStates = true,
  }) {
    final bool firstPage = _catalogPageIds.isEmpty && _catalogCursor == null;
    final String? nextCursor = page.nextCursor;
    if (page.total < 0 ||
        page.items.length > page.total ||
        (!firstPage && page.total != _catalogTotal) ||
        (page.hasMore &&
            (page.items.isEmpty ||
                nextCursor == null ||
                nextCursor.trim().isEmpty ||
                nextCursor == _catalogCursor)) ||
        (!page.hasMore && nextCursor != null)) {
      throw const ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.invalidChapterLocation,
      );
    }

    var expectedIndex = _catalogPageIds.length;
    final Set<String> pageIds = <String>{};
    final Set<int> pageIndexes = <int>{};
    for (final ReaderChapterInfo item in page.items) {
      if (item.id.trim().isEmpty ||
          item.index < 0 ||
          item.index >= page.total ||
          item.index != expectedIndex ||
          !pageIds.add(item.id) ||
          !pageIndexes.add(item.index)) {
        throw const ReaderFailure(
          ReaderFailureKind.data,
          ReaderStrings.invalidChapterLocation,
        );
      }
      expectedIndex++;
      if (_catalogPageIds.contains(item.id)) {
        throw const ReaderFailure(
          ReaderFailureKind.data,
          ReaderStrings.invalidChapterLocation,
        );
      }
      final ReaderChapterInfo? sameId = _catalogById[item.id];
      final ReaderChapterInfo? sameIndex = _catalogByIndex[item.index];
      if ((sameId != null && sameId.index != item.index) ||
          (sameIndex != null && sameIndex.id != item.id)) {
        throw const ReaderFailure(
          ReaderFailureKind.data,
          ReaderStrings.invalidChapterLocation,
        );
      }
    }
    if (!page.hasMore &&
        _catalogPageIds.length + page.items.length != page.total) {
      throw const ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.invalidChapterLocation,
      );
    }
    _catalog.addAll(page.items);
    for (final ReaderChapterInfo item in page.items) {
      _catalogById[item.id] = item;
      _catalogByIndex[item.index] = item;
    }
    _catalogPageIds.addAll(page.items.map((ReaderChapterInfo item) => item.id));
    _catalogCursor = page.nextCursor;
    _catalogTotal = page.total;
    _catalogHasMore = page.hasMore;
    if (refreshChapterStates) {
      unawaited(_refreshLoadedChapterStates());
    }
  }

  Future<ReaderChapterInfo> _chapterInfoAtIndex(int index) async {
    if (index < 0 || (_catalogTotal > 0 && index >= _catalogTotal)) {
      throw ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.chapterIndexOutOfRange(index),
      );
    }
    final ReaderChapterInfo? cached = _catalogByIndex[index];
    if (cached != null) return cached;
    final int session = _sessionGeneration;
    final TextReaderDataSource dataSource = widget.dataSource;
    final String bookId = widget.bookId;
    final ReaderChapterInfo chapter = await _awaitChapterRequest(
      dataSource.loadChapterAtIndex(bookId, index),
    );
    if (!_isSessionCurrent(session) ||
        !identical(dataSource, widget.dataSource) ||
        bookId != widget.bookId) {
      throw StateError(ReaderStrings.staleSession);
    }
    if (chapter.index != index || chapter.id.trim().isEmpty) {
      throw const ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.invalidChapterLocation,
      );
    }
    final ReaderChapterInfo? sameId = _catalogById[chapter.id];
    final ReaderChapterInfo? sameIndex = _catalogByIndex[chapter.index];
    if ((sameId != null && sameId.index != chapter.index) ||
        (sameIndex != null && sameIndex.id != chapter.id)) {
      throw const ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.invalidChapterLocation,
      );
    }
    _catalogById[chapter.id] = chapter;
    _catalogByIndex[chapter.index] = chapter;
    unawaited(_refreshLoadedChapterStates(chapterId: chapter.id));
    return chapter;
  }

  Future<void> _loadCompleteCatalog({bool notify = true}) {
    final Future<void>? active = _catalogCompletion;
    if (active != null) return active;
    if (!_catalogHasMore) return Future<void>.value();
    late final Future<void> request;
    request = _loadCompleteCatalogPages(notify: notify).whenComplete(() {
      if (identical(_catalogCompletion, request)) {
        _catalogCompletion = null;
      }
    });
    _catalogCompletion = request;
    return request;
  }

  Future<void> _refreshCatalogFromHost() async {
    final active = _catalogCompletion;
    if (active != null) {
      try {
        await active;
      } on Object {
        // The background refresh remains best effort for the reader surface.
      }
    }
    final int generation = _sessionGeneration;
    final TextReaderDataSource dataSource = widget.dataSource;
    final String bookId = widget.bookId;
    try {
      if (dataSource case final ReaderCatalogRefreshDataSource refreshable) {
        await refreshable.refreshCatalog(bookId);
      }
      if (!_isCatalogSessionCurrent(generation, dataSource, bookId)) return;
      final current = _currentChapterInfo;
      _catalog.clear();
      _catalogById.clear();
      _catalogByIndex.clear();
      _catalogPageIds.clear();
      _catalogCursor = null;
      _catalogTotal = 0;
      _catalogHasMore = false;
      _catalogLoading = false;
      _seededSparseCatalog = false;
      final page = await dataSource.loadChapterCatalog(
        bookId,
        pageSize: _TextReaderViewState._catalogCompletionPageSize,
      );
      if (!_isCatalogSessionCurrent(generation, dataSource, bookId)) return;
      _mergeCatalog(page, refreshChapterStates: false);
      if (current != null && !_catalogById.containsKey(current.id)) {
        _catalogById[current.id] = current;
        _catalogByIndex[current.index] = current;
      }
      if (current != null) {
        _currentChapterInfo = _catalogById[current.id] ?? current;
      }
      _catalogRevision.value++;
      if (mounted) setState(() {});
    } on Object {
      // A silent background signal must never interrupt an active chapter.
    }
  }

  Future<void> _refreshBookFromHost() async {
    final ReaderBookRefreshCapability? capability =
        widget.extensions.bookRefreshCapability;
    if (capability == null || _bookRefreshLoading) return;
    if (mounted) setState(() => _bookRefreshLoading = true);
    _catalogRevision.value++;
    try {
      await capability.refresh(widget.bookId);
      await _refreshCatalogFromHost();
      final int generation = _sessionGeneration;
      final ReaderBookInfo book = await widget.dataSource.loadBookInfo(
        widget.bookId,
      );
      if (!_isSessionCurrent(generation) || !mounted) return;
      setState(() => _book = book);
    } catch (error) {
      await _reportFailure(_asFailure(error, ReaderFailureKind.data));
    } finally {
      if (mounted) setState(() => _bookRefreshLoading = false);
      _catalogRevision.value++;
    }
  }

  Future<void> _loadCompleteCatalogPages({required bool notify}) async {
    final int generation = _sessionGeneration;
    final TextReaderDataSource dataSource = widget.dataSource;
    final String bookId = widget.bookId;
    _catalogLoading = true;
    _catalogRevision.value++;
    if (notify && mounted) setState(() {});
    try {
      if (_seededSparseCatalog) {
        await _primeSeedCatalog(generation);
        if (_seededSparseCatalog) return;
      }
      while (_catalogHasMore &&
          _isCatalogSessionCurrent(generation, dataSource, bookId)) {
        final String? cursor = _catalogCursor;
        final ChapterCatalogPage page = await dataSource.loadChapterCatalog(
          bookId,
          cursor: cursor,
          pageSize: _TextReaderViewState._catalogCompletionPageSize,
        );
        if (!_isCatalogSessionCurrent(generation, dataSource, bookId) ||
            cursor != _catalogCursor) {
          return;
        }
        _mergeCatalog(page, refreshChapterStates: false);
        // A local catalog can resolve synchronously. Yield between chunks so
        // thousands of metadata rows never monopolize the UI isolate.
        await Future<void>.delayed(Duration.zero);
      }
    } catch (error) {
      if (_isCatalogSessionCurrent(generation, dataSource, bookId)) {
        await _reportFailure(_asFailure(error, ReaderFailureKind.data));
      }
    } finally {
      if (_isCatalogSessionCurrent(generation, dataSource, bookId)) {
        _catalogLoading = false;
        _catalogCenterRetryCount = 0;
        _catalogRevision.value++;
        unawaited(_refreshLoadedChapterStates());
        if (notify && mounted) setState(() {});
      }
    }
  }

  bool _isCatalogSessionCurrent(
    int generation,
    TextReaderDataSource dataSource,
    String bookId,
  ) =>
      _isSessionCurrent(generation) &&
      identical(dataSource, widget.dataSource) &&
      bookId == widget.bookId;

  Future<void> _openChapter(
    String chapterId, {
    bool initial = false,
    bool forceRefresh = false,
    bool openAtEnd = false,
    double? targetChapterFraction,
    bool preserveAutoReading = false,
    bool dismissControls = false,
    bool showLoadingOverlay = false,
    ReaderProgress? restoreProgress,
  }) async {
    if (!preserveAutoReading) _stopAutoReading();
    if (chapterId.isEmpty) return;
    final ReaderChapterInfo? targetInfo = _catalogById[chapterId];
    if (targetInfo == null) return;
    _releaseChapterLoads(keep: forceRefresh ? null : chapterId);
    if (dismissControls) _setControlsVisible(false);
    final TextChapterContent? previousContent = _content;
    final int previousIndex = _chapterIndex;
    final int navigation = ++_navigationGeneration;
    final int generation = ++_requestGeneration;
    final int session = _sessionGeneration;
    final ReaderObserver observer = _observer;
    final TextReaderDataSource dataSource = widget.dataSource;
    final String bookId = widget.bookId;
    _HorizontalChapterHandoff? stagedHandoff;
    _retryChapterLoad = null;
    _failure = null;
    _changingChapter = true;
    _chapterLoadingOverlayVisible = showLoadingOverlay;
    if (!initial && mounted) setState(() {});
    try {
      TextChapterContent? chapter;
      if (forceRefresh) {
        final capability = widget.extensions.chapterRefreshCapability;
        if (capability == null) return;
        chapter = await _awaitChapterRequest<TextChapterContent>(
          capability.refreshChapter(bookId, chapterId),
        );
      } else {
        chapter = _takeCached(chapterId);
        chapter ??= await _loadChapterContent(dataSource, bookId, chapterId);
      }
      if (!_isCurrent(generation) || navigation != _navigationGeneration) {
        return;
      }
      if (session != _sessionGeneration || chapter.chapterId != chapterId) {
        if (chapter.chapterId != chapterId) {
          throw const ReaderFailure(
            ReaderFailureKind.data,
            ReaderStrings.invalidChapterLocation,
          );
        }
        return;
      }
      _validateChapter(chapter, expectedChapterId: chapterId);
      if (!mounted) return;
      ReaderLayoutFingerprint? preparedFingerprint;
      List<ReaderPage>? preparedPages;
      final Size? viewport = context.size;
      if (previousContent != null &&
          viewport != null &&
          !viewport.isEmpty &&
          _preferences.navigationMode == ReaderNavigationMode.horizontalPages) {
        preparedFingerprint = _layoutFingerprintForContent(viewport, chapter);
        preparedPages = _TextReaderViewState._layoutCache.take(
          preparedFingerprint,
        );
      }
      if (preparedPages != null &&
          preparedPages.isNotEmpty &&
          !initial &&
          restoreProgress == null &&
          targetChapterFraction == null) {
        final TextChapterContent handoffContent = chapter;
        final List<ReaderPage> handoffPages = preparedPages;
        final int handoffPageIndex = openAtEnd ? handoffPages.length - 1 : 0;
        final int total = _catalogTotal > 0 ? _catalogTotal : _catalog.length;
        final double handoffBookFraction = total <= 0
            ? 0
            : ((targetInfo.index + (openAtEnd ? 1 : 0)) / total).clamp(0, 1);
        stagedHandoff = _HorizontalChapterHandoff(
          content: handoffContent,
          page: handoffPages[handoffPageIndex],
          pageIndex: handoffPageIndex,
          pageCount: handoffPages.length,
          bookFraction: handoffBookFraction,
        );
        setState(() => _horizontalChapterHandoff = stagedHandoff);
      }
      if (openAtEnd &&
          previousContent != null &&
          previousIndex == targetInfo.index + 1) {
        _chapterCache
          ..clear()
          ..[chapter.chapterId] = chapter
          ..[previousContent.chapterId] = previousContent;
      } else {
        _cacheChapter(chapter);
      }
      _cancelAdjacentPreparation();
      _chapterIndex = targetInfo.index;
      _currentChapterInfo = targetInfo;
      _content = chapter;
      _contentEpoch++;
      // A directory sheet can already be open while the initial chapter is
      // being committed. Rebuild its catalog view so it observes the current
      // chapter instead of the ID captured at sheet creation time.
      _catalogRevision.value++;
      _layoutFingerprint = preparedPages == null ? null : preparedFingerprint;
      _pages = preparedPages ?? const <ReaderPage>[];
      _currentPaginationComplete = preparedPages != null;
      _pageIndex = 0;
      _paragraphKeys.clear();
      _awaitingPreviousChapterTail =
          openAtEnd &&
          _preferences.navigationMode == ReaderNavigationMode.horizontalPages;

      final ReaderProgress? saved = restoreProgress ?? _progress;
      final TextParagraph first = chapter.paragraphs.isEmpty
          ? const TextParagraph(id: '', text: '')
          : chapter.paragraphs.first;
      if ((initial || restoreProgress != null) &&
          saved?.chapterId == chapterId &&
          !saved!.isBookPreview) {
        final int total = _catalogTotal > 0 ? _catalogTotal : _catalog.length;
        _progress = saved.copyWith(
          chapterIndex: targetInfo.index,
          bookFraction: total <= 0
              ? 0
              : ((targetInfo.index + saved.chapterFraction) / total).clamp(
                  0,
                  1,
                ),
        );
      } else {
        final double fraction =
            targetChapterFraction?.clamp(0, 1) ?? (openAtEnd ? 1 : 0);
        final int paragraphIndex = chapter.paragraphs.isEmpty
            ? 0
            : (fraction * chapter.paragraphs.length).floor().clamp(
                0,
                chapter.paragraphs.length - 1,
              );
        final TextParagraph anchor = chapter.paragraphs.isEmpty
            ? first
            : chapter.paragraphs[paragraphIndex];
        final int offset = openAtEnd
            ? anchor.text.length
            : (fraction * anchor.text.length).floor().clamp(
                0,
                anchor.text.length,
              );
        _progress = _progressForAnchor(
          anchor.id,
          offset,
          chapterFraction: fraction,
        );
      }
      _progress = _normalizeSemanticAnchor(_progress);
      if (preparedPages != null) {
        _pageIndex = _pageIndexForAnchor(
          preparedPages,
        ).clamp(0, preparedPages.isEmpty ? 0 : preparedPages.length - 1);
        _firstContentPreparation = ReaderPaginationPreparation.cachedFirstPage;
      }
      _failure = null;
      if (preparedPages != null) {
        _finishHorizontalPagination();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _reconcileAdjacentPreparation();
        });
        WidgetsBinding.instance.scheduleFrame();
      }
      if (mounted) setState(() {});
      _publishSnapshot();
      unawaited(_notify(() => observer.onChapterChanged(targetInfo)));
      // Screen-awake is non-essential to a page turn. A slow platform queue
      // must never hold the chapter transition or its first readable frame.
      unawaited(_syncAwake());
      if (!_isCurrent(generation) || session != _sessionGeneration) return;
      if (_preferences.navigationMode == ReaderNavigationMode.verticalScroll) {
        _scheduleVerticalRestore();
      }
      if (_firstContentNotificationSent) {
        _scheduleProgressSave(immediate: true);
        if (!openAtEnd) unawaited(_prefetchNext(targetInfo.index));
        unawaited(_refreshCommentSummaries());
        unawaited(_recordChapterOpened(chapterId));
      }
    } catch (error) {
      if (!_isCurrent(generation) || navigation != _navigationGeneration) {
        _clearHorizontalChapterHandoff(stagedHandoff);
        return;
      }
      _stopAutoReading();
      _awaitingPreviousChapterTail = false;
      _clearHorizontalChapterHandoff(stagedHandoff);
      if (initial) rethrow;
      _showChapterLoadFailure(
        error,
        () => _openChapter(
          chapterId,
          forceRefresh: forceRefresh,
          openAtEnd: openAtEnd,
          targetChapterFraction: targetChapterFraction,
          restoreProgress: restoreProgress,
          dismissControls: true,
          showLoadingOverlay: true,
        ),
      );
      unawaited(_refreshLoadedChapterStates(chapterId: chapterId, force: true));
    } finally {
      if (_isCurrent(generation) && navigation == _navigationGeneration) {
        _changingChapter = false;
        _chapterLoadingOverlayVisible = false;
        if (mounted) setState(() {});
      }
    }
  }

  void _clearHorizontalChapterHandoff(_HorizontalChapterHandoff? handoff) {
    if (handoff == null || !identical(_horizontalChapterHandoff, handoff)) {
      return;
    }
    _horizontalChapterHandoff = null;
    if (mounted) setState(() {});
  }

  void _validateChapter(
    TextChapterContent chapter, {
    required String expectedChapterId,
  }) {
    if (chapter.chapterId.trim().isEmpty ||
        chapter.chapterId != expectedChapterId) {
      throw const ReaderFailure(
        ReaderFailureKind.data,
        ReaderStrings.invalidChapterLocation,
      );
    }
    final Set<String> paragraphIds = <String>{};
    for (final TextParagraph paragraph in chapter.paragraphs) {
      if (paragraph.id.trim().isEmpty || !paragraphIds.add(paragraph.id)) {
        throw const ReaderFailure(
          ReaderFailureKind.data,
          ReaderStrings.invalidParagraphIdentifiers,
        );
      }
    }
  }

  ReaderProgress? _normalizeSemanticAnchor(ReaderProgress? progress) {
    final TextChapterContent? content = _content;
    if (progress == null || content == null || content.paragraphs.isEmpty) {
      return progress;
    }
    final TextParagraph? exact = content.paragraphs
        .where(
          (TextParagraph paragraph) => paragraph.id == progress.paragraphId,
        )
        .firstOrNull;
    if (exact != null) {
      return progress.copyWith(
        paragraphId: exact.id,
        characterOffset: progress.characterOffset.clamp(0, exact.text.length),
      );
    }
    final int totalCharacters = content.paragraphs.fold<int>(
      0,
      (int sum, TextParagraph paragraph) => sum + paragraph.text.length,
    );
    if (totalCharacters <= 0) {
      final TextParagraph first = content.paragraphs.first;
      return progress.copyWith(paragraphId: first.id, characterOffset: 0);
    }
    var target = (progress.chapterFraction.clamp(0, 1) * totalCharacters)
        .floor()
        .clamp(0, totalCharacters);
    for (final TextParagraph paragraph in content.paragraphs) {
      if (target <= paragraph.text.length) {
        return progress.copyWith(
          paragraphId: paragraph.id,
          characterOffset: target.clamp(0, paragraph.text.length),
        );
      }
      target -= paragraph.text.length;
    }
    final TextParagraph last = content.paragraphs.last;
    return progress.copyWith(
      paragraphId: last.id,
      characterOffset: last.text.length,
    );
  }

  Future<void> _loadPersistedCustomFont() async {
    final int generation = ++_fontLoadGeneration;
    final ReaderFontRepository? repository = widget.extensions.fontRepository;
    final String? fontId = _preferences.customFontId?.trim();
    if (repository == null || fontId == null || fontId.isEmpty) {
      if (!_disposed && generation == _fontLoadGeneration && mounted) {
        setState(() {
          _runtimeFontFamily = null;
          _runtimeFontDescriptor = null;
        });
      }
      return;
    }
    try {
      final List<ReaderFontDescriptor> catalog = await repository.loadCatalog();
      final ReaderFontDescriptor descriptor = catalog.firstWhere(
        (ReaderFontDescriptor value) => value.id.trim() == fontId,
        orElse: () => throw StateError(ReaderStrings.externalFontUnavailable),
      );
      final String runtimeFamily = await loadReaderRuntimeFont(
        repository: repository,
        descriptor: descriptor,
      );
      if (_disposed ||
          !mounted ||
          generation != _fontLoadGeneration ||
          !identical(repository, widget.extensions.fontRepository) ||
          _preferences.customFontId?.trim() != fontId) {
        return;
      }
      final ReaderProgress? anchor = _progress;
      setState(() {
        _runtimeFontFamily = runtimeFamily;
        _runtimeFontDescriptor = descriptor;
      });
      if (_preferences.navigationMode == ReaderNavigationMode.verticalScroll) {
        _scheduleVerticalRestore(paragraphId: anchor?.paragraphId);
      }
    } catch (error) {
      if (_disposed ||
          generation != _fontLoadGeneration ||
          !identical(repository, widget.extensions.fontRepository) ||
          _preferences.customFontId?.trim() != fontId) {
        return;
      }
      if (mounted) {
        setState(() {
          _runtimeFontFamily = null;
          _runtimeFontDescriptor = null;
        });
      }
      await _reportFailure(
        ReaderFailure(
          ReaderFailureKind.data,
          ReaderStrings.externalFontUnavailable,
          cause: error,
        ),
      );
    }
  }

  void _applySelectedCustomFont(
    ReaderFontDescriptor descriptor,
    String runtimeFamily,
  ) {
    if (_disposed || !mounted) return;
    _fontLoadGeneration++;
    final ReaderProgress? anchor = _progress;
    setState(() {
      _runtimeFontFamily = runtimeFamily;
      _runtimeFontDescriptor = descriptor;
    });
    if (_preferences.navigationMode == ReaderNavigationMode.verticalScroll) {
      _scheduleVerticalRestore(paragraphId: anchor?.paragraphId);
    }
  }
}
