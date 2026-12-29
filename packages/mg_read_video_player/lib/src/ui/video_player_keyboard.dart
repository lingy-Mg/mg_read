/// Package-private keyboard mapping for the video session.
library;

// Cross-file UI helpers are intentionally package-private.
// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_rate.dart';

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

int? videoSeekDirection(LogicalKeyboardKey key) => switch (key) {
  LogicalKeyboardKey.arrowLeft ||
  LogicalKeyboardKey.keyJ ||
  LogicalKeyboardKey.mediaRewind => -1,
  LogicalKeyboardKey.arrowRight ||
  LogicalKeyboardKey.keyL ||
  LogicalKeyboardKey.mediaFastForward => 1,
  _ => null,
};

KeyEventResult handleVideoPlayerKeyEvent(
  KeyEvent event,
  VideoPlayerControllerDelegate delegate,
  VideoPlayerSnapshot snapshot, {
  bool allowDigitSeek = false,
}) {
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
  final canSeek =
      snapshot.status == VideoPlayerStatus.ready &&
      snapshot.duration > Duration.zero;
  if (allowDigitSeek && !HardwareKeyboard.instance.isShiftPressed) {
    final digit = int.tryParse(key.keyLabel);
    if (digit != null && digit >= 0 && digit <= 9) {
      if (canSeek && !repeated) {
        unawaited(delegate.seek(snapshot.duration * digit ~/ 10));
      }
      return KeyEventResult.handled;
    }
  }
  if (key == LogicalKeyboardKey.bracketLeft ||
      key == LogicalKeyboardKey.bracketRight ||
      key == LogicalKeyboardKey.backslash ||
      key == LogicalKeyboardKey.playSpeedUp ||
      key == LogicalKeyboardKey.playSpeedDown ||
      key == LogicalKeyboardKey.playSpeedReset) {
    if (!repeated && snapshot.status == VideoPlayerStatus.ready) {
      final rate = switch (key) {
        LogicalKeyboardKey.bracketLeft || LogicalKeyboardKey.playSpeedDown =>
          videoPlayerRates.reversed.where((r) => r < snapshot.rate).firstOrNull,
        LogicalKeyboardKey.bracketRight || LogicalKeyboardKey.playSpeedUp =>
          videoPlayerRates.where((r) => r > snapshot.rate).firstOrNull,
        _ => 1.0,
      };
      if (rate != null && rate != snapshot.rate) {
        unawaited(delegate.setRate(rate));
      }
    }
  } else if (key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.keyK ||
      key == LogicalKeyboardKey.mediaPlayPause) {
    if (!repeated) unawaited(delegate.playOrPause());
  } else if (key == LogicalKeyboardKey.mediaPlay ||
      key == LogicalKeyboardKey.play ||
      key == LogicalKeyboardKey.mediaPause ||
      key == LogicalKeyboardKey.pause ||
      key == LogicalKeyboardKey.mediaStop) {
    final wantsPlay =
        key == LogicalKeyboardKey.mediaPlay || key == LogicalKeyboardKey.play;
    if (!repeated && snapshot.playing != wantsPlay) {
      unawaited(delegate.playOrPause());
    }
  } else if (key == LogicalKeyboardKey.mediaSkipBackward) {
    if (canSeek) unawaited(delegate.skip(const Duration(seconds: -10)));
  } else if (key == LogicalKeyboardKey.mediaSkipForward) {
    if (canSeek) unawaited(delegate.skip(const Duration(seconds: 10)));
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
    if (canSeek) unawaited(delegate.seek(Duration.zero));
  } else if (key == LogicalKeyboardKey.end) {
    if (canSeek) unawaited(delegate.seek(snapshot.duration));
  } else {
    return KeyEventResult.ignored;
  }
  return KeyEventResult.handled;
}
