/// Playback commands, persistence and user interaction actions for the view.
/// Playing chrome times out after the last interaction, including in TV mode;
/// modal controls suspend the timer and restart it when they close.
/// Explicit playback toggles reveal chrome, including keyboard pause after hiding.
part of 'video_player_view.dart';

extension _VideoPlayerViewActions on _VideoPlayerViewState {
  Future<VideoPlaybackProgress?> _loadProgress(
    VideoPlaybackStateStore stateStore,
    String contentId,
    int generation,
  ) async {
    try {
      final progress = await stateStore.load(contentId);
      if (_isCurrentLoad(generation)) {
        _notifyStartup(
          VideoStartupPhase.progressReady,
          state: VideoStartupState.ready,
          resourceRole: VideoStartupResourceRole.progress,
        );
      }
      return progress;
    } on Object {
      if (_isCurrentLoad(generation)) {
        _notifyStartup(
          VideoStartupPhase.progressReady,
          state: VideoStartupState.failed,
          resourceRole: VideoStartupResourceRole.progress,
        );
        _notifyFailure(
          const VideoPlayerFailure(
            VideoPlayerFailureKind.persistence,
            '播放进度恢复失败，将从头开始',
            code: 'progress_load_failed',
            location: '恢复播放进度',
          ),
        );
      }
      return null;
    }
  }

  Future<VideoContent?> _actionRestoreGroup(
    VideoContent content,
    VideoDataSource dataSource,
    VideoPlaybackProgress? restoredProgress,
    int generation,
  ) async {
    if (restoredProgress != null &&
        dataSource is VideoGroupDataSource &&
        content.groups.any(
          (group) => group.id == restoredProgress.groupId && group.deferred,
        )) {
      try {
        final loaded = await dataSource.loadGroup(
          content.id,
          restoredProgress.groupId,
        );
        if (!_isCurrentLoad(generation)) return null;
        content = VideoContent(
          id: content.id,
          title: content.title,
          groups: [
            for (final group in content.groups)
              if (group.id == loaded.id) loaded else group,
          ],
        );
      } on Object {
        if (!_isCurrentLoad(generation)) return null;
        _setFailure(
          const VideoPlayerFailure(
            VideoPlayerFailureKind.data,
            '续播线路加载失败，请重试',
            code: 'group_load_failed',
            location: '加载续播线路',
          ),
        );
        return null;
      }
    }
    return content;
  }

  int? _actionBeginEpisodeOpening(int? loadGeneration) {
    if (_disposed ||
        (loadGeneration != null && !_isCurrentLoad(loadGeneration))) {
      return null;
    }
    _cancelSurfaceInput();
    final int generation = ++_episodeGeneration;
    _cancelFirstFrameTimeout();
    _completionGeneration = 0;
    _reportedFirstFrameSelection = null;
    _reportedBackendError = null;
    _update(() {
      _status = VideoPlayerStatus.loading;
      _failure = null;
      _controlsVisible = !widget.tvMode;
    });
    if (widget.tvMode) _focusNode.requestFocus();
    return generation;
  }

  void _actionNotifyStartup(
    VideoStartupPhase phase, {
    required VideoStartupState state,
    VideoStartupResourceRole? resourceRole,
  }) {
    final observer = widget.observer;
    if (observer == null) return;
    final event = _startupSession.mark(
      phase,
      state: state,
      resourceRole: resourceRole,
    );
    _notify(() => observer.onStartupEvent(event));
  }

  void _actionScheduleFirstFrameTimeout(int generation) {
    _firstFrameTimer?.cancel();
    if (_backendState.firstFrameReady ||
        widget.firstFrameTimeout <= Duration.zero) {
      return;
    }
    _firstFrameTimer = Timer(widget.firstFrameTimeout, () {
      if (_disposed ||
          generation != _episodeGeneration ||
          _backendState.firstFrameReady ||
          _status == VideoPlayerStatus.failure) {
        return;
      }
      _setFailure(
        const VideoPlayerFailure(
          VideoPlayerFailureKind.playback,
          '视频首帧等待超时，请检查网络或切换选集后重试',
          code: 'first_frame_timeout',
          location: '等待视频首帧',
        ),
      );
    });
  }

  void _actionCancelFirstFrameTimeout() {
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
  }

  Future<void> _actionPlay() async {
    _playbackDesired = true;
    if (!_lifecycleAllowsPlayback) return;
    if (_backendState.completed) await _actionSeek(Duration.zero);
    await _runPlaybackCommand((backend) async {
      if (!_playbackDesired || !_lifecycleAllowsPlayback) return;
      await backend.play();
    }, code: 'play_failed');
  }

