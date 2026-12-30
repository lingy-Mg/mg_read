part of 'text_reader_view.dart';

// ignore_for_file: invalid_use_of_protected_member

/// 生命周期恢复只触发相邻准备 reconcile，不在后台执行预排。
extension _TextReaderPersistence on _TextReaderViewState {
  void _scheduleProgressSave({bool immediate = false}) {
    _saveTimer?.cancel();
    if (immediate) {
      unawaited(_flushProgress());
    } else {
      _saveTimer = Timer(
        _TextReaderViewState._saveDelay,
        () => unawaited(_flushProgress()),
      );
    }
  }

  Future<void> _flushProgress() async {
    _saveTimer?.cancel();
    final ReaderProgress? progress = _progress;
    if (progress == null) return;
    await _queueProgressSave(
      store: widget.stateStore,
      bookId: widget.bookId,
      progress: progress,
    );
  }

  Future<void> _queueProgressSave({
    required TextReaderStateStore store,
    required String bookId,
    required ReaderProgress progress,
  }) {
    final ReaderObserver observer = _observer;
    Future<void> write() async {
      if (identical(_lastProgressStore, store) &&
          _lastProgressBookId == bookId &&
          _lastSavedProgress == progress) {
        return;
      }
      try {
        await store.saveProgress(bookId, progress);
        _lastProgressStore = store;
        _lastProgressBookId = bookId;
        _lastSavedProgress = progress;
      } catch (error) {
        unawaited(
          _notify(
            () => observer.onFailure(
              _asFailure(error, ReaderFailureKind.persistence),
            ),
          ),
        );
      }
    }

    final Map<String, Future<void>> writesForStore = _progressWritesByStore
        .putIfAbsent(store, () => <String, Future<void>>{});
    final Future<void> previous =
        writesForStore[bookId] ?? Future<void>.value();
    final Future<void> next = previous.then(
      (_) => write(),
      onError: (_) => write(),
    );
    writesForStore[bookId] = next;
    unawaited(
      next.then<void>(
        (_) => _removeProgressWrite(store, bookId, next),
        onError: (_) => _removeProgressWrite(store, bookId, next),
      ),
    );
    return next;
  }

  void _removeProgressWrite(
    TextReaderStateStore store,
    String bookId,
    Future<void> completed,
  ) {
    final Map<String, Future<void>>? writesForStore =
        _progressWritesByStore[store];
    if (writesForStore == null ||
        !identical(writesForStore[bookId], completed)) {
      return;
    }
    writesForStore.remove(bookId);
    if (writesForStore.isEmpty) _progressWritesByStore.remove(store);
  }

  Future<void> _queuePreferencesSave({
    required TextReaderStateStore store,
    required TextReaderPreferences preferences,
  }) {
    final ReaderObserver observer = _observer;
    Future<void> write() async {
      if (identical(_lastPreferenceStore, store) &&
          _lastSavedPreferences == preferences) {
        return;
      }
      try {
        await store.savePreferences(preferences);
        _lastPreferenceStore = store;
        _lastSavedPreferences = preferences;
      } catch (error) {
        if (identical(store, widget.stateStore) &&
            preferences == _preferences) {
          _preferencesPreviewDirty = true;
        }
        unawaited(
          _notify(
            () => observer.onFailure(
              _asFailure(error, ReaderFailureKind.persistence),
            ),
          ),
        );
      }
    }

    final Future<void> previous =
        _preferenceWritesByStore[store] ?? Future<void>.value();
    final Future<void> next = previous.then(
      (_) => write(),
      onError: (_) => write(),
    );
    _preferenceWritesByStore[store] = next;
    unawaited(
      next.then<void>(
        (_) => _removePreferenceWrite(store, next),
        onError: (_) => _removePreferenceWrite(store, next),
      ),
    );
    return next;
  }

  void _removePreferenceWrite(
    TextReaderStateStore store,
    Future<void> completed,
  ) {
    if (identical(_preferenceWritesByStore[store], completed)) {
      _preferenceWritesByStore.remove(store);
    }
  }

