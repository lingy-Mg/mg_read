/// Package-private keyboard mapping for the video session.
library;

// Cross-file UI helpers are intentionally package-private.
// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../api/controller.dart';
import '../api/models.dart';

const videoTvBackKeys = [
  LogicalKeyboardKey.escape,
  LogicalKeyboardKey.goBack,
  LogicalKeyboardKey.browserBack,
  LogicalKeyboardKey.gameButtonB,
];

bool get videoShortcutModified =>
    HardwareKeyboard.instance.isControlPressed ||
    HardwareKeyboard.instance.isAltPressed ||
    HardwareKeyboard.instance.isMetaPressed;

KeyEventResult handleVideoPlayerKeyEvent(
  KeyEvent event,
  VideoPlayerControllerDelegate delegate,
  VideoPlayerSnapshot snapshot,
) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }
  if (videoShortcutModified) return KeyEventResult.ignored;
  final key = event.logicalKey;
  final repeated = event is KeyRepeatEvent;
  if (key == LogicalKeyboardKey.escape) {
    if (!repeated) {
      unawaited(
        snapshot.controlsLocked
            ? delegate.setControlsLocked(false)
            : delegate.requestExit(),
      );
    }
    return KeyEventResult.handled;
  }
  if (snapshot.controlsLocked) {
    return KeyEventResult.handled;
  }
  if (key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.keyK ||
      key == LogicalKeyboardKey.mediaPlayPause) {
    if (!repeated) unawaited(delegate.playOrPause());
  } else if (key == LogicalKeyboardKey.mediaPlay ||
      key == LogicalKeyboardKey.mediaPause) {
    if (!repeated &&
        snapshot.playing != (key == LogicalKeyboardKey.mediaPlay)) {
      unawaited(delegate.playOrPause());
    }
  } else if (key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.keyJ ||
      key == LogicalKeyboardKey.mediaRewind ||
      key == LogicalKeyboardKey.mediaSkipBackward) {
    unawaited(delegate.skip(const Duration(seconds: -10)));
  } else if (key == LogicalKeyboardKey.arrowRight ||
      key == LogicalKeyboardKey.keyL ||
      key == LogicalKeyboardKey.mediaFastForward ||
      key == LogicalKeyboardKey.mediaSkipForward) {
    unawaited(delegate.skip(const Duration(seconds: 10)));
  } else if (key == LogicalKeyboardKey.arrowUp) {
    unawaited(delegate.setVolume(snapshot.volume + 5));
  } else if (key == LogicalKeyboardKey.arrowDown) {
    unawaited(delegate.setVolume(snapshot.volume - 5));
  } else if (key == LogicalKeyboardKey.keyM && !repeated) {
    unawaited(delegate.toggleMute());
  } else if (key == LogicalKeyboardKey.keyF && !repeated) {
    unawaited(delegate.requestFullscreen(!snapshot.fullscreenRequested));
  } else if (key == LogicalKeyboardKey.keyN ||
      key == LogicalKeyboardKey.mediaTrackNext) {
    if (!repeated) unawaited(delegate.playNextEpisode());
  } else if (key == LogicalKeyboardKey.keyP ||
      key == LogicalKeyboardKey.mediaTrackPrevious) {
    if (!repeated) unawaited(delegate.playPreviousEpisode());
  } else if (key == LogicalKeyboardKey.home) {
    unawaited(delegate.seek(Duration.zero));
  } else if (key == LogicalKeyboardKey.end) {
    unawaited(delegate.seek(snapshot.duration));
  } else {
    return KeyEventResult.ignored;
  }
  return KeyEventResult.handled;
}