  Future<void> _actionPause() async {
    _playbackDesired = false;
    await _pauseBackend(code: 'pause_failed');
    await _flushProgress(force: true);
  }

  Future<void> _actionPlayOrPause() async {
    _showControls();
    if (_backendState.playing) {
      await _actionPause();
    } else {
      await _actionPlay();
    }
  }

  Future<void> _actionSeek(
    Duration position, {
    bool fromSurface = false,
  }) async {
    if (fromSurface &&
        (_status != VideoPlayerStatus.ready ||
            _exitRequested ||
            _controlsLocked ||
            !_lifecycleAllowsPlayback ||
            _backendState.duration <= Duration.zero)) {
      return;
    }
    final generation = _episodeGeneration;
    final revision = ++_seekRevision;
    final target = _clampPosition(position, _backendState.duration);
    await _runPlaybackCommand((backend) async {
      // A newer touch target supersedes any still waiting in the command queue.
      if (fromSurface && revision != _seekRevision) return;
      await backend.seek(target);
    }, code: 'seek_failed');
    if (!_isCurrentEpisode(generation) || revision != _seekRevision) return;
    _progressDirty = true;
    _scheduleProgressSave();
    if (!fromSurface) _showControls();
  }

  void _cancelSurfaceInput() {
    _keySeekGesture.cancel();
    _interactionKey = UniqueKey();
    _seekRevision++;
    _pointerOverControls = false;
    _holdRate(null);
  }

  // MediaKit carries its rate across open(). Restore it in the same queue,
  // before the next open, even when the old gesture layer is already unmounted.
  void _holdRate(double? rate) {
    if (rate != null) {
      if (!_backendState.playing || _controlsLocked || _exitRequested) return;
      _rateBeforeHold ??= _backendState.rate;
      unawaited(
        _runPlaybackCommand((b) => b.setRate(rate), code: 'rate_failed'),
      );
      return;
    }
    final previous = _rateBeforeHold;
    if (previous == null) return;
    _rateBeforeHold = null;
    unawaited(
      _runPlaybackCommand(
        (b) => b.setRate(previous),
        code: 'rate_failed',
        allowWithoutEpisode: true,
      ),
    );
  }

  Future<void> _actionSetRate(double rate) {
    _rateBeforeHold = null;
    _showControls();
    return _runPlaybackCommand(
      (backend) => backend.setRate(rate.clamp(.25, 3).toDouble()),
      code: 'rate_failed',
    );
  }

  Future<void> _actionSetVolume(double volume) async {
    final target = volume.clamp(0, 100).toDouble();
    if (target > 0) _volumeBeforeMute = target;
    await _runPlaybackCommand(
      (backend) => backend.setVolume(target),
      code: 'volume_failed',
    );
    _showControls();
  }

  Future<void> _actionReplay() async {
    if (!_backendState.completed) await _actionSeek(Duration.zero);
    await _actionPlay();
  }

  Future<void> _actionPlayPreviousEpisode() async {
    await _selectAdjacentEpisode(-1);
  }

  Future<void> _actionSetAutoAdvance(bool enabled) async {
    _update(() => _autoAdvance = enabled);
    _showControls();
    if (enabled && _backendState.completed) {
      _completionGeneration = 0;
      await _handlePlaybackCompleted();
    }
  }

  Future<void> _actionSetControlsLocked(bool locked) async {
    if (_controlsLocked != locked) _cancelSurfaceInput();
    _update(() {
      _controlsLocked = locked;
      _controlsVisible = true;
    });
    _scheduleControlsHide();
  }

  Future<void> _actionSelectEpisode(String groupId, String episodeId) async {
    if (_group?.id == groupId && _episode?.id == episodeId) return;
    final content = _content;
    if (content == null) return;
    final selection = videoSelectionById(content.groups, groupId, episodeId);
    if (selection == null) return;
    _playbackDesired = true;
    _startupSession = VideoStartupSession.create();
    await _openEpisode(
      selection.group,
      selection.episode,
      initialPosition: Duration.zero,
      play: true,
      flushCurrent: true,
    );
  }

  Future<void> _selectAdjacentEpisode(int direction) async {
    final content = _content;
    if (content == null) return;
    final selection = adjacentVideoSelection(
      content.groups,
      _group?.id,
      _episode?.id,
      direction: direction,
    );
    if (selection == null) return;
    await _actionSelectEpisode(selection.group.id, selection.episode.id);
  }

