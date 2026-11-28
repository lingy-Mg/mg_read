/// Session preference writes, metadata validation and image layout indexing.
/// The host owns persistence; every presentation field participates in write
/// deduplication and failed-write recovery.
part of 'comic_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

extension _ComicReaderPreferences on _ComicReaderViewState {
  Future<void> _savePreferences(
    ComicReaderPreferences value, {
    ComicReaderStateStore? store,
  }) {
    final ComicReaderPreferences normalized = value.normalized();
    final ComicReaderStateStore targetStore = store ?? widget.stateStore;
    final String writeKey =
        '${normalized.brightness}\u0000${normalized.imageSpacing}\u0000'
        '${normalized.keepScreenOn}\u0000${normalized.immersiveMode}\u0000'
        '${normalized.pageTurnShortcuts}\u0000${normalized.pageTurnFraction}\u0000'
        '${normalized.pageTurnLayout.name}\u0000${normalized.singleHandMode}\u0000'
        '${normalized.contentWidthFraction}';
    if (_lastPreferenceWriteKeys[targetStore] == writeKey) {
      return _preferenceWrites[targetStore] ?? Future<void>.value();
    }
    _lastPreferenceWriteKeys[targetStore] = writeKey;
    return _enqueueStoreWrite(
      _preferenceWrites,
      targetStore,
      () => targetStore.savePreferences(normalized),
      (Object error) {
        if (_lastPreferenceWriteKeys[targetStore] == writeKey) {
          _lastPreferenceWriteKeys.remove(targetStore);
        }
        if (identical(targetStore, widget.stateStore) &&
            normalized.brightness == _preferences.brightness &&
            normalized.imageSpacing == _preferences.imageSpacing &&
            normalized.contentWidthFraction ==
                _preferences.contentWidthFraction &&
            normalized.keepScreenOn == _preferences.keepScreenOn &&
            normalized.immersiveMode == _preferences.immersiveMode &&
            normalized.pageTurnShortcuts == _preferences.pageTurnShortcuts &&
            normalized.pageTurnFraction == _preferences.pageTurnFraction &&
            normalized.pageTurnLayout == _preferences.pageTurnLayout &&
            normalized.singleHandMode == _preferences.singleHandMode) {
          _preferencesDirty = true;
        }
        if (!_disposed && identical(targetStore, widget.stateStore)) {
          unawaited(_reportFailure(_stateFailure(error)));
        }
      },
    );
  }

  Future<void> _commitPreferences() {
    if (!_preferencesDirty) {
      return _preferenceWrites[widget.stateStore] ?? Future<void>.value();
    }
    _preferencesDirty = false;
    return _savePreferences(_preferences);
  }

  Future<void> _enqueueStoreWrite<K>(
    Map<K, Future<void>> queue,
    K key,
    Future<void> Function() operation,
    void Function(Object error) onError,
  ) {
    final Future<void> previous = queue[key] ?? Future<void>.value();
    late final Future<void> next;
    next = previous
        .then((_) => Future<void>.sync(operation))
        .catchError((Object error, StackTrace stackTrace) => onError(error))
        .whenComplete(() {
          if (identical(queue[key], next)) queue.remove(key);
        });
    queue[key] = next;
    return next;
  }

  Future<void> _loadPlatformCapabilities() async {
    try {
      final ReaderPlatformCapabilities capabilities = await ReaderPlatform
          .instance
          .capabilities();
      if (_disposed) return;
      setState(() => _platformCapabilities = capabilities);
      unawaited(_syncAwake());
    } catch (error) {
      if (!_disposed) {
        unawaited(
          _reportFailure(_asFailure(error, ReaderFailureKind.platform)),
        );
      }
    }
  }

