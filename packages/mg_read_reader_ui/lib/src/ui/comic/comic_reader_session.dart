/// Session navigation, semantic progress and image geometry reconciliation.
/// Restore operations use the extent index until jumpTo has been laid out.
part of 'comic_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _ComicReaderSession on _ComicReaderViewState {
  void _bindController() {
    _controller.bind(
      owner: _controllerOwner,
      openChapter: _openChapterById,
      nextChapter: _nextChapter,
      previousChapter: _previousChapter,
      toggleControls: () async => _setControlsVisible(!_controlsVisible),
      showControls: () async => _setControlsVisible(true),
      hideControls: () async => _setControlsVisible(false),
      refresh: _refreshCurrentChapter,
    );
  }

  Future<void> _restart({ComicReaderPreferences? preferenceOverride}) async {
    final int generation = ++_sessionGeneration;
    _navigationGeneration++;
    _saveTimer?.cancel();
    _snapshotTimer?.cancel();
    _contentCache.clear();
    _contentLoads.clear();
    _chapterInfoLoads.clear();
    _contentEpochs.clear();
    _catalog.clear();
    _catalogById.clear();
    _catalogByIndex.clear();
    _window.clear();
    _boundaryFailures.clear();
    _boundaryLoads.clear();
    _catalogCursors.clear();
    _catalogCursor = null;
    _catalogTotal = 0;
    _catalogHasMore = false;
    _catalogLoading = false;
    _catalogPageCoverage = 0;
    _afterBoundaryIndex = null;
    _book = null;
    _currentChapter = null;
    _retryChapterOpen = null;
    _progress = null;
    _restoredProgress = null;
    _preferences = ComicReaderPreferences.defaults;
    _preferencesAuthoritative = false;
    _bookmarks = const <ComicReaderBookmark>[];
    _firstContentPresented = false;
    _preloader?.cancel();
    _imageRetryCoordinator.clear();
    _layoutOffset = null;
    _failure = null;
    _loading = true;
    if (mounted) setState(() {});
    _publishSnapshot();
    await _initialize(
      generation: generation,
      preferenceOverride: preferenceOverride,
    );
  }

  Future<void> _refreshCatalogFromHost() async {
    if (_catalogLoading) return;
    final int generation = _sessionGeneration;
    final ComicReaderDataSource dataSource = widget.dataSource;
    final String bookId = widget.bookId;
    _catalogLoading = true;
    try {
      if (dataSource case final ReaderCatalogRefreshDataSource refreshable) {
        await refreshable.refreshCatalog(bookId);
      }
      if (!_isSessionForSource(generation, bookId, dataSource)) return;
      final page = await dataSource.loadChapterCatalog(
        bookId,
        pageSize: _ComicReaderViewState._catalogPageSize,
      );
      if (!_isSessionForSource(generation, bookId, dataSource)) return;
      final current = _currentChapter;
      _mergeCatalog(page, requestedCursor: null, replacing: true);
      if (current != null && !_catalogById.containsKey(current.id)) {
        _rememberChapter(current);
      }
      if (current != null) {
        _currentChapter = _catalogById[current.id] ?? current;
      }
      _publishSnapshot();
    } on Object {
      // A silent background signal must never interrupt an active chapter.
    } finally {
      if (_isSessionForSource(generation, bookId, dataSource)) {
        _catalogLoading = false;
        _activeCatalogRevision?.value++;
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _refreshBookFromHost() async {
    final ReaderBookRefreshCapability? capability =
        widget.bookRefreshCapability;
    if (capability == null || _bookRefreshLoading) return;
    if (mounted) setState(() => _bookRefreshLoading = true);
    _activeCatalogRevision?.value++;
    try {
      await capability.refresh(widget.bookId);
      await _refreshCatalogFromHost();
      final int generation = _sessionGeneration;
      final ComicBookInfo book = await widget.dataSource.loadBookInfo(
        widget.bookId,
      );
      if (!_isSessionForSource(generation, widget.bookId, widget.dataSource) ||
          !mounted) {
        return;
      }
      setState(() => _book = book);
      _publishSnapshot();
    } catch (error) {
      await _reportFailure(_asFailure(error, ReaderFailureKind.data));
    } finally {
      if (mounted) setState(() => _bookRefreshLoading = false);
      _activeCatalogRevision?.value++;
    }
  }

  Future<void> _initialize({
    int? generation,
    ComicReaderPreferences? preferenceOverride,
  }) async {
    final int session = generation ?? ++_sessionGeneration;
    final int navigation = _navigationGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource dataSource = widget.dataSource;
    final ComicReaderStateStore store = widget.stateStore;

    try {
      if (bookId.trim().isEmpty) {
        throw StateError('Comic book ID must contain visible text.');
      }
      // All five reads start together. State failures are recoverable and do
      // not discard usable book/catalog data.
      final Future<_Result<ComicBookInfo>> bookFuture = _captureCall(
        () => dataSource.loadBookInfo(bookId),
      );
      final Future<_Result<ComicChapterCatalogPage>> catalogFuture =
          _captureCall(
            () => dataSource.loadChapterCatalog(
              bookId,
              pageSize: _ComicReaderViewState._catalogPageSize,
            ),
          );
      final _BookStoreKey stateKey = _BookStoreKey(store, bookId);
      final Future<_Result<ComicReaderProgress?>> progressFuture = _captureCall(
        () async {
          await _progressQueueFor(store).waitFor(bookId);
          return store.loadProgress(bookId);
        },
      );
      final Future<_Result<ComicReaderPreferences?>> preferencesFuture =
          preferenceOverride != null
          ? Future<_Result<ComicReaderPreferences?>>.value(
              _Result<ComicReaderPreferences?>(value: preferenceOverride),
            )
          : _captureCall(() async {
              await (_preferenceWrites[store] ?? Future<void>.value());
              return store.loadPreferences();
            });
      final Future<_Result<List<ComicReaderBookmark>>> bookmarksFuture =
          _captureCall(() async {
            await (_bookmarkWrites[stateKey] ?? Future<void>.value());
            return store.loadBookmarks(bookId);
          });
      final _Result<ComicBookInfo> bookResult = await bookFuture;
      final _Result<ComicChapterCatalogPage> catalogResult =
          await catalogFuture;
      final _Result<ComicReaderProgress?> savedResult = await progressFuture;
      final _Result<ComicReaderPreferences?> preferencesResult =
          await preferencesFuture;
      final _Result<List<ComicReaderBookmark>> bookmarksResult =
          await bookmarksFuture;
      if (!_isSession(session, bookId, dataSource, store)) return;
      if (bookResult.error != null) throw bookResult.error!;
      if (catalogResult.error != null) throw catalogResult.error!;
      final ComicBookInfo book = bookResult.value!;
      final ComicChapterCatalogPage firstPage = catalogResult.value!;
      _validateBook(book, bookId);
      _mergeCatalog(firstPage, requestedCursor: null);
      _book = book;
      _preferences =
          (preferenceOverride ??
                  preferencesResult.value ??
                  ComicReaderPreferences.defaults)
              .normalized();
      _preferencesAuthoritative =
          preferenceOverride != null || preferencesResult.error == null;
      final List<ComicReaderBookmark> loadedBookmarks =
          List<ComicReaderBookmark>.unmodifiable(
            bookmarksResult.value ?? const <ComicReaderBookmark>[],
          );
      try {
        _validateBookmarks(loadedBookmarks, bookId);
        _bookmarks = loadedBookmarks;
      } catch (error) {
        _bookmarks = const <ComicReaderBookmark>[];
        unawaited(_reportFailure(_stateFailure(error)));
      }
      if (savedResult.error != null) {
        unawaited(_reportFailure(_stateFailure(savedResult.error!)));
      }
      if (preferencesResult.error != null && preferenceOverride == null) {
        unawaited(_reportFailure(_stateFailure(preferencesResult.error!)));
      }
      if (bookmarksResult.error != null) {
        unawaited(_reportFailure(_stateFailure(bookmarksResult.error!)));
      }
      if (_catalog.isEmpty) {
        setState(() => _loading = false);
        _publishSnapshot();
        unawaited(
          _notify(
            () => (widget.observer ?? const ComicReaderObserver())
                .onSessionStarted(bookId),
          ),
        );
        return;
      }
      final int? initialIndex = widget.initialChapterIndex;
      final ComicReaderProgress? saved = initialIndex == null
          ? savedResult.value
          : null;
      ComicChapterInfo target = _catalog.first;
      if (initialIndex != null) {
        target = await _chapterAtIndex(initialIndex);
      } else if (saved != null) {
        final ComicChapterInfo? restored = await _resolveSavedChapter(saved);
        if (restored != null) target = restored;
      }
      if (!_isSession(session, bookId, dataSource, store) ||
          !_isNavigation(navigation)) {
        return;
      }
      await _openChapter(
        (_) => target,
        restore: _supportsPreciseProgress ? saved : null,
      );
      if (!_isSession(session, bookId, dataSource, store)) return;
      unawaited(
        _notify(
          () => (widget.observer ?? const ComicReaderObserver())
              .onSessionStarted(bookId),
        ),
      );
    } catch (error) {
      if (!_isSession(session, bookId, dataSource, store)) return;
      final ReaderFailure failure = _asFailure(
        error,
        ReaderFailureKind.data,
        code: 'comic_reader_initial_load_failed',
        location: '加载漫画信息、目录或首章',
      );
      setState(() {
        _loading = false;
        _failure = failure;
      });
      _publishSnapshot();
      unawaited(_reportFailure(failure));
    }
  }

  Future<ComicChapterInfo?> _resolveSavedChapter(
    ComicReaderProgress saved,
  ) async {
    if (saved.chapterId.trim().isEmpty || saved.chapterIndex < 0) {
      unawaited(
        _reportFailure(
          const ReaderFailure(
            ReaderFailureKind.persistence,
            '已保存的漫画进度无效，已从首章开始',
          ),
        ),
      );
      return null;
    }
    final ComicChapterInfo? known = _catalogById[saved.chapterId];
    if (known != null) return known;
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    bool isCurrent() => _isSessionForSource(session, bookId, source);
    final ComicChapterInfo? byIndex = saved.chapterIndex < _catalogTotal
        ? await _chapterAtIndex(saved.chapterIndex)
        : null;
    if (!isCurrent()) return null;
    if (byIndex?.id == saved.chapterId) return byIndex;

    // A catalog refresh can move a chapter to a different page. Resolve its
    // stable ID before using its old index as a fallback.
    while (_catalogHasMore) {
      final loaded = await _loadNextCatalogPage(throwOnFailure: true);
      if (!isCurrent()) return null;
      if (!loaded) throw StateError('The comic catalog is being refreshed.');
      final chapter = _catalogById[saved.chapterId];
      if (chapter != null) return chapter;
    }
    return byIndex;
  }

  Future<void> _openChapterById(
    String chapterId, {
    ComicReaderProgress? restore,
  }) async {
    final String id = chapterId.trim();
    if (id.isEmpty) return;
    await _openChapter((navigation) async {
      ComicChapterInfo? chapter = _catalogById[id];
      while (chapter == null && _catalogHasMore && _isNavigation(navigation)) {
        final loaded = await _loadNextCatalogPage(throwOnFailure: true);
        if (!loaded) break;
        chapter = _catalogById[id];
      }
      if (chapter == null) {
        throw const ReaderFailure(ReaderFailureKind.data, '暂时无法定位指定漫画章节');
      }
      return chapter;
    }, restore: restore);
  }

  Future<void> _openChapter(
    FutureOr<ComicChapterInfo> Function(int navigation) resolveChapter, {
    ComicReaderProgress? restore,
    bool forceRefresh = false,
    bool reloadImages = false,
  }) async {
    if (!mounted || _disposed) return;
    final ComicReaderProgress? checkpoint = _progress;
    if (checkpoint != null) {
      unawaited(
        _queueProgressSave(
          store: widget.stateStore,
          bookId: widget.bookId,
          progress: checkpoint,
        ),
      );
    }
    _saveTimer?.cancel();
    _preloader?.cancel();
    _predecodedImages.clear();
    _layoutOffset = null;
    _restoring = false;
    // Own the navigation before waiting for catalog metadata or chapter content.
    final int navigation = ++_navigationGeneration;
    _retryChapterOpen = () => _openChapter(
      resolveChapter,
      restore: restore,
      forceRefresh: forceRefresh,
      reloadImages: reloadImages,
    );
    setState(() {
      _loading = true;
      _failure = null;
      _boundaryLoads.clear();
      _boundaryFailures.clear();
      _afterBoundaryIndex = null;
    });
    _publishSnapshot();
    try {
      final info = await resolveChapter(navigation);
      if (!_isNavigation(navigation)) return;
      _retryChapterOpen = () => _openChapter(
        (_) => info,
        restore: restore,
        forceRefresh: true,
        reloadImages: reloadImages,
      );
      final ComicChapterContent content = await _loadContent(
        info,
        forceRefresh: forceRefresh,
        reloadImages: reloadImages,
      );
      if (!_isNavigation(navigation)) return;
      if (forceRefresh) {
        _imageCache.removeChapter(info.id);
        // Reloads commonly return the same page IDs and content versions.
        // Recreate their mounted tiles so they resolve fresh bytes as well.
        _imageKeys.removeWhere((key, _) => key.startsWith('${info.id}\u0000'));
      }
      _window
        ..clear()
        ..add(_LoadedComicChapter(info, content));
      _trimWindow(aroundIndex: info.index);
      _currentChapter = info;
      _retryChapterOpen = null;
      final ComicReaderProgress? resolvedRestore = _progressForContent(
        info,
        content,
        restore,
      );
      _progress = resolvedRestore;
      _restoredProgress = _supportsPreciseProgress && restore != null
          ? resolvedRestore
          : null;
      if (resolvedRestore != null) _scheduleProgressSave();
      _loading = false;
      _failure = null;
      _restoring = true;
      if (_foreground && resolvedRestore != null) {
        final targetImage = content.images.firstWhere(
          (image) => image.id == resolvedRestore.imageId,
        );
        _imageCache.load(info.id, targetImage).ignore();
      }
      _startChapterPreload();
      if (mounted) setState(() {});
      _publishSnapshot();
      unawaited(
        _notify(
          () => (widget.observer ?? const ComicReaderObserver())
              .onChapterChanged(info),
        ),
      );
      unawaited(_syncAwake());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_isNavigation(navigation)) return;
        _restorePosition(resolvedRestore);
        _restoring = false;
        if (content.images.isEmpty) {
          unawaited(_loadNextAdjacent(info.index + 1));
        }
      });
    } catch (error) {
      if (!_isNavigation(navigation)) return;
      final ReaderFailure failure = _asFailure(
        error,
        ReaderFailureKind.data,
        code: 'comic_chapter_load_failed',
        location: '打开漫画章节',
      );
      setState(() {
        _loading = false;
        _failure = failure;
      });
      _publishSnapshot();
      unawaited(_reportFailure(failure));
    }
  }

  ComicReaderProgress? _progressForContent(
    ComicChapterInfo info,
    ComicChapterContent content,
    ComicReaderProgress? requested,
  ) {
    if (content.images.isEmpty) return null;
    int imageIndex = 0;
    double imageFraction = 0;
    if (requested != null && requested.chapterId == info.id) {
      final int requestedIndex = content.images.indexWhere(
        (ComicImageInfo image) => image.id == requested.imageId,
      );
      if (requestedIndex >= 0 &&
          requested.imageFraction.isFinite &&
          requested.imageFraction >= 0 &&
          requested.imageFraction <= 1) {
        imageIndex = requestedIndex;
        imageFraction = requested.imageFraction;
      }
    }
    final double chapterFraction =
        (imageIndex + imageFraction) / content.images.length;
    final int total = _catalogTotal > 0 ? _catalogTotal : info.index + 1;
    return ComicReaderProgress(
      chapterId: info.id,
      imageId: content.images[imageIndex].id,
      imageFraction: imageFraction,
      chapterIndex: info.index,
      chapterFraction: chapterFraction.clamp(0, 1).toDouble(),
      bookFraction: ((info.index + chapterFraction) / total)
          .clamp(0, 1)
          .toDouble(),
    );
  }

  Future<ComicChapterContent> _loadContent(
    ComicChapterInfo info, {
    bool forceRefresh = false,
    bool reloadImages = false,
  }) {
    if (forceRefresh) {
      _contentEpochs[info.id] = (_contentEpochs[info.id] ?? 0) + 1;
      _contentCache.remove(info.id);
      _contentLoads.remove(info.id);
    }
    final ComicChapterContent? cached = _contentCache.remove(info.id);
    if (cached != null) {
      _contentCache[info.id] = cached;
      return Future<ComicChapterContent>.value(cached);
    }
    final Future<ComicChapterContent>? existing = _contentLoads[info.id];
    if (existing != null) return existing;
    final int session = _sessionGeneration;
    final int contentEpoch = _contentEpochs[info.id] ?? 0;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    final loadContent =
        reloadImages && source is ComicReaderChapterReloadDataSource
        ? (source as ComicReaderChapterReloadDataSource).reloadChapterContent
        : source.loadChapterContent;
    late final Future<ComicChapterContent> load;
    load = loadContent(bookId, info.id).then((ComicChapterContent content) {
      _validateContent(content, info, refreshedManifest: reloadImages);
      if (_isSessionForSource(session, bookId, source) &&
          contentEpoch == (_contentEpochs[info.id] ?? 0) &&
          identical(_contentLoads[info.id], load)) {
        _contentCache[info.id] = content;
        while (_contentCache.length >
            _ComicReaderViewState._metadataWindowLimit) {
          _contentCache.remove(_contentCache.keys.first);
        }
      }
      return content;
    });
    _contentLoads[info.id] = load;
    load.whenComplete(() {
      if (identical(_contentLoads[info.id], load)) {
        _contentLoads.remove(info.id);
      }
    }).ignore();
    return load;
  }

  Future<void> _loadNextAdjacent(int index) async {
    if (_disposed ||
        _loading ||
        index < 0 ||
        (_catalogTotal > 0 && index >= _catalogTotal) ||
        !_isNextBoundaryCursor(index) ||
        _window.any((chapter) => chapter.info.index == index)) {
      return;
    }
    // Scrolling and preloading share the append so the preloader can wait
    // for a chapter already being fetched at the end of the reading surface.
    final active = _boundaryLoads[index];
    if (active != null) return active.future;
    final load = Completer<void>();
    _boundaryLoads[index] = load;
    if (mounted) setState(() => _boundaryFailures.remove(index));
    final int navigation = _navigationGeneration;
    var scanAdvanced = false;
    try {
      final ComicChapterInfo info = await _chapterAtIndex(index);
      if (!_isNavigation(navigation)) return;
      final ComicChapterContent content = await _loadContent(info);
      if (!_isNavigation(navigation)) return;
      if (content.images.isEmpty && info.index != _currentChapter?.index) {
        if (!_isNextBoundaryCursor(index)) return;
        setState(() => _afterBoundaryIndex = index + 1);
        scanAdvanced = true;
        return;
      }
      if (!_isNextBoundaryCursor(index)) return;
      setState(() {
        _afterBoundaryIndex = index + 1;
        _window
          ..add(_LoadedComicChapter(info, content))
          ..sort((a, b) => a.info.index.compareTo(b.info.index));
        _trimWindow(aroundIndex: _currentChapter?.index ?? info.index);
      });
    } catch (error) {
      if (!_isNavigation(navigation)) return;
      final ReaderFailure failure = _asFailure(error, ReaderFailureKind.data);
      setState(() => _boundaryFailures[index] = failure);
      unawaited(_reportFailure(failure));
    } finally {
      if (identical(_boundaryLoads[index], load)) {
        _boundaryLoads.remove(index);
        if (mounted && _isNavigation(navigation)) setState(() {});
        if (_isNavigation(navigation) && scanAdvanced) {
          unawaited(_loadNextAdjacent(index + 1));
        }
      }
      load.complete();
    }
  }

  bool _isNextBoundaryCursor(int index) {
    if (_window.isEmpty) return false;
    final int expected = _afterBoundaryIndex ?? _window.last.info.index + 1;
    return index == expected;
  }

  Future<ComicChapterInfo> _chapterAtIndex(int index) async {
    final ComicChapterInfo? known = _catalogByIndex[index];
    if (known != null) return known;
    final Future<ComicChapterInfo>? existing = _chapterInfoLoads[index];
    if (existing != null) return existing;
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    late final Future<ComicChapterInfo> load;
    load = source.loadChapterAtIndex(bookId, index).then((info) {
      _validateChapterInfo(info, expectedIndex: index);
      if (!_isSessionForSource(session, bookId, source)) {
        throw StateError('Stale comic chapter request.');
      }
      _rememberChapter(info);
      return info;
    });
    _chapterInfoLoads[index] = load;
    load.whenComplete(() {
      if (identical(_chapterInfoLoads[index], load)) {
        _chapterInfoLoads.remove(index);
      }
    }).ignore();
    return load;
  }

  void _trimWindow({required int aroundIndex}) {
    while (_window.length > _ComicReaderViewState._metadataWindowLimit) {
      final int firstDistance = (_window.first.info.index - aroundIndex).abs();
      final int lastDistance = (_window.last.info.index - aroundIndex).abs();
      if (firstDistance > lastDistance) {
        _window.removeAt(0);
      } else {
        final _LoadedComicChapter removed = _window.removeLast();
        _afterBoundaryIndex = removed.info.index;
      }
    }
    final Set<String> retained = _window.map((e) => e.info.id).toSet();
    _imageCache.retainGeometry(retained);
    _imageKeys.removeWhere((key, _) {
      final bool remove = !retained.contains(key.split('\u0000').first);
      if (remove) _imageRetryCoordinator.remove(key);
      return remove;
    });
    for (final String id in _contentCache.keys.toList()) {
      if (!retained.contains(id)) _contentCache.remove(id);
    }
  }

  Future<void> _nextChapter() async {
    final ComicChapterInfo? current = _currentChapter;
    if (current == null) return;
    final int next = current.index + 1;
    if (_catalogTotal > 0 && next >= _catalogTotal) return;
    await _openChapter((_) => _chapterAtIndex(next));
  }

  Future<void> _previousChapter() async {
    final ComicChapterInfo? current = _currentChapter;
    if (current == null || current.index <= 0) return;
    await _openChapter((_) => _chapterAtIndex(current.index - 1));
  }

  Future<void> _refreshCurrentChapter() async {
    final retry = _retryChapterOpen;
    if (retry != null) {
      await retry();
      return;
    }
    final ComicChapterInfo? target = _currentChapter;
    if (target == null) return;
    await _openChapter((_) => target, restore: _progress, forceRefresh: true);
  }

  Future<void> _reloadCurrentChapter() async {
    final target = _currentChapter;
    if (target == null || _loading) return;
    await _openChapter(
      (_) => target,
      restore: _progress,
      forceRefresh: true,
      reloadImages: true,
    );
  }

  double get _progressProbeOffset =>
      _viewportHeight * _ComicReaderViewState._progressProbeFraction;

  double _offsetForImageAnchor(
    _ComicImageEntry entry,
    double start,
    double fraction,
  ) {
    if (entry.image.index == 0 && fraction == 0) {
      return start - _ComicReaderViewState._chapterHeaderExtent;
    }
    return _topPadding + start + entry.extent * fraction - _progressProbeOffset;
  }

  void _restorePosition(ComicReaderProgress? saved) {
    if (!_scrollController.hasClients || _window.isEmpty) return;
    final chapterId = saved?.chapterId ?? _currentChapter?.id;
    double offset = 0;
    for (var index = 0; index < _entryCache.length; index++) {
      final entry = _entryCache[index];
      if (entry is! _ComicImageEntry || entry.chapter.info.id != chapterId) {
        continue;
      }
      if (saved != null && entry.image.id != saved.imageId) continue;
      offset = _offsetForImageAnchor(
        entry,
        _entryStarts[index],
        saved?.imageFraction.clamp(0, 1) ?? 0,
      );
      break;
    }
    _scrollController.jumpTo(
      offset.clamp(0, _scrollController.position.maxScrollExtent),
    );
    _updateProgressFromScroll();
  }

  void _handleScroll() {
    if (_disposed || _restoring || !_scrollController.hasClients) return;
    // Layout corrections do not notify the controller. Scrolling takes over
    // from the restored point immediately, even while images are still loading.
    _restoredProgress = null;
    _imageRetryCoordinator.onViewportChanged();
    _updateProgressFromScroll();
    final ScrollPosition position = _scrollController.position;
    final double trigger = position.viewportDimension * 1.5;
    if (position.extentAfter < trigger && _window.isNotEmpty) {
      unawaited(
        _loadNextAdjacent(_afterBoundaryIndex ?? _window.last.info.index + 1),
      );
    }
  }

  bool _isImageNearViewport(String key) {
    final RenderBox? surface =
        _readingSurfaceKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? image =
        _imageKeys[key]?.currentContext?.findRenderObject() as RenderBox?;
    if (surface == null ||
        image == null ||
        !surface.hasSize ||
        !image.hasSize) {
      return false;
    }
    final double surfaceTop = surface.localToGlobal(Offset.zero).dy;
    final double imageTop = image.localToGlobal(Offset.zero).dy - surfaceTop;
    final double padding = surface.size.height * .75;
    return imageTop + image.size.height >= -padding &&
        imageTop <= surface.size.height + padding;
  }

  void _updateProgressFromScroll() {
    if (_restoredProgress != null ||
        _entryCache.isEmpty ||
        _viewportWidth <= 0) {
      return;
    }
    // Use the extents that the current viewport uses. A fetched image's
    // new height may be known before its next layout pass.
    final top = _scrollController.offset - _topPadding;
    final probe = top <= 0 ? 0.0 : top + _progressProbeOffset;
    final probeIndex = _entryIndexAt(probe);
    var index = probeIndex;
    while (index < _entryCache.length &&
        _entryCache[index] is! _ComicImageEntry) {
      index++;
    }
    if (index == _entryCache.length) {
      // A short viewport can put the probe in the footer or bottom padding.
      index = probeIndex - 1;
      while (index >= 0 && _entryCache[index] is! _ComicImageEntry) {
        index--;
      }
    }
    if (index < 0) return;
    final selected = _entryCache[index] as _ComicImageEntry;
    final double fraction = ((probe - _entryStarts[index]) / selected.extent)
        .clamp(0, 1);
    final _LoadedComicChapter chapter = selected.chapter;
    final int imageIndex = selected.image.index.clamp(
      0,
      chapter.content.images.length - 1,
    );
    final double chapterFraction = chapter.content.images.isEmpty
        ? 0
        : (imageIndex + fraction) / chapter.content.images.length;
    final int total = _catalogTotal > 0
        ? _catalogTotal
        : _catalogByIndex.keys.fold<int>(1, (max, value) {
            final int count = value + 1;
            return count > max ? count : max;
          });
    final ComicReaderProgress next = ComicReaderProgress(
      chapterId: chapter.info.id,
      imageId: selected.image.id,
      imageFraction: fraction,
      chapterIndex: chapter.info.index,
      chapterFraction: chapterFraction.clamp(0, 1).toDouble(),
      bookFraction: ((chapter.info.index + chapterFraction) / total)
          .clamp(0, 1)
          .toDouble(),
    );
    final ComicReaderProgress? previous = _progress;
    final bool chapterChanged = _currentChapter?.id != chapter.info.id;
    final bool positionChanged =
        previous?.chapterId != next.chapterId ||
        previous?.imageId != next.imageId ||
        (previous?.imageFraction ?? -1) != next.imageFraction;
    _progress = next;
    if (chapterChanged) {
      _currentChapter = chapter.info;
      if (mounted) setState(() {});
      unawaited(
        _notify(
          () => (widget.observer ?? const ComicReaderObserver())
              .onChapterChanged(chapter.info),
        ),
      );
    }
    if (chapterChanged || (_supportsPreciseProgress && positionChanged)) {
      _scheduleProgressSave();
    }
    _scheduleSnapshotPublish();
    _startChapterPreload(imageIndex: imageIndex);
  }

  void _startChapterPreload({int? imageIndex}) {
    if (_disposed || _loading || !_foreground || _currentChapter == null) {
      return;
    }
    final chapters = _window.where((c) => c.info.id == _currentChapter!.id);
    if (chapters.isEmpty) return;
    final chapter = chapters.first;
    final int anchor = math.max(
      0,
      imageIndex ??
          chapter.content.images.indexWhere(
            (image) => image.id == _progress?.imageId,
          ),
    );
    final int navigation = _navigationGeneration;
    (_preloader ??= ComicChapterPreloader(
      _imageCache,
      onProgress: _updateChapterCacheProgress,
      predecodedImages: _predecodedImages,
    )).start(
      chapter.content,
      initialImageIndex: anchor,
      followingChapterCount: widget.chapterPreloadCount,
      followingChapter: (int offset) async {
        final int index = chapter.info.index + offset;
        if (!_isNavigation(navigation) ||
            (_catalogTotal > 0 && index >= _catalogTotal)) {
          return null;
        }
        if (offset == 1) {
          await _loadNextAdjacent(index);
          if (!_isNavigation(navigation)) return null;
          final Iterable<_LoadedComicChapter> adjacent = _window.where(
            (_LoadedComicChapter item) => item.info.index == index,
          );
          return adjacent.isEmpty ? null : adjacent.first.content;
        }
        final ComicChapterInfo info = await _chapterAtIndex(index);
        if (!_isNavigation(navigation)) return null;
        final ComicChapterContent content = await _loadContent(info);
        return _isNavigation(navigation) ? content : null;
      },
    );
    _predecodedImages.prepareChapter(
      chapter.content,
      _imageCache,
      imageIndex: anchor,
      pixelWidth: _viewportPixelWidth,
      maximumImagePixels: _decodeBudget.maximumImagePixels,
    );
  }

  void _updateChapterCacheProgress(
    ComicChapterContent content,
    int cachedImageCount,
    int failedImageCount,
  ) {
    if (_disposed) return;
    final ComicChapterInfo? existing = _catalogById[content.chapterId];
    if (existing == null) return;
    final int imageCount = content.images.length;
    final bool finished = cachedImageCount + failedImageCount >= imageCount;
    final ReaderChapterAvailability availability =
        failedImageCount > 0 && finished
        ? ReaderChapterAvailability.failed
        : cachedImageCount == imageCount
        ? ReaderChapterAvailability.downloaded
        : ReaderChapterAvailability.downloading;
    final updated = ComicChapterInfo(
      id: existing.id,
      title: existing.title,
      index: existing.index,
      availability: availability,
      imageCount: imageCount,
      cachedImageCount: cachedImageCount,
      failedImageCount: failedImageCount,
      manifestCached: true,
      hasBeenRead: existing.hasBeenRead,
    );
    _catalogById[updated.id] = updated;
    _catalogByIndex[updated.index] = updated;
    final int catalogIndex = _catalog.indexWhere(
      (ComicChapterInfo chapter) => chapter.id == updated.id,
    );
    if (catalogIndex >= 0) _catalog[catalogIndex] = updated;
    for (var index = 0; index < _window.length; index++) {
      final loaded = _window[index];
      if (loaded.info.id == updated.id) {
        _window[index] = _LoadedComicChapter(updated, loaded.content);
      }
    }
    if (_currentChapter?.id == updated.id) {
      _currentChapter = updated;
      if (finished || cachedImageCount == 0) _scheduleSnapshotPublish();
    }
    final revision = _activeCatalogRevision;
    if (revision != null) revision.value++;
  }

  double? _takeLayoutOffset() {
    final offset = _layoutOffset;
    _layoutOffset = null;
    return offset;
  }

  void _scheduleDimensionsUpdate() {
    if (_disposed || _dimensionsUpdateScheduled) return;
    _dimensionsUpdateScheduled = true;
    // Update the row before the next paint. A microtask coalesces simultaneous
    // measurements and keeps setState out of a synchronous tile build.
    scheduleMicrotask(() {
      _dimensionsUpdateScheduled = false;
      if (mounted && !_disposed) setState(() {});
    });
  }

  void _scheduleProgressSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(_ComicReaderViewState._saveDelay, _flushProgress);
  }
}