  Future<void> _actionHandlePlaybackCompleted() async {
    final generation = _episodeGeneration;
    if (_completionGeneration == generation) return;
    _completionGeneration = generation;
    final next = adjacentVideoSelection(
      _content?.groups ?? const <VideoEpisodeGroup>[],
      _group?.id,
      _episode?.id,
      direction: 1,
    );
    if (_autoAdvance && next != null) {
      await _actionSelectEpisode(next.group.id, next.episode.id);
      return;
    }
    _playbackDesired = false;
    await _flushProgress(force: true);
    if (_disposed || generation != _episodeGeneration) return;
    _showControls();
  }

  Future<void> _actionCycleFitMode() async {
    _update(() {
      _fitMode = VideoFitMode
          .values[(_fitMode.index + 1) % VideoFitMode.values.length];
      _controlsVisible = true;
    });
    _scheduleControlsHide();
  }

  Future<void> _actionToggleControls() async {
    if (widget.tvMode) {
      if (_controlsVisible) {
        _tvHideControls();
      } else {
        _tvReveal();
      }
      return;
    }
    _update(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleControlsHide();
  }

  Future<void> _actionRequestFullscreen(bool fullscreen) async {
    if (_fullscreenRequested != fullscreen) _cancelSurfaceInput();
    _update(() {
      _fullscreenRequested = fullscreen;
      if (!fullscreen) _controlsLocked = false;
      // Leaving fullscreen must not reopen the TV controls just dismissed
      // by Back. Preserve their current visibility in both directions.
      if (!widget.tvMode) _controlsVisible = true;
    });
    final observer = widget.observer;
    if (observer != null) {
      await _notify(() => observer.onFullscreenRequested(fullscreen));
    }
    if (!_disposed && mounted) _focusNode.requestFocus();
    _scheduleControlsHide();
  }

  Future<void> _actionRequestExit({required bool leaveFullscreenFirst}) async {
    if (_exitRequested) return;
    if (leaveFullscreenFirst && _fullscreenRequested) {
      await _actionRequestFullscreen(false);
      return;
    }
    _exitRequested = true;
    _cancelSurfaceInput();
    // An exit invalidates pending resolution/open even before the route pops.
    _reloadGeneration++;
    _loadGeneration++;
    _episodeGeneration++;
    _cancelFirstFrameTimeout();
    _playbackDesired = false;
    final pause = _pauseBackend(
      code: 'exit_pause_failed',
      reportFailure: false,
    );
    if (_episodeOpened) {
      await pause;
    } else {
      // A queued pause cannot complete before a pending open. No timestamps
      // belong to that episode yet. Let disposal stop the backend immediately
      // while the queued pause still covers a host that keeps the view alive.
      unawaited(pause);
    }
    await _flushProgress(force: true);
    if (_disposed) return;
    _update(() => _exitAuthorized = true);
    await WidgetsBinding.instance.endOfFrame;
    if (_disposed || !mounted) return;
    final route = ModalRoute.of(context);
    final observer = widget.observer;
    if (observer == null) {
      await Navigator.of(context).maybePop();
    } else {
      await _notify(() => observer.onExitRequested(_currentProgress));
    }
    if (!_disposed && mounted && (route?.isCurrent ?? true)) {
      _update(() {
        _exitAuthorized = false;
        _exitRequested = false;
      });
    }
  }

  Future<void> _runPlaybackCommand(
    Future<void> Function(VideoPlaybackBackend backend) command, {
    required String code,
    bool reportFailure = true,
    bool allowWithoutEpisode = false,
  }) async {
    if (_disposed || (!allowWithoutEpisode && _episode == null)) return;
    final backend = _backend;
    final episodeGeneration = _episodeGeneration;
    final operation = _backendCommands.enqueue(() async {
      if (_disposed || !identical(backend, _backend)) return;
      if (!allowWithoutEpisode &&
          (_episode == null || episodeGeneration != _episodeGeneration)) {
        return;
      }
      await command(backend);
    });
    try {
      await operation;
    } on Object {
      if (reportFailure) {
        _notifyFailure(
          VideoPlayerFailure(
            VideoPlayerFailureKind.playback,
            '播放操作失败，请重试',
            code: code,
            location: '执行视频播放操作',
          ),
        );
      }
    }
  }

  Future<void> _actionPauseBackend({
    String code = 'transition_pause_failed',
    bool reportFailure = true,
  }) => _runPlaybackCommand(
    (backend) => backend.pause(),
    code: code,
    reportFailure: reportFailure,
    allowWithoutEpisode: true,
  );

  void _actionScheduleProgressSave() {
    if (_saveTimer != null || _episode == null || _disposed) return;
    _saveTimer = Timer(widget.progressSaveThrottle, () {
      _saveTimer = null;
      unawaited(_flushProgress());
    });
  }

  Future<void> _actionFlushProgress({bool force = false}) async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final progress = _currentProgress;
    if (progress == null || (!force && !_progressDirty)) return;
    _progressDirty = false;
    final store = _activeStateStore ?? widget.stateStore;
    final Future<void> operation = _saveQueue.then((_) => store.save(progress));
    _saveQueue = operation.then<void>((_) {}, onError: (_) {});
    try {
      await operation;
    } on Object {
      _progressDirty = true;
      _notifyFailure(
        const VideoPlayerFailure(
          VideoPlayerFailureKind.persistence,
          '播放进度保存失败',
          code: 'progress_save_failed',
          location: '保存播放进度',
        ),
      );
    }
  }