  void _handleLifecycle(AppLifecycleState state) {
    final ReaderLifecycleState normalized = switch (state) {
      AppLifecycleState.resumed => ReaderLifecycleState.foreground,
      AppLifecycleState.inactive => ReaderLifecycleState.inactive,
      AppLifecycleState.hidden ||
      AppLifecycleState.paused => ReaderLifecycleState.background,
      AppLifecycleState.detached => ReaderLifecycleState.detached,
    };
    if (_lifecycleState == normalized) return;
    _lifecycleState = normalized;
    _foreground = normalized == ReaderLifecycleState.foreground;
    if (_foreground) {
      unawaited(_refreshMemoryBudget());
      _startChapterPreload();
      unawaited(_syncAwake());
    } else {
      _stopMemoryBudgetRefresh();
      _preloader?.cancel();
      unawaited(_releaseAwake());
      unawaited(_flushProgress());
      if (_preferencesDirty) unawaited(_commitPreferences());
    }
    final ComicReaderProgress? progress = _progress;
    unawaited(
      _notify(
        () => (widget.observer ?? const ComicReaderObserver())
            .onLifecycleChanged(normalized, progress),
      ),
    );
  }

  Future<void> _syncAwake() {
    _awakeWrite = _awakeWrite.then(
      (_) async {
        await _reconcileAwake();
        await _syncVolumeKeyHandling();
      },
      onError: (_) async {
        await _reconcileAwake();
        await _syncVolumeKeyHandling();
      },
    );
    return _awakeWrite;
  }

  Future<void> _syncVolumeKeyHandling() async {
    final bool enabled =
        !_disposed &&
        _foreground &&
        _currentChapter != null &&
        !_settingsVisible &&
        !_controlsVisible &&
        _preferences.pageTurnShortcuts;
    try {
      await ReaderPlatform.instance.setVolumeKeyPageTurningEnabled(enabled);
    } catch (_) {
      // Hosts without the optional native volume bridge keep desktop input.
    }
  }

  Future<void> _disableVolumeKeyHandling() async {
    try {
      await ReaderPlatform.instance.setVolumeKeyPageTurningEnabled(false);
    } catch (_) {
      // Test hosts and older embedders may not expose the optional method.
    }
  }

  Future<void> _reconcileAwake() async {
    final bool keep =
        _preferences.keepScreenOn && _platformCapabilities.keepScreenOn;
    final bool immersive =
        !_settingsVisible &&
        !_controlsVisible &&
        _preferences.immersiveMode &&
        _platformCapabilities.immersiveMode;
    final bool wanted =
        !_disposed &&
        _foreground &&
        _currentChapter != null &&
        (keep || immersive);
    try {
      if (wanted) {
        await ScreenAwakeCoordinator.instance.acquire(
          _awakeHolder,
          keepScreenOn: keep,
          immersiveMode: immersive,
        );
      } else {
        await ScreenAwakeCoordinator.instance.release(_awakeHolder);
      }
    } catch (error) {
      unawaited(_reportFailure(_asFailure(error, ReaderFailureKind.platform)));
    }
  }

