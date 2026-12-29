/// Package-private player surface, status and chrome composition.
///
/// Responsibilities:
/// - Compose the backend surface with package-owned dark video presentation.
/// - Route pointer, keyboard and back intents to the session coordinator.
/// - Keep host actions inside adaptive chrome so they share visibility and locking.
///
/// Notes:
/// - System text scaling is preserved; child controls own narrow-layout safety.
/// - This file contains no session loading, persistence or backend sequencing.
library;

// Cross-file UI helpers are intentionally package-private despite Dart's
// library-level public naming rules.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/contracts.dart';
import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_chrome.dart';
import 'video_player_buffering_indicator.dart';
import 'video_player_completion_layer.dart';
import 'video_player_feedback.dart';
import 'video_player_gestures.dart';
import 'video_player_pointer.dart';
import 'video_player_status_layer.dart';
import 'video_player_visuals.dart';
import 'video_player_tv_chrome.dart';
import 'video_tv_seek_gesture.dart';
import 'video_tv_shortcuts.dart';

const _videoPlayerSystemUiStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarDividerColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemStatusBarContrastEnforced: false,
  systemNavigationBarContrastEnforced: false,
);

final class VideoPlayerStage extends StatelessWidget {
  const VideoPlayerStage({
    required this.controller,
    required this.interactionKey,
    required this.keyFeedback,
    required this.backend,
    required this.snapshot,
    required this.activeEpisode,
    required this.focusNode,
    this.tvMode = false,
    this.topRightAction,
    this.networkStats,
    this.showNetworkStats = false,
    this.tvAction,
    this.tvPlayFocus,
    required this.exitAuthorized,
    required this.onPopAttempt,
    required this.onKeyEvent,
    required this.onToggleControls,
    required this.onRetry,
    required this.onExit,
    required this.onPlayOrPause,
    required this.onSeek,
    required this.onRate,
    required this.onHoldRate,
    required this.onEnhancementMode,
    required this.onReadSystemVolume,
    required this.onSystemVolume,
    required this.onReplay,
    required this.onPreviousEpisode,
    required this.onNextEpisode,
    required this.onAutoAdvance,
    required this.onControlsLocked,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    required this.onControlsHoverChanged,
    required this.onFit,
    required this.onSetFit,
    required this.onEpisodes,
    required this.onFullscreen,
    required this.onReadBrightness,
    required this.onBrightness,
    super.key,
  });

  final VideoPlayerController controller;
  final Key interactionKey;
  final ValueListenable<VideoKeySeekFeedback?> keyFeedback;
  final VideoPlaybackBackend backend;
  final VideoPlayerSnapshot snapshot;
  final VideoEpisode? activeEpisode;
  final FocusNode focusNode;
  final bool tvMode;
  final Widget? topRightAction;
  final Widget? Function(bool preparing)? networkStats;
  final bool showNetworkStats;
  final VideoPlayerTvAction? tvAction;
  final FocusNode? tvPlayFocus;
  final bool exitAuthorized;
  final VoidCallback onPopAttempt;
  final KeyEventResult Function(FocusNode, KeyEvent) onKeyEvent;
  final Future<void> Function() onToggleControls;
  final Future<void> Function() onRetry;
  final Future<void> Function() onExit;
  final Future<void> Function() onPlayOrPause;
  final Future<void> Function(Duration) onSeek;
  final Future<void> Function(double) onRate;
  final ValueChanged<double?> onHoldRate;
  final Future<void> Function(VideoEnhancementMode) onEnhancementMode;
  final Future<double?> Function() onReadSystemVolume;
  final Future<void> Function(double) onSystemVolume;
  final Future<void> Function() onReplay;
  final Future<void> Function() onPreviousEpisode;
  final Future<void> Function() onNextEpisode;
  final Future<void> Function(bool) onAutoAdvance;
  final Future<void> Function(bool) onControlsLocked;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;
  final ValueChanged<bool> onControlsHoverChanged;
  final Future<void> Function() onFit;
  final ValueChanged<VideoFitMode> onSetFit;
  final Future<void> Function() onEpisodes;
  final Future<void> Function(bool) onFullscreen;
  final Future<double?> Function() onReadBrightness;
  final Future<void> Function(double) onBrightness;

