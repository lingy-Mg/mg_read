/// Controller commands and stage callback wiring for the mounted video view.
///
/// Responsibilities:
/// - Compose the stage with existing session fields and command callbacks.
/// - Route host commands through the same actions as package-owned controls.
///
/// Notes:
/// - This mixin is private to the player view library and does not own state.
part of 'video_player_view.dart';

mixin _VideoPlayerViewDelegate on State<VideoPlayerView>
    implements VideoPlayerControllerDelegate {
  _VideoPlayerViewState get _player => this as _VideoPlayerViewState;

  @override
  Widget build(BuildContext context) => VideoPlayerStage(
    controller: _player._controller,
    interactionKey: _player._interactionKey,
    keyFeedback: _player._keyFeedback,
    backend: _player._backend,
    snapshot: _player._snapshot,
    activeEpisode: _player._episode,
    tvMode: widget.tvMode,
    topRightAction: widget.topRightAction,
    networkStats: widget.networkStats,
    showNetworkStats: widget.showNetworkStats,
    tvAction: widget.tvAction,
    tvPlayFocus: _player._tvPlayFocus,
    focusNode: _player._focusNode,
    exitAuthorized: _player._exitAuthorized,
    onPopAttempt: () {
      if (widget.tvMode) {
        _player._tvBack();
      } else if (_player._controlsLocked) {
        unawaited(setControlsLocked(false));
      } else {
        unawaited(requestExit());
      }
    },
    onKeyEvent: _player._handleKey,
    onToggleControls: toggleControls,
    onRetry: _player._retry,
    onExit: requestExit,
    onPlayOrPause: playOrPause,
    onSeek: widget.tvMode
        ? seek
        : (target) => _player._actionSeek(target, fromSurface: true),
    onRate: setRate,
    onHoldRate: _player._holdRate,
    onEnhancementMode: setEnhancementMode,
    onReplay: replay,
    onPreviousEpisode: playPreviousEpisode,
    onNextEpisode: playNextEpisode,
    onAutoAdvance: setAutoAdvance,
    onControlsLocked: setControlsLocked,
    onInteractionStart: _player._handleInteractionStart,
    onInteractionEnd: _player._handleInteractionEnd,
    onControlsHoverChanged: _player._handleControlsHoverChanged,
    onFit: cycleFitMode,
    onSetFit: _player._setFitMode,
    onEpisodes: _player._showEpisodes,
    onFullscreen: requestFullscreen,
    onReadBrightness: _player._hostBridge.readBrightness,
    onBrightness: _player._hostBridge.setBrightness,
    onReadSystemVolume: _player._hostBridge.readSystemVolume,
    onSystemVolume: _player._hostBridge.setSystemVolume,
  );

  @override
  Future<void> play() => _player._actionPlay();

  @override
  Future<void> pause() => _player._actionPause();

  @override
  Future<void> playOrPause() => _player._actionPlayOrPause();

  @override
  Future<void> seek(Duration position) => _player._actionSeek(position);

  @override
  Future<void> skip(Duration delta) =>
      _player._actionSeek(_player._seekBase + delta);

  @override
  Future<void> setRate(double rate) => _player._actionSetRate(rate);

  @override
  Future<void> setVolume(double volume) => _player._actionSetVolume(volume);

  @override
  Future<void> setEnhancementMode(VideoEnhancementMode mode) async {
    final backend = _player._backend;
    if (backend is! MediaKitVideoPlaybackBackend) return;
    await backend.setEnhancementMode(mode);
  }

  @override
  Future<void> toggleMute() => setVolume(
    _player._backendState.volume > 0
        ? 0
        : _player._volumeBeforeMute.clamp(1, 100).toDouble(),
  );

  @override
  Future<void> replay() => _player._actionReplay();

  @override
  Future<void> playPreviousEpisode() => _player._actionPlayPreviousEpisode();

  @override
  Future<void> playNextEpisode() => _player._selectAdjacentEpisode(1);

  @override
  Future<void> setAutoAdvance(bool enabled) =>
      _player._actionSetAutoAdvance(enabled);

  @override
  Future<void> setControlsLocked(bool locked) =>
      _player._actionSetControlsLocked(locked);

  @override
  Future<void> selectEpisode(String groupId, String episodeId) =>
      _player._actionSelectEpisode(groupId, episodeId);

  @override
  Future<void> cycleFitMode() => _player._actionCycleFitMode();

  @override
  Future<void> toggleControls() => _player._actionToggleControls();

  @override
  Future<void> requestFullscreen(bool fullscreen) =>
      _player._actionRequestFullscreen(fullscreen);

  @override
  Future<void> requestExit() =>
      _player._actionRequestExit(leaveFullscreenFirst: !widget.tvMode);

  @override
  Future<void> handleRemoteKey(VideoRemoteKey key) async {
    if (!_player.widget.tvMode || _player._exitRequested) return;
    _player._pointerOverControls = false;
    if (_player._keySeekGesture.isActive ||
        (key != VideoRemoteKey.left && key != VideoRemoteKey.right)) {
      _player._keySeekGesture.cancel();
    }
    final covered = ModalRoute.of(_player.context)?.isCurrent == false;
    if (key != VideoRemoteKey.back) {
      // During a route transition the previous route can still own focus.
      if (covered && _player._focusNode.hasFocus) return;
      if (!covered && !_player._focusNode.hasFocus) return;
      if (!covered && _player._controlsVisible) _player._scheduleControlsHide();
    }
    // A direction at the end of a row is still a navigation command. Whether
    // traversal succeeds must never decide if a button press seeks the video.
    final picture =
        _player._focusNode.hasPrimaryFocus &&
        _player._status == VideoPlayerStatus.ready;
    final focus = FocusManager.instance.primaryFocus;
    switch (key) {
      case VideoRemoteKey.up:
      case VideoRemoteKey.down:
        if (picture) {
          _player._tvReveal();
        } else {
          focus?.focusInDirection(
            key == VideoRemoteKey.up
                ? TraversalDirection.up
                : TraversalDirection.down,
          );
        }
      case VideoRemoteKey.left:
      case VideoRemoteKey.right:
        final left = key == VideoRemoteKey.left;
        if (!picture) {
          focus?.focusInDirection(
            left ? TraversalDirection.left : TraversalDirection.right,
          );
        } else if (_player._backendState.duration > Duration.zero) {
          await _player._tvRemoteSeek(left);
        }
      case VideoRemoteKey.confirm:
        if (picture) {
          await playOrPause();
        } else {
          _activateFocusedControl();
        }
      case VideoRemoteKey.back:
        if (covered) {
          await Navigator.of(_player.context, rootNavigator: true).maybePop();
        } else {
          _player._tvBack();
        }
    }
  }

  void _activateFocusedControl() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null ||
        Actions.maybeFind<ActivateIntent>(
              context,
              intent: const ActivateIntent(),
            ) ==
            null) {
      return;
    }
    Actions.invoke(context, const ActivateIntent());
  }

  void _handleInteractionStart() {
    _player._controlsTimer?.cancel();
    if (!_player._controlsVisible) {
      _player._update(() => _player._controlsVisible = true);
    }
  }

  void _handleControlsHoverChanged(bool hovering) {
    _player._pointerOverControls = hovering;
    if (hovering) {
      _handleInteractionStart();
    } else {
      _handleInteractionEnd();
    }
  }

  void _handleInteractionEnd() => _player._scheduleControlsHide();
}
