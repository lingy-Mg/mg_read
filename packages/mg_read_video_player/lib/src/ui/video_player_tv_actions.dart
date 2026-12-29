/// Remote key routing owned by the mounted player session.
/// Directions seek only on the stage; focused controls retain normal traversal.
/// Remote Back dismisses controls first. Desktop Escape leaves fullscreen
/// or exits playback even when pointer movement has revealed the controls.
part of 'video_player_view.dart';

extension _VideoPlayerTvActions on _VideoPlayerViewState {
  void _handleLifecycle(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _tvSeekGesture.cancel();
    _actionLifecycle(state);
  }

  void _handleTvSeekFocus() {
    if (!_focusNode.hasPrimaryFocus) _tvSeekGesture.cancel();
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) => widget.tvMode
      ? _handleTvKey(event)
      : handleVideoPlayerKeyEvent(event, this, _snapshot);

  void _tvHideControls() {
    _controlsTimer?.cancel();
    // A removed MouseRegion does not emit onExit.
    _pointerOverControls = false;
    _focusNode.requestFocus();
    _update(() => _controlsVisible = false);
  }

  void _tvBack({bool hideControlsFirst = true}) {
    if (_exitRequested) return;
    _tvSeekGesture.cancel();
    if (hideControlsFirst &&
        _controlsVisible &&
        _status == VideoPlayerStatus.ready) {
      _tvHideControls();
    } else {
      unawaited(_actionRequestExit(leaveFullscreenFirst: true));
    }
  }

  void _tvReveal() {
    _tvSeekGesture.cancel();
    _controlsTimer?.cancel();
    _update(() => _controlsVisible = true);
    _scheduleControlsHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controlsVisible) _tvPlayFocus.requestFocus();
    });
  }

  KeyEventResult _handleTvKey(KeyEvent event) {
    final key = event.logicalKey;
    final seekKey =
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    if (event is KeyUpEvent && seekKey) {
      final active = _tvSeekGesture.isActive;
      _tvSeekGesture.release(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      return active ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (videoShortcutModified) return KeyEventResult.ignored;
    if (_exitRequested) return KeyEventResult.handled;
    // A stationary cursor left over the band must not pin it after the user
    // switches to a remote. The next real hover resumes pointer ownership.
    _pointerOverControls = false;
    if (!seekKey) _tvSeekGesture.cancel();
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
    if (_controlsVisible) _scheduleControlsHide();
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
    if (!activate && !seekKey && !reveal) {
      return handleVideoPlayerKeyEvent(event, this, _snapshot);
    }
    if (!_focusNode.hasPrimaryFocus) return KeyEventResult.ignored;
    if (activate) {
      if (!repeated) unawaited(playOrPause());
    } else if (seekKey) {
      if (!repeated) {
        _tvSeekGesture.press(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      }
    } else if (!repeated) {
      _tvReveal();
    }
    return KeyEventResult.handled;
  }
}
