/// Remote key routing owned by the mounted player session.
/// Directions seek only on the stage; focused controls retain normal traversal.
/// Remote Back dismisses controls first. Desktop Escape leaves fullscreen
/// or exits playback even when pointer movement has revealed the controls.
part of 'video_player_view.dart';

extension _VideoPlayerTvActions on _VideoPlayerViewState {
  void _setKeyFeedback(VideoKeySeekFeedback? feedback) {
    _keyFeedbackTimer?.cancel();
    _keyFeedback.value = feedback;
    if (feedback != null) {
      _keyFeedbackTimer = Timer(const Duration(milliseconds: 750), () {
        _keyFeedback.value = null;
      });
    }
  }

  // Phone repeats are discrete messages. Keep the preview cumulative while
  // commands arrive, without turning a lost release into an endless seek.
  Future<void> _tvRemoteSeek(bool left) async {
    if (!_lifecycleAllowsPlayback || _controlsLocked) return;
    final origin = _seekBase;
    final requested = origin + Duration(seconds: left ? -10 : 10);
    final target = _clampPosition(requested, _backendState.duration);
    if (target == origin) {
      _showControls();
      return;
    }
    final prior = _keyFeedback.value;
    final accumulated =
        prior != null &&
            prior.delta.isNegative == left &&
            (prior.target - origin).abs() < const Duration(seconds: 1)
        ? prior.delta
        : Duration.zero;
    _setKeyFeedback((target: target, delta: target - origin + accumulated));
    await seek(target);
  }

  void _handleLifecycle(AppLifecycleState state) {
    if (widget.tvMode && state != AppLifecycleState.resumed) {
      _keySeekGesture.cancel();
    }
    _actionLifecycle(state);
  }

  void _handleSeekFocus() {
    if (!_focusNode.hasPrimaryFocus) _keySeekGesture.cancel();
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    final direction = videoSeekDirection(key);
    if (event is KeyUpEvent && direction != null) {
      final active = _keySeekGesture.isActive;
      _keySeekGesture.release(direction);
      return active ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (videoShortcutModified ||
        (direction != null && HardwareKeyboard.instance.isShiftPressed)) {
      _keySeekGesture.cancel();
      return KeyEventResult.ignored;
    }
    if (_exitRequested) return KeyEventResult.handled;
    if (widget.tvMode) {
      // Directional focus takes over from a stationary mouse on the TV band.
      _pointerOverControls = false;
      if (_controlsVisible) _scheduleControlsHide();
    }
    if (direction != null) {
      final arrow =
          key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight;
      if (widget.tvMode && arrow && !_focusNode.hasPrimaryFocus) {
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent &&
          _status == VideoPlayerStatus.ready &&
          !_controlsLocked &&
          _lifecycleAllowsPlayback &&
          _backendState.duration > Duration.zero) {
        _keySeekGesture.press(direction);
      }
      // The timer is the sole source of repeats, including on desktop.
      return KeyEventResult.handled;
    }
    _keySeekGesture.cancel();
    if (widget.tvMode) return _handleTvKey(event);
    final desktop = videoPlayerUsesPointerControls(context);
    if (desktop &&
        !_controlsLocked &&
        _status == VideoPlayerStatus.ready &&
        _backendState.firstFrameReady) {
      final shift = HardwareKeyboard.instance.isShiftPressed;
      final guide = key == LogicalKeyboardKey.slash && shift;
      if (guide ||
          (!shift &&
              (key == LogicalKeyboardKey.keyE ||
                  key == LogicalKeyboardKey.keyA))) {
        if (event is KeyDownEvent) {
          if (guide) {
            _handleInteractionStart();
            unawaited(
              showVideoPlayerInputGuide(
                context,
              ).whenComplete(_handleInteractionEnd),
            );
          } else if (key == LogicalKeyboardKey.keyE) {
            unawaited(_showEpisodes());
          } else {
            unawaited(cycleFitMode());
          }
        }
        return KeyEventResult.handled;
      }
    }
    return handleVideoPlayerKeyEvent(
      event,
      this,
      _snapshot,
      allowDigitSeek: desktop,
    );
  }

  void _tvHideControls() {
    _controlsTimer?.cancel();
    // A removed MouseRegion does not emit onExit.
    _pointerOverControls = false;
    _focusNode.requestFocus();
    _update(() => _controlsVisible = false);
  }

  void _tvBack({bool hideControlsFirst = true}) {
    if (_exitRequested) return;
    _keySeekGesture.cancel();
    if (hideControlsFirst &&
        _controlsVisible &&
        _status == VideoPlayerStatus.ready) {
      _tvHideControls();
    } else {
      unawaited(_actionRequestExit(leaveFullscreenFirst: true));
    }
  }

  void _tvReveal() {
    _keySeekGesture.cancel();
    _controlsTimer?.cancel();
    _update(() => _controlsVisible = true);
    _scheduleControlsHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controlsVisible) _tvPlayFocus.requestFocus();
    });
  }

  KeyEventResult _handleTvKey(KeyEvent event) {
    final key = event.logicalKey;
    final repeated = event is KeyRepeatEvent;
    if (videoTvBackKeys.contains(key)) {
      if (repeated) return KeyEventResult.handled;
      final desktopEscape =
          key == LogicalKeyboardKey.escape &&
          videoPlayerUsesPointerControls(context);
      _tvBack(hideControlsFirst: !desktopEscape);
      return KeyEventResult.handled;
    }
    if (_status != VideoPlayerStatus.ready) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.contextMenu) {
      if (!repeated) _tvReveal();
      return KeyEventResult.handled;
    }
    // Only activation and directions belong to the focused control. Desktop
    // and media commands stay available while navigating the control band.
    final activate =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA;
    final reveal =
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp;
    if (!activate && !reveal) {
      return handleVideoPlayerKeyEvent(event, this, _snapshot);
    }
    if (!_focusNode.hasPrimaryFocus) return KeyEventResult.ignored;
    if (activate) {
      if (!repeated) unawaited(playOrPause());
    } else if (!repeated) {
      _tvReveal();
    }
    return KeyEventResult.handled;
  }
}