  VideoPlaybackProgress? get _actionCurrentProgress {
    final group = _group;
    final episode = _episode;
    final contentId = _activeContentId;
    if (!_episodeOpened ||
        group == null ||
        episode == null ||
        contentId == null) {
      return null;
    }
    return VideoPlaybackProgress(
      contentId: contentId,
      groupId: group.id,
      episodeId: episode.id,
      position: _clampPosition(_backendState.position, _backendState.duration),
      duration: _backendState.duration,
    );
  }

  Future<void> _actionPauseForBackground() async {
    await _pauseBackend(code: 'background_pause_failed', reportFailure: false);
    await _flushProgress(force: true);
  }

  void _actionLifecycle(AppLifecycleState state) {
    _lifecycleState = state;
    if (state != AppLifecycleState.resumed && !widget.tvMode) {
      _update(_cancelSurfaceInput);
    }
    if (pausesVideoForLifecycle(state)) {
      unawaited(_actionPauseForBackground());
      return;
    }
    if (state == AppLifecycleState.resumed &&
        _playbackDesired &&
        _episode != null &&
        _status != VideoPlayerStatus.failure &&
        !_backendState.playing) {
      unawaited(_actionResumeForForeground());
    }
  }

  bool get _lifecycleAllowsPlayback =>
      _lifecycleState == null ||
      allowsVideoPlaybackForLifecycle(_lifecycleState!);

  Future<void> _actionResumeForForeground() async {
    if (!_playbackDesired || !_lifecycleAllowsPlayback) return;
    await _runPlaybackCommand((backend) async {
      if (!_playbackDesired || !_lifecycleAllowsPlayback) return;
      await backend.play();
    }, code: 'foreground_resume_failed');
  }

  void _actionShowControls() {
    _update(() => _controlsVisible = true);
    _scheduleControlsHide();
  }

  void _actionScheduleControlsHide() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
    if (!_backendState.playing ||
        !_controlsVisible ||
        _disposed ||
        _rateBeforeHold != null ||
        _pointerOverControls) {
      return;
    }
    _controlsTimer = Timer(widget.controlsAutoHideDelay, () {
      if (_disposed ||
          !_backendState.playing ||
          !(ModalRoute.of(context)?.isCurrent ?? true)) {
        return;
      }
      if (widget.tvMode) {
        _tvHideControls();
      } else {
        _update(() => _controlsVisible = false);
      }
    });
  }

  Future<void> _actionShowEpisodes() async {
    final content = _content;
    if (content == null ||
        firstPlayableVideoSelection(content.groups) == null) {
      return;
    }
    _controlsTimer?.cancel();
    final selected = await showVideoEpisodeSheet(
      tvMode: widget.tvMode,
      context: context,
      groups: content.groups,
      activeGroupId: _group?.id,
      activeEpisodeId: _episode?.id,
      playbackState: _backend.state,
      loadGroup: widget.dataSource is VideoGroupDataSource
          ? (groupId) async {
              final generation = _loadGeneration;
              final loaded = await (widget.dataSource as VideoGroupDataSource)
                  .loadGroup(content.id, groupId);
              if (!_isCurrentLoad(generation)) {
                throw StateError('Video session changed.');
              }
              final current = _content!;
              _update(
                () => _content = VideoContent(
                  id: current.id,
                  title: current.title,
                  groups: [
                    for (final group in current.groups)
                      if (group.id == loaded.id) loaded else group,
                  ],
                ),
              );
              return loaded;
            }
          : null,
    );
    if (!mounted) return;
    _scheduleControlsHide();
    if (selected == null) return;
    await _actionSelectEpisode(selected.groupId, selected.episodeId);
    _focusNode.requestFocus();
  }
}