  Widget? _networkPanel(bool preparing) {
    final custom = networkStats;
    final speed = controller.downloadBytesPerSecond.value;
    final child = custom != null
        ? custom(preparing)
        : speed == null
        ? null
        : _httpPanel(speed, preparing);
    if (child == null) return null;
    return IgnorePointer(
      child: DefaultTextStyle(
        style: TextStyle(
          color: preparing ? videoPlayerSecondary : Colors.white,
          fontSize: 12,
          height: 1.4,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        child: child,
      ),
    );
  }

  Widget _httpPanel(int speed, bool preparing) {
    final rate = switch (speed) {
      >= 1048576 => '${(speed / 1048576).toStringAsFixed(2)} MB/s',
      >= 1024 => '${(speed / 1024).toStringAsFixed(1)} KB/s',
      _ => '$speed B/s',
    };
    final label = '下载速度  $rate';
    if (preparing) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(label),
      );
    }
    final ahead = snapshot.bufferedPosition - snapshot.position;
    final seconds = ahead.isNegative ? 0 : ahead.inSeconds;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text('$label\n已缓冲  $seconds 秒'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final preparing =
        !snapshot.firstFrameReady || snapshot.status != VideoPlayerStatus.ready;
    final panel =
        (snapshot.status == VideoPlayerStatus.loading ||
                snapshot.status == VideoPlayerStatus.ready) &&
            (preparing || showNetworkStats && !snapshot.completed)
        ? _networkPanel(preparing)
        : null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _videoPlayerSystemUiStyle,
      child: MotionTheme(
        data: videoPlayerTheme(),
        child: VideoTvShortcuts(
          enabled: tvMode,
          child: PopScope<void>(
            canPop: exitAuthorized,
            onPopInvokedWithResult: (bool didPop, void result) {
              if (!didPop) onPopAttempt();
            },
            child: Focus(
              focusNode: focusNode,
              autofocus: true,
              skipTraversal: tvMode,
              onKeyEvent: onKeyEvent,
              child: Listener(
                onPointerHover: (_) {
                  onInteractionStart();
                  onInteractionEnd();
                },
                child: MotionScaffold(
                  backgroundColor: videoPlayerBackground,
                  body: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      Stack(
                        key: const Key('video-player-surface'),
                        fit: StackFit.expand,
                        children: <Widget>[
                          backend.buildSurface(
                            key: const Key('video-player-engine-surface'),
                            fit: videoBoxFit(snapshot.fitMode),
                          ),
                        ],
                      ),
                      if (preparing)
                        VideoSessionStatusLayer(
                          snapshot: snapshot,
                          tvMode: tvMode,
                          networkStats: panel,
                          onRetry: onRetry,
                          onExit: onExit,
                          onEpisodes: onEpisodes,
                        ),
                      if (!preparing && panel != null)
                        SafeArea(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                12,
                                !tvMode && snapshot.controlsVisible ? 72 : 12,
                                12,
                                0,
                              ),
                              child: panel,
                            ),
                          ),
                        ),
                      if (!preparing && tvMode)
                        VideoPlayerTvChrome(
                          controller: controller,
                          snapshot: snapshot,
                          stageFocus: focusNode,
                          playFocus: tvPlayFocus!,
                          onPlay: onPlayOrPause,
                          onSeek: onSeek,
                          onEpisodes: onEpisodes,
                          onNext: onNextEpisode,
                          onPrevious: onPreviousEpisode,
                          onRate: onRate,
                          onFit: onFit,
                          onExit: onExit,
                          onReveal: onToggleControls,
                          onInteractionStart: onInteractionStart,
                          onInteractionEnd: onInteractionEnd,
                          onControlsHoverChanged: onControlsHoverChanged,
                          hostAction: tvAction,
                        ),
                      if (!preparing && !tvMode)
                        _VideoPlayerInteractionLayer(
                          key: interactionKey,
                          controller: controller,
                          snapshot: snapshot,
                          activeEpisode: activeEpisode,
                          topRightAction: topRightAction,
                          onControlsHoverChanged: onControlsHoverChanged,
                          reduceMotion: reduceMotion,
                          onToggleControls: onToggleControls,
                          onExit: onExit,
                          onPlayOrPause: onPlayOrPause,
                          onSeek: onSeek,
                          onRate: onRate,
                          onHoldRate: onHoldRate,
                          onEnhancementMode: onEnhancementMode,
                          onReadSystemVolume: onReadSystemVolume,
                          onSystemVolume: onSystemVolume,
                          onPreviousEpisode: onPreviousEpisode,
                          onNextEpisode: onNextEpisode,
                          onAutoAdvance: onAutoAdvance,
                          onSetFit: onSetFit,
                          onInteractionStart: onInteractionStart,
                          onInteractionEnd: onInteractionEnd,
                          onFit: onFit,
                          onEpisodes: onEpisodes,
                          onFullscreen: onFullscreen,
                          onReadBrightness: onReadBrightness,
                          onBrightness: onBrightness,
                        ),
                      if (!preparing && !snapshot.completed)
                        ValueListenableBuilder<VideoKeySeekFeedback?>(
                          valueListenable: keyFeedback,
                          builder: (context, hint, _) {
                            if (hint == null) {
                              return VideoPlayerBufferingIndicator(
                                buffering: snapshot.buffering,
                                tvMode: tvMode,
                                controlsVisible: snapshot.controlsVisible,
                              );
                            }
                            final back = hint.delta.isNegative;
                            final delta = hint.delta.abs();
                            final amount = delta.inMinutes == 0
                                ? '${delta.inSeconds} 秒'
                                : videoPlayerTime(delta);
                            return IgnorePointer(
                              child: Align(
                                alignment: const Alignment(0, -.42),
                                child: VideoPlayerFeedback(
                                  key: const Key('video-player-key-seek'),
                                  tvMode: tvMode,
                                  progress: snapshot.duration > Duration.zero
                                      ? hint.target.inMilliseconds /
                                            snapshot.duration.inMilliseconds
                                      : null,
                                  icon: back
                                      ? Icons.fast_rewind_rounded
                                      : Icons.fast_forward_rounded,
                                  title: '${back ? "快退" : "快进"} $amount',
                                  detail:
                                      '${videoPlayerTime(hint.target)} / ${videoPlayerTime(snapshot.duration)}',
                                ),
                              ),
                            );
                          },
                        ),
                      if (!preparing &&
                          tvMode &&
                          snapshot.completed &&
                          (!snapshot.autoAdvance || !snapshot.hasNextEpisode))
                        VideoPlayerCompletionLayer(
                          snapshot: snapshot,
                          tvMode: tvMode,
                          onReplay: () => unawaited(onReplay()),
                          onNextEpisode: () => unawaited(onNextEpisode()),
                        ),
                      if (!preparing &&
                          !tvMode &&
                          !videoPlayerUsesPointerControls(context) &&
                          (snapshot.fullscreenRequested ||
                              snapshot.controlsLocked) &&
                          snapshot.controlsVisible)
                        Align(
                          alignment:
                              MediaQuery.sizeOf(context).width < 380 &&
                                  !snapshot.controlsLocked
                              ? const Alignment(-1, -.4)
                              : Alignment.centerLeft,
                          child: SafeArea(
                            minimum: const EdgeInsets.only(left: 8),
                            child: snapshot.controlsLocked
                                ? FilledButton.icon(
                                    key: const Key(
                                      'video-player-controls-lock',
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xB3000000),
                                      foregroundColor: Colors.white,
                                      minimumSize: const Size(48, 48),
                                    ),
                                    onPressed: () =>
                                        unawaited(onControlsLocked(false)),
                                    icon: const Icon(
                                      Icons.lock_rounded,
                                      size: 20,
                                    ),
                                    label: const Text('已锁定 · 点击解锁'),
                                  )
                                : MotionIconButtonSurface(
                                    child: IconButton.filledTonal(
                                      key: const Key(
                                        'video-player-controls-lock',
                                      ),
                                      tooltip: '锁定手势',
                                      onPressed: () =>
                                          unawaited(onControlsLocked(true)),
                                      style: IconButton.styleFrom(
                                        minimumSize: const Size.square(48),
                                        backgroundColor: const Color(
                                          0xA305070A,
                                        ),
                                        foregroundColor: videoPlayerForeground,
                                      ),
                                      icon: const Icon(
                                        Icons.lock_open_rounded,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _VideoPlayerInteractionLayer extends StatefulWidget {
  const _VideoPlayerInteractionLayer({
    super.key,
    required this.controller,
    required this.snapshot,
    required this.activeEpisode,
    required this.topRightAction,
    required this.reduceMotion,
    required this.onToggleControls,
    required this.onExit,
    required this.onPlayOrPause,
    required this.onSeek,
    required this.onRate,
    required this.onHoldRate,
    required this.onEnhancementMode,
    required this.onReadSystemVolume,
    required this.onSystemVolume,
    required this.onPreviousEpisode,
    required this.onNextEpisode,
    required this.onAutoAdvance,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    required this.onControlsHoverChanged,
    required this.onFit,
    required this.onSetFit,
    required this.onEpisodes,
    required this.onFullscreen,
    required this.onReadBrightness,
    required this.onBrightness,
  });

  final VideoPlayerController controller;
  final VideoPlayerSnapshot snapshot;
  final VideoEpisode? activeEpisode;
  final Widget? topRightAction;
  final bool reduceMotion;
  final Future<void> Function() onToggleControls;
  final Future<void> Function() onExit;
  final Future<void> Function() onPlayOrPause;
  final Future<void> Function(Duration) onSeek;
  final Future<void> Function(double) onRate;
  final ValueChanged<double?> onHoldRate;
  final Future<void> Function(VideoEnhancementMode) onEnhancementMode;
  final Future<double?> Function() onReadSystemVolume;
  final Future<void> Function(double) onSystemVolume;
  final Future<void> Function() onPreviousEpisode;
  final Future<void> Function() onNextEpisode;
  final Future<void> Function(bool) onAutoAdvance;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;
  final ValueChanged<bool> onControlsHoverChanged;
  final Future<void> Function() onFit;
  final ValueChanged<VideoFitMode> onSetFit;
  final Future<void> Function() onEpisodes;
  final Future<void> Function(bool) onFullscreen;
  final Future<double?> Function() onReadBrightness;
  final Future<void> Function(double) onBrightness;

  @override
  State<_VideoPlayerInteractionLayer> createState() =>
      _VideoPlayerInteractionLayerState();
}

final class _VideoPlayerInteractionLayerState
    extends State<_VideoPlayerInteractionLayer> {
  Duration? _seekPreviewPosition;
  int _previewRevision = 0;
  bool _fine = false;
  bool _committing = false;
  Duration? _origin;

  @override
  void didUpdateWidget(covariant _VideoPlayerInteractionLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snapshot.duration <= Duration.zero) {
      _previewRevision++;
      _seekPreviewPosition = null;
    }
  }

  bool get _canPreview =>
      mounted &&
      !widget.snapshot.controlsLocked &&
      widget.snapshot.duration > Duration.zero;

  void _updateSeekPreview(Duration position, [bool fine = false]) {
    if (!_canPreview) return;
    _previewRevision++;
    if (_seekPreviewPosition == null || _committing) {
      _origin = widget.snapshot.position;
    }
    _committing = false;
    _fine = fine;
    setState(() => _seekPreviewPosition = position);
  }

  Future<void> _commitSeekPreview(Duration position) async {
    if (!_canPreview) return;
    final revision = ++_previewRevision;
    _committing = true;
    setState(() => _seekPreviewPosition = position);
    try {
      await widget.onSeek(position);
    } finally {
      if (mounted && _previewRevision == revision) {
        setState(() => _seekPreviewPosition = null);
      }
    }
  }

  void _cancelSeekPreview() {
    if (mounted && _seekPreviewPosition != null) {
      setState(() => _seekPreviewPosition = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (videoPlayerUsesPointerControls(context))
          VideoPlayerPointerLayer(
            controller: widget.controller,
            snapshot: snapshot,
            onPlayOrPause: () => unawaited(widget.onPlayOrPause()),
            onFullscreen: () =>
                unawaited(widget.onFullscreen(!snapshot.fullscreenRequested)),
            onSeekPreviewChanged: _updateSeekPreview,
            onSeekPreviewEnded: (position) =>
                unawaited(_commitSeekPreview(position)),
            onSeekPreviewCanceled: _cancelSeekPreview,
            onInteractionStart: widget.onInteractionStart,
            onInteractionEnd: widget.onInteractionEnd,
          )
        else
          VideoPlayerGestureLayer(
            snapshot: snapshot,
            onToggleControls: () => unawaited(widget.onToggleControls()),
            onPlayOrPause: () => unawaited(widget.onPlayOrPause()),
            onSeekPreviewChanged: _updateSeekPreview,
            onSeekPreviewEnded: (position) =>
                unawaited(_commitSeekPreview(position)),
            onSeekPreviewCanceled: _cancelSeekPreview,
            onQuickSeek: widget.onSeek,
            onSetFit: widget.onSetFit,
            onHoldRate: widget.onHoldRate,
            onReadSystemVolume: widget.onReadSystemVolume,
            onSystemVolume: widget.onSystemVolume,
            onReadBrightness: widget.onReadBrightness,
            onBrightness: (value) => unawaited(widget.onBrightness(value)),
            locked: snapshot.controlsLocked,
            onInteractionStart: widget.onInteractionStart,
            onInteractionEnd: widget.onInteractionEnd,
          ),
        if (!snapshot.controlsLocked)
          VideoPlayerChrome(
            topRightAction: widget.topRightAction,
            onControlsHoverChanged: widget.onControlsHoverChanged,
            controller: widget.controller,
            snapshot: snapshot,
            activeEpisode: widget.activeEpisode,
            reduceMotion: widget.reduceMotion,
            seekPreviewPosition: _seekPreviewPosition,
            onExit: () => unawaited(widget.onExit()),
            onSeekPreviewChanged: _updateSeekPreview,
            onSeekPreviewEnded: (position) =>
                unawaited(_commitSeekPreview(position)),
            onSeekPreviewCanceled: _cancelSeekPreview,
            onRate: widget.onRate,
            onEnhancementMode: widget.onEnhancementMode,
            onFit: widget.onFit,
            onEpisodes: () => unawaited(widget.onEpisodes()),
            onFullscreen: (value) => unawaited(widget.onFullscreen(value)),
            onPreviousEpisode: widget.onPreviousEpisode,
            onNextEpisode: widget.onNextEpisode,
            onAutoAdvance: widget.onAutoAdvance,
            onInteractionStart: widget.onInteractionStart,
            onInteractionEnd: widget.onInteractionEnd,
          ),
        if (_seekPreviewPosition == null &&
            snapshot.completed &&
            (!snapshot.autoAdvance || !snapshot.hasNextEpisode))
          VideoPlayerCompletionLayer(
            snapshot: snapshot,
            tvMode: false,
            onReplay: () => unawaited(widget.controller.replay()),
            onNextEpisode: () => unawaited(widget.onNextEpisode()),
          ),
        if (_seekPreviewPosition case final position?)
          IgnorePointer(
            child: Center(
              child: VideoPlayerFeedback(
                key: const Key('video-player-seek-preview'),
                icon: position < (_origin ?? snapshot.position)
                    ? Icons.fast_rewind_rounded
                    : Icons.fast_forward_rounded,
                title: _committing
                    ? '正在跳转'
                    : _fine
                    ? '精细定位'
                    : '拖动进度',
                delta: position - (_origin ?? snapshot.position),
                detail:
                    '${videoPlayerTime(position)} / ${videoPlayerTime(snapshot.duration)}',
                detailKey: const Key('video-player-seek-preview-time'),
                progress:
                    position.inMicroseconds / snapshot.duration.inMicroseconds,
              ),
            ),
          ),
      ],
    );
  }
}