  Future<void> _releaseAwake() {
    // `release` removes the holder synchronously before its platform Future is
    // returned, so background/dispose never queue behind a hung acquire.
    try {
      return ScreenAwakeCoordinator.instance.release(_awakeHolder).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        unawaited(
          _reportFailure(_asFailure(error, ReaderFailureKind.platform)),
        );
      });
    } catch (error) {
      unawaited(_reportFailure(_asFailure(error, ReaderFailureKind.platform)));
      return Future<void>.value();
    }
  }

  Future<void> _requestExit() {
    final Future<void>? current = _exitRequest;
    if (current != null) return current;
    final ComicReaderProgress? progress = _progress;
    final ComicReaderObserver observer =
        widget.observer ?? const ComicReaderObserver();
    final Future<void> request = () async {
      unawaited(_flushProgress());
      if (_preferencesDirty) unawaited(_commitPreferences());
      unawaited(_releaseAwake());
      await _notify(() => observer.onExitRequested(progress));
    }();
    _exitRequest = request.whenComplete(() => _exitRequest = null);
    return _exitRequest!;
  }

  Future<void> _setSettingsVisible(bool value) async {
    if (_disposed || _settingsVisible == value) return;
    _settingsVisible = value;
    final Future<void> sync = _syncAwake();
    if (!_preferences.immersiveMode ||
        !_platformCapabilities.immersiveMode ||
        !_foreground ||
        _currentChapter == null) {
      return;
    }
    await sync;
  }

  void _setControlsVisible(bool value) {
    if (_disposed || _controlsVisible == value) return;
    setState(() => _controlsVisible = value);
    _publishSnapshot();
    unawaited(_syncAwake());
  }

  void _publishSnapshot() {
    _controller.updateSnapshot(
      ComicReaderSnapshot(
        isReady: _currentChapter != null && _failure == null,
        isLoading: _loading,
        controlsVisible: _controlsVisible,
        book: _book,
        chapter: _currentChapter,
        progress: _progress,
        failure: _failure,
      ),
      owner: _controllerOwner,
    );
  }

  void _scheduleSnapshotPublish() {
    if (_snapshotTimer?.isActive ?? false) return;
    _snapshotTimer = Timer(const Duration(milliseconds: 80), () {
      if (!_disposed) _publishSnapshot();
    });
  }

  Future<bool> _loadNextCatalogPage({bool throwOnFailure = false}) async {
    if (_catalogLoading || !_catalogHasMore) return false;
    final String? cursor = _catalogCursor;
    final int session = _sessionGeneration;
    final String bookId = widget.bookId;
    final ComicReaderDataSource source = widget.dataSource;
    _catalogLoading = true;
    if (mounted) setState(() {});
    try {
      final ComicChapterCatalogPage page = await source.loadChapterCatalog(
        bookId,
        cursor: cursor,
        pageSize: _ComicReaderViewState._catalogPageSize,
      );
      if (!_isSessionForSource(session, bookId, source)) return false;
      _mergeCatalog(page, requestedCursor: cursor);
      return true;
    } catch (error) {
      if (_isSessionForSource(session, bookId, source)) {
        if (throwOnFailure) rethrow;
        unawaited(_reportFailure(_asFailure(error, ReaderFailureKind.data)));
      }
      return false;
    } finally {
      if (_isSessionForSource(session, bookId, source)) {
        _catalogLoading = false;
        if (mounted) setState(() {});
      }
    }
  }

  void _mergeCatalog(
    ComicChapterCatalogPage page, {
    required String? requestedCursor,
    bool replacing = false,
  }) {
    if (page.total < 0 ||
        (!replacing && _catalogTotal > 0 && page.total != _catalogTotal) ||
        (page.hasMore && page.items.isEmpty) ||
        (!page.hasMore && page.nextCursor != null) ||
        (requestedCursor == null &&
            page.total > 0 &&
            (page.items.isEmpty || page.items.first.index != 0)) ||
        (page.hasMore &&
            (page.nextCursor == null ||
                page.nextCursor!.trim().isEmpty ||
                page.nextCursor == requestedCursor ||
                (!replacing && _catalogCursors.contains(page.nextCursor))))) {
      throw StateError('Invalid comic catalog cursor response.');
    }
    final Map<String, ComicChapterInfo> nextById = replacing
        ? <String, ComicChapterInfo>{}
        : Map<String, ComicChapterInfo>.of(_catalogById);
    final Map<int, ComicChapterInfo> nextByIndex = replacing
        ? <int, ComicChapterInfo>{}
        : Map<int, ComicChapterInfo>.of(_catalogByIndex);
    var expectedPageIndex = requestedCursor == null ? 0 : _catalogPageCoverage;
    for (final ComicChapterInfo info in page.items) {
      _validateChapterInfo(info);
      if (info.index != expectedPageIndex) {
        throw StateError('Comic catalog page did not advance contiguously.');
      }
      expectedPageIndex++;
      final ComicChapterInfo? byId = nextById[info.id];
      final ComicChapterInfo? byIndex = nextByIndex[info.index];
      if ((byId != null && byId.index != info.index) ||
          (byIndex != null && byIndex.id != info.id)) {
        throw StateError('Comic catalog identifiers are inconsistent.');
      }
      final merged = _preserveMeasuredCacheProgress(
        info,
        replacing ? _catalogById[info.id] : byId ?? byIndex,
      );
      nextById[info.id] = merged;
      nextByIndex[info.index] = merged;
    }
    final int knownCount = nextByIndex.keys.fold<int>(0, (count, index) {
      final int candidate = index + 1;
      return candidate > count ? candidate : count;
    });
    if (page.total < knownCount) {
      throw StateError(
        'Comic catalog total is smaller than its chapter index.',
      );
    }
    if (!page.hasMore && expectedPageIndex != page.total) {
      throw StateError(
        'Comic catalog ended before all chapters were supplied.',
      );
    }
    _catalogById
      ..clear()
      ..addAll(nextById);
    _catalogByIndex
      ..clear()
      ..addAll(nextByIndex);
    _catalog
      ..clear()
      ..addAll(nextByIndex.values)
      ..sort((a, b) => a.index.compareTo(b.index));
    _catalogTotal = page.total;
    _catalogPageCoverage = expectedPageIndex;
    _catalogHasMore = page.hasMore;
    _catalogCursor = page.nextCursor;
    if (replacing) _catalogCursors.clear();
    if (page.nextCursor != null) _catalogCursors.add(page.nextCursor!);
  }

  void _rememberChapter(ComicChapterInfo info) {
    _validateChapterInfo(info);
    final ComicChapterInfo? byId = _catalogById[info.id];
    final ComicChapterInfo? byIndex = _catalogByIndex[info.index];
    if ((byId != null && byId.index != info.index) ||
        (byIndex != null && byIndex.id != info.id)) {
      throw StateError('Comic catalog identifiers are inconsistent.');
    }
    final merged = _preserveMeasuredCacheProgress(info, byId ?? byIndex);
    _catalogById[info.id] = merged;
    _catalogByIndex[info.index] = merged;
    final int existing = _catalog.indexWhere((entry) => entry.id == info.id);
    if (existing < 0) {
      _catalog.add(merged);
    } else {
      _catalog[existing] = merged;
    }
    _catalog.sort((a, b) => a.index.compareTo(b.index));
  }

  ComicChapterInfo _preserveMeasuredCacheProgress(
    ComicChapterInfo incoming,
    ComicChapterInfo? current,
  ) {
    if (current?.cachedImageCount == null) return incoming;
    return ComicChapterInfo(
      id: incoming.id,
      title: incoming.title,
      index: incoming.index,
      availability: current!.availability,
      imageCount: current.imageCount ?? incoming.imageCount,
      cachedImageCount: current.cachedImageCount,
      failedImageCount: current.failedImageCount,
      manifestCached: current.manifestCached || incoming.manifestCached,
      hasBeenRead: current.hasBeenRead || incoming.hasBeenRead,
    );
  }

  void _validateBook(ComicBookInfo book, String expectedId) {
    if (book.id != expectedId || book.title.trim().isEmpty) {
      throw StateError('Comic book metadata is invalid.');
    }
  }

  void _validateChapterInfo(ComicChapterInfo info, {int? expectedIndex}) {
    if (info.id.trim().isEmpty ||
        info.title.trim().isEmpty ||
        info.index < 0 ||
        (expectedIndex != null && info.index != expectedIndex) ||
        (info.imageCount != null && info.imageCount! < 0) ||
        (info.cachedImageCount != null && info.cachedImageCount! < 0) ||
        info.failedImageCount < 0 ||
        (info.imageCount != null &&
            info.cachedImageCount != null &&
            info.cachedImageCount! + info.failedImageCount >
                info.imageCount!)) {
      throw StateError('Comic chapter metadata is invalid.');
    }
  }

  void _validateContent(ComicChapterContent content, ComicChapterInfo info) {
    if (content.chapterId != info.id || content.title.trim().isEmpty) {
      throw StateError(
        'Comic chapter content does not match its catalog item.',
      );
    }
    final Set<String> ids = <String>{};
    for (int index = 0; index < content.images.length; index++) {
      final ComicImageInfo image = content.images[index];
      if (image.byteLength != null &&
          image.byteLength! > _ComicReaderViewState._maxSingleImageBytes) {
        throw StateError(
          'Comic image declares ${image.byteLength} bytes; the limit is ${_ComicReaderViewState._maxSingleImageBytes} bytes.',
        );
      }
      if (image.id.trim().isEmpty ||
          !ids.add(image.id) ||
          image.index != index ||
          (image.width != null && image.width! <= 0) ||
          (image.height != null && image.height! <= 0) ||
          (image.byteLength != null && image.byteLength! <= 0)) {
        throw StateError('Comic image metadata is invalid.');
      }
    }
    if (info.imageCount != null && info.imageCount != content.images.length) {
      throw StateError('Comic chapter image count is inconsistent.');
    }
  }

  void _validateBookmarks(List<ComicReaderBookmark> bookmarks, String bookId) {
    final Set<String> ids = <String>{};
    for (final ComicReaderBookmark bookmark in bookmarks) {
      if (bookmark.id.trim().isEmpty ||
          !ids.add(bookmark.id) ||
          bookmark.bookId != bookId ||
          bookmark.chapterId.trim().isEmpty ||
          bookmark.imageId.trim().isEmpty ||
          !bookmark.imageFraction.isFinite ||
          bookmark.imageFraction < 0 ||
          bookmark.imageFraction > 1) {
        throw StateError('Comic bookmark state is invalid.');
      }
    }
  }

  bool _isSession(
    int generation,
    String bookId,
    ComicReaderDataSource source,
    ComicReaderStateStore store,
  ) =>
      !_disposed &&
      generation == _sessionGeneration &&
      bookId == widget.bookId &&
      identical(source, widget.dataSource) &&
      identical(store, widget.stateStore);

  bool _isSessionForSource(
    int generation,
    String bookId,
    ComicReaderDataSource source,
  ) =>
      !_disposed &&
      generation == _sessionGeneration &&
      bookId == widget.bookId &&
      identical(source, widget.dataSource);

  bool _isNavigation(int generation) =>
      !_disposed && generation == _navigationGeneration;

  ReaderFailure _stateFailure(Object error) => ReaderFailure(
    ReaderFailureKind.persistence,
    ComicReaderStrings.readerProblem,
    code: 'comic_reader_persistence_failed',
    location: '恢复或保存漫画阅读状态',
    cause: error,
  );

  ReaderFailure _asFailure(
    Object error,
    ReaderFailureKind kind, {
    String? code,
    String? location,
  }) => error is ReaderFailure
      ? error
      : ReaderFailure(
          kind,
          ComicReaderStrings.readerProblem,
          code: code ?? 'comic_reader_${kind.name}_failed',
          location: location ?? '漫画阅读器',
          cause: error,
        );

  ReaderFailure _asImageFailure(Object error) => error is ReaderFailure
      ? ReaderFailure(
          ReaderFailureKind.image,
          error.message,
          code: error.code,
          location: error.location ?? '加载漫画图片',
          cause: error,
        )
      : ReaderFailure(
          ReaderFailureKind.image,
          ComicReaderStrings.imageFailed,
          code: 'comic_image_load_failed',
          location: '加载漫画图片',
          cause: error,
        );

  Future<void> _reportFailure(ReaderFailure failure) {
    if (_disposed) return Future<void>.value();
    final ComicReaderObserver observer =
        widget.observer ?? const ComicReaderObserver();
    return _notify(() => observer.onFailure(failure));
  }

  Future<void> _notify(FutureOr<void> Function() callback) =>
      Future<void>.sync(callback).catchError((Object error, StackTrace stack) {
        debugPrint('novel_reader_ui comic observer failed: $error\n$stack');
      });

  Future<_Result<T>> _captureCall<T>(Future<T> Function() operation) async {
    try {
      return _Result<T>(value: await Future<T>.sync(operation));
    } catch (error) {
      return _Result<T>(error: error);
    }
  }

  List<_ComicListEntry> _entries() {
    final int signature = Object.hash(
      _viewportWidth,
      _imageCache.dimensionsRevision,
      Object.hashAll(
        _window.map(
          (item) => Object.hash(item.info.id, identityHashCode(item.content)),
        ),
      ),
      Object.hashAll(_boundaryLoads.keys),
      Object.hashAll(
        _boundaryFailures.entries.map(
          (entry) => Object.hash(entry.key, identityHashCode(entry.value)),
        ),
      ),
      _catalogTotal,
      _afterBoundaryIndex,
    );
    if (signature == _entryCacheSignature) return _entryCache;
    final List<_ComicListEntry> result = <_ComicListEntry>[];
    for (final _LoadedComicChapter chapter in _window) {
      result.add(_ComicHeaderEntry(chapter));
      for (final ComicImageInfo image in chapter.content.images) {
        result.add(
          _ComicImageEntry(
            chapter,
            image,
            placeholderExtent: _placeholderExtent(chapter.info.id, image),
          ),
        );
      }
    }
    if (_window.isNotEmpty) {
      final int nextIndex = _afterBoundaryIndex ?? _window.last.info.index + 1;
      if (_catalogTotal == 0 || nextIndex <= _catalogTotal) {
        result.add(
          _ComicBoundaryEntry(
            index: nextIndex,
            loading: _boundaryLoads.containsKey(nextIndex),
            failure: _boundaryFailures[nextIndex],
            atEnd: _catalogTotal > 0 && nextIndex >= _catalogTotal,
          ),
        );
      }
    }
    final List<double> starts = <double>[];
    final Map<Object, int> indexes = <Object, int>{};
    double cursor = 0;
    for (int index = 0; index < result.length; index++) {
      final _ComicListEntry entry = result[index];
      starts.add(cursor);
      indexes[entry.layoutKey] = index;
      cursor += entry.extent;
    }
    _layoutOffset = _offsetAfterLayoutChange(result, starts, indexes);
    _entryCacheSignature = signature;
    _entryCache = List<_ComicListEntry>.unmodifiable(result);
    _entryStarts = List<double>.unmodifiable(starts);
    return _entryCache;
  }

  double? _offsetAfterLayoutChange(
    List<_ComicListEntry> entries,
    List<double> starts,
    Map<Object, int> indexes,
  ) {
    if (_restoring || !_scrollController.hasClients || _entryCache.isEmpty) {
      return null;
    }
    final restored = _restoredProgress;
    if (restored != null) {
      final index = indexes[(restored.chapterId, restored.imageId)];
      if (index == null) return null;
      return _offsetForImageAnchor(
        entries[index] as _ComicImageEntry,
        starts[index],
        restored.imageFraction,
      );
    }

    final pixels = _scrollController.offset;
    final top = pixels - _topPadding;
    if (top <= 0) return null;
    final probe = top + _progressProbeOffset;
    final probeIndex = _entryIndexAt(probe);
    // Keep the viewport's reading point through image resize or window trim.
    final atBoundary = _entryCache[probeIndex] is _ComicBoundaryEntry;
    final oldIndex = atBoundary ? _entryIndexAt(top) : probeIndex;
    final oldEntry = _entryCache[oldIndex];
    final index = indexes[oldEntry.layoutKey];
    if (index == null) return null;
    final fraction =
        (((atBoundary ? top : probe) - _entryStarts[oldIndex]) /
                oldEntry.extent)
            .clamp(0, 1);
    final correction =
        starts[index] -
        _entryStarts[oldIndex] +
        (entries[index].extent - oldEntry.extent) * fraction;
    return correction == 0 ? null : pixels + correction;
  }

  int _entryIndexAt(double contentOffset) {
    if (_entryStarts.isEmpty) return 0;
    int low = 0;
    int high = _entryStarts.length - 1;
    while (low <= high) {
      final int middle = (low + high) >> 1;
      if (_entryStarts[middle] <= contentOffset) {
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return high.clamp(0, _entryStarts.length - 1);
  }

  GlobalKey _imageKeyFor(_ComicImageEntry entry) {
    final String key = '${entry.chapter.info.id}\u0000${entry.image.id}';
    return _imageKeys.putIfAbsent(
      key,
      () => GlobalKey(debugLabel: 'ComicImage:$key'),
    );
  }

  double _placeholderExtent(String chapterId, ComicImageInfo image) {
    final double ratio =
        _imageCache.aspectRatio(chapterId, image) ??
        (image.width != null && image.height != null
            ? (image.width! / image.height!).clamp(.02, 20).toDouble()
            : _ComicReaderViewState._defaultAspectRatio);
    return _viewportWidth <= 0 ? 600 : _viewportWidth / ratio;
  }
}