  void _commitPreferencePreview() {
    if (!_preferencesPreviewDirty) return;
    _preferencesPreviewDirty = false;
    unawaited(
      _queuePreferencesSave(
        store: widget.stateStore,
        preferences: _preferences,
      ),
    );
  }

  Future<void> _updatePreferences(TextReaderPreferences value) async {
    await _applyPreferences(value, persist: true);
  }

  Future<void> _applyPreferences(
    TextReaderPreferences value, {
    required bool persist,
  }) async {
    if (_disposed) return;
    final ReaderProgress? anchor = _progress;
    final TextReaderPreferences normalized = value.normalized();
    final previous = _preferences;
    if (normalized == previous) {
      // A released slider commits the last preview without another layout
      // pass or a second round trip through the platform brightness bridge.
      if (persist) _commitPreferencePreview();
      return;
    }
    // Re-aligning a scroll position for a paint-only change would snap the
    // visible paragraph to its start on every brightness or paper adjustment.
    final reflow =
        previous.navigationMode != normalized.navigationMode ||
        previous.font != normalized.font ||
        previous.customFontId != normalized.customFontId ||
        previous.fontSize != normalized.fontSize ||
        previous.fontWeight != normalized.fontWeight ||
        previous.letterSpacing != normalized.letterSpacing ||
        previous.lineHeight != normalized.lineHeight ||
        previous.paragraphSpacing != normalized.paragraphSpacing ||
        previous.firstLineIndent != normalized.firstLineIndent ||
        previous.horizontalPadding != normalized.horizontalPadding ||
        previous.topPadding != normalized.topPadding ||
        previous.bottomPadding != normalized.bottomPadding ||
        previous.showParagraphComments != normalized.showParagraphComments ||
        previous.showChapterComments != normalized.showChapterComments;
    if (reflow || previous.pageAnimation != normalized.pageAnimation) {
      _cancelAdjacentPreparation();
    }
    final bool commentsChanged =
        normalized.showBookComments != _preferences.showBookComments ||
        normalized.showChapterComments != _preferences.showChapterComments ||
        normalized.showParagraphComments != _preferences.showParagraphComments;
    if (normalized.customFontId == null) {
      _fontLoadGeneration++;
      _runtimeFontFamily = null;
      _runtimeFontDescriptor = null;
    }
    setState(() {
      _preferences = normalized;
    });
    _preferencesPreviewDirty = !persist;
    if (previous.keepScreenOn != normalized.keepScreenOn ||
        previous.immersiveMode != normalized.immersiveMode ||
        previous.pageTurnShortcuts != normalized.pageTurnShortcuts) {
      unawaited(_syncAwake());
    }
    if (previous.brightness != normalized.brightness ||
        previous.brightnessMode != normalized.brightnessMode) {
      unawaited(_syncApplicationBrightness());
    }
    if (reflow &&
        normalized.navigationMode == ReaderNavigationMode.verticalScroll) {
      _scheduleVerticalRestore(paragraphId: anchor?.paragraphId);
    }
    if (persist) {
      await _queuePreferencesSave(
        store: widget.stateStore,
        preferences: normalized,
      );
    }
    if (normalized.customFontId != null &&
        normalized.customFontId != _runtimeFontDescriptor?.id) {
      unawaited(_loadPersistedCustomFont());
    }
    if (commentsChanged) unawaited(_refreshCommentSummaries());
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
    final bool foreground = normalized == ReaderLifecycleState.foreground;
    _foreground = foreground;
    if (!foreground) {
      _chapterPreloadGeneration++;
      _cancelSlowChapterPreload();
      _cancelAdjacentPreparation();
      _stopAutoReading();
      _commitPreferencePreview();
      unawaited(_releaseAwake());
      unawaited(_releaseApplicationBrightness());
      unawaited(_flushProgress());
    } else {
      unawaited(_syncAwake());
      unawaited(_syncApplicationBrightness());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed && _chapterIndex >= 0) {
          unawaited(_prefetchNext(_chapterIndex));
        }
      });
    }
    final ReaderObserver observer = _observer;
    final ReaderProgress? progress = _progress;
    unawaited(_notify(() => observer.onLifecycleChanged(normalized, progress)));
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

  Future<void> _syncApplicationBrightness() {
    final int generation = ++_brightnessGeneration;
    _brightnessWrite = _brightnessWrite.then<void>(
      (_) => generation == _brightnessGeneration
          ? _applyApplicationBrightness()
          : Future<void>.value(),
      onError: (_) => generation == _brightnessGeneration
          ? _applyApplicationBrightness()
          : Future<void>.value(),
    );
    return _brightnessWrite;
  }

  Future<void> _applyApplicationBrightness() async {
    if (!_foreground || _disposed) {
      await _releaseApplicationBrightnessNow();
      return;
    }
    final ReaderPlatform platform = ReaderPlatform.instance;
    if (!platform.supportsApplicationBrightness) return;
    try {
      if (_preferences.brightnessMode == ReaderBrightnessMode.manual) {
        _applicationBrightnessOwned = true;
        await platform.setApplicationBrightness(_preferences.brightness);
      } else {
        await platform.resetApplicationBrightness();
        _applicationBrightnessOwned = false;
      }
    } catch (error) {
      await _reportFailure(_asFailure(error, ReaderFailureKind.platform));
    }
  }

  Future<void> _releaseApplicationBrightness() {
    final int generation = ++_brightnessGeneration;
    _brightnessWrite = _brightnessWrite.then<void>(
      (_) => generation == _brightnessGeneration
          ? _releaseApplicationBrightnessNow()
          : Future<void>.value(),
      onError: (_) => generation == _brightnessGeneration
          ? _releaseApplicationBrightnessNow()
          : Future<void>.value(),
    );
    return _brightnessWrite;
  }

  Future<void> _releaseApplicationBrightnessNow() async {
    if (!_applicationBrightnessOwned) return;
    final ReaderPlatform platform = ReaderPlatform.instance;
    if (!platform.supportsApplicationBrightness) return;
    try {
      await platform.resetApplicationBrightness();
      _applicationBrightnessOwned = false;
    } catch (error) {
      await _reportFailure(_asFailure(error, ReaderFailureKind.platform));
    }
  }

  Future<void> _syncVolumeKeyHandling() async {
    final bool enabled =
        !_disposed &&
        _foreground &&
        _content != null &&
        !_readerInteractionBlocked &&
        _preferences.pageTurnShortcuts;
    try {
      await ReaderPlatform.instance.setVolumeKeyPageTurningEnabled(enabled);
    } catch (_) {
      // A host without the optional native volume bridge keeps normal reader
      // shortcuts; volume-key support is best effort at this boundary.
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
    // Controls and settings are temporary system-UI overrides. Keep the
    // persisted preference unchanged so closing either surface restores the
    // reader's immersive intent exactly once.
    final bool immersive =
        !_readerSettingsVisible &&
        !_controlsVisible &&
        _preferences.immersiveMode &&
        _platformCapabilities.immersiveMode;
    final bool shouldAcquire =
        !_disposed &&
        _foreground &&
        _content != null &&
        ((_preferences.keepScreenOn && _platformCapabilities.keepScreenOn) ||
            immersive);
    if (shouldAcquire) {
      try {
        await ScreenAwakeCoordinator.instance.acquire(
          _awakeHolder,
          keepScreenOn:
              _preferences.keepScreenOn && _platformCapabilities.keepScreenOn,
          immersiveMode: immersive,
        );
        final bool stillDesired =
            !_disposed &&
            _foreground &&
            _content != null &&
            ((_preferences.keepScreenOn &&
                    _platformCapabilities.keepScreenOn) ||
                (!_readerSettingsVisible &&
                    !_controlsVisible &&
                    _preferences.immersiveMode &&
                    _platformCapabilities.immersiveMode));
        if (!stillDesired) {
          await ScreenAwakeCoordinator.instance.release(_awakeHolder);
        }
      } catch (error) {
        try {
          await ScreenAwakeCoordinator.instance.release(_awakeHolder);
        } catch (_) {
          // The original platform failure is the actionable one.
        }
        await _reportFailure(_asFailure(error, ReaderFailureKind.platform));
      }
    } else {
      await _releaseAwakeNow();
    }
  }

  Future<void> _releaseAwake() {
    _awakeWrite = _awakeWrite.then(
      (_) => _releaseAwakeNow(),
      onError: (_) => _releaseAwakeNow(),
    );
    return _awakeWrite;
  }

  Future<void> _releaseAwakeNow() async {
    try {
      await ScreenAwakeCoordinator.instance.release(_awakeHolder);
    } catch (error) {
      await _reportFailure(_asFailure(error, ReaderFailureKind.platform));
    }
  }

  void _setControlsVisible(bool value) {
    if (_controlsVisible == value || !mounted) return;
    setState(() => _controlsVisible = value);
    _publishSnapshot();
    unawaited(_syncAwake());
  }

  Future<void> _setReaderSettingsVisible(bool value) async {
    if (_readerSettingsVisible == value || !mounted) return;
    setState(() => _readerSettingsVisible = value);
    final Future<void> sync = _syncAwake();
    if (!_preferences.immersiveMode ||
        !_platformCapabilities.immersiveMode ||
        !_foreground ||
        _content == null) {
      return;
    }
    await sync;
  }

  bool get _readerInteractionBlocked =>
      _controlsVisible || _readerSettingsVisible;

  void _dismissReaderControlsFromReader() {
    if (!_controlsVisible || !mounted) return;
    _setControlsVisible(false);
  }

  void _dismissReaderSettingsFromReader() {
    // Before the sheet exists the top route is still the book. The modal
    // barrier handles taps once the settings route has actually been pushed.
    if (!mounted || _pendingSettingsOpen == null) return;
    _pendingSettingsOpen = null;
    unawaited(_setReaderSettingsVisible(false));
  }

  void _publishSnapshot() {
    _controller.updateSnapshot(
      TextReaderSnapshot(
        isReady: (_content != null || _isBookPreview) && _failure == null,
        isLoading: _loading || _changingChapter,
        controlsVisible: _controlsVisible,
        isAutoReading: _autoReadingCoordinator.isRunning,
        book: _book,
        chapter: _currentChapter,
        progress: _progress,
        failure: _failure,
      ),
      owner: _controllerBindingOwner,
    );
  }

  ReaderFailure _asFailure(
    Object error,
    ReaderFailureKind fallbackKind, {
    String? code,
    String? location,
  }) {
    if (error is ReaderFailure) return error;
    return ReaderFailure(
      fallbackKind,
      ReaderStrings.readerProblem,
      code: code ?? 'text_reader_${fallbackKind.name}_failed',
      location: location ?? '文本阅读器',
      cause: error,
    );
  }

  Future<void> _reportFailure(ReaderFailure failure) {
    final ReaderObserver observer = _observer;
    unawaited(_notify(() => observer.onFailure(failure)));
    return Future<void>.value();
  }

  Future<void> _notify(FutureOr<void> Function() callback) {
    return Future<void>.sync(callback).catchError((Object _, StackTrace _) {
      // Host observer failures are isolated and must not change the reading result.
    });
  }

  Future<void> _requestExit() {
    final Future<void>? pending = _exitRequest;
    if (pending != null) return pending;
    final Future<void> request = _performExit();
    _exitRequest = request;
    return request.whenComplete(() {
      if (identical(_exitRequest, request)) _exitRequest = null;
    });
  }

  Future<void> _performExit() async {
    _stopAutoReading();
    _commitPreferencePreview();
    final ReaderObserver observer = _observer;
    final ReaderProgress? progress = _progress;
    // Queue the final semantic state before notifying the host, but do not
    // make route navigation wait for storage I/O.  dispose() retains its own
    // final-save path for exits that happen immediately after this callback.
    unawaited(_flushProgress());
    unawaited(_notify(() => observer.onExitRequested(progress)));
  }
}
