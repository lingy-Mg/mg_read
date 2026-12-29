/// Desktop picture input. The chrome sits above this layer so scrolling over
/// a control never changes playback volume. Only released drags reach the player.
library;

// Internal UI, not exported by the package.
// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_feedback.dart';
import 'video_seek_target.dart';

final class VideoPlayerPointerLayer extends StatefulWidget {
  const VideoPlayerPointerLayer({
    required this.controller,
    required this.snapshot,
    required this.onPlayOrPause,
    required this.onFullscreen,
    required this.onSeekPreviewChanged,
    required this.onSeekPreviewEnded,
    required this.onSeekPreviewCanceled,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    super.key,
  });

  final VideoPlayerController controller;
  final VideoPlayerSnapshot snapshot;
  final VoidCallback onPlayOrPause;
  final VoidCallback onFullscreen;
  final ValueChanged<Duration> onSeekPreviewChanged;
  final ValueChanged<Duration> onSeekPreviewEnded;
  final VoidCallback onSeekPreviewCanceled;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;

  @override
  State<VideoPlayerPointerLayer> createState() =>
      _VideoPlayerPointerLayerState();
}

final class _VideoPlayerPointerLayerState
    extends State<VideoPlayerPointerLayer> {
  Timer? _volumeTimer;
  Timer? _fitTimer;
  double? _targetVolume;
  Duration? _preview;
  Duration _base = Duration.zero;
  double _distance = 0;

  @override
  void didUpdateWidget(covariant VideoPlayerPointerLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snapshot.fitMode != oldWidget.snapshot.fitMode) {
      _fitTimer?.cancel();
      _fitTimer = Timer(const Duration(milliseconds: 950), () {
        setState(() => _fitTimer = null);
      });
    }
    if (_preview != null && widget.snapshot.duration <= Duration.zero) {
      _preview = null;
      widget.onInteractionEnd();
    }
  }

  void _startDrag(DragStartDetails details) {
    if (widget.snapshot.duration <= Duration.zero) return;
    _volumeTimer?.cancel();
    _volumeTimer = null;
    _fitTimer?.cancel();
    _fitTimer = null;
    _base = widget.snapshot.position;
    _distance = 0;
    _preview = _base;
    widget.onInteractionStart();
    widget.onSeekPreviewChanged(_base);
  }

  void _updateDrag(DragUpdateDetails details) {
    if (_preview == null) return;
    _distance += details.delta.dx;
    final target = videoDragTarget(
      base: _base,
      duration: widget.snapshot.duration,
      distance: _distance,
      width: context.size!.width,
    );
    if (_preview == target) return;
    _preview = target;
    widget.onSeekPreviewChanged(target);
  }

  void _finishDrag({bool commit = false}) {
    if (!mounted) return;
    final target = _preview;
    if (target == null) return;
    _preview = null;
    if (commit && target != _base && widget.snapshot.duration > Duration.zero) {
      widget.onSeekPreviewEnded(target);
    } else {
      widget.onSeekPreviewCanceled();
    }
    widget.onInteractionEnd();
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta = event.scrollDelta;
    if (delta.dy.abs() <= delta.dx.abs()) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => unawaited(_volume(-delta.dy)),
    );
  }

  void _pan(PointerPanZoomUpdateEvent event) {
    final delta = event.panDelta;
    if (event.scale == 1 &&
        event.rotation == 0 &&
        delta.dy.abs() > delta.dx.abs()) {
      unawaited(_volume(delta.dy));
    }
  }

  // The stage remounts this layer on episode changes or lock. Accumulate
  // trackpad deltas while waiting, keeping just one pending output volume.
  Future<void> _volume(double delta) async {
    if (!mounted || _preview != null) return;
    final current = _targetVolume ?? widget.controller.snapshot.volume;
    final next = (current + (delta / 20).clamp(-5.0, 5.0)).clamp(0.0, 100.0);
    final busy = _targetVolume != null;
    setState(() {
      _volumeTimer?.cancel();
      _volumeTimer = Timer(const Duration(milliseconds: 800), () {
        setState(() => _volumeTimer = null);
      });
    });
    if (next == current) return;
    _targetVolume = next;
    if (busy) return;
    while (mounted && _targetVolume != null) {
      final snapshot = widget.controller.snapshot;
      if (snapshot.status != VideoPlayerStatus.ready ||
          snapshot.controlsLocked) {
        _targetVolume = null;
        return;
      }
      final value = _targetVolume!;
      await widget.controller.setVolume(value);
      if (_targetVolume == value) _targetVolume = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final volume = _targetVolume ?? widget.snapshot.volume;
    return IgnorePointer(
      ignoring: widget.snapshot.controlsLocked,
      child: Listener(
        onPointerSignal: _wheel,
        onPointerPanZoomUpdate: _pan,
        // An accepted drag can receive onEnd even on pointer cancellation.
        onPointerCancel: (_) => _finishDrag(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Trackpad pans are scroll input, not primary-button drags.
          supportedDevices: const {
            PointerDeviceKind.mouse,
            PointerDeviceKind.touch,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
          },
          onTap: widget.onPlayOrPause,
          onDoubleTap: widget.onFullscreen,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: _startDrag,
          onHorizontalDragUpdate: _updateDrag,
          onHorizontalDragEnd: (_) => _finishDrag(commit: true),
          onHorizontalDragCancel: _finishDrag,
          child: MouseRegion(
            cursor: !widget.snapshot.controlsVisible && widget.snapshot.playing
                ? SystemMouseCursors.none
                : SystemMouseCursors.basic,
            child: Semantics(
              label: '视频画面',
              hint: '单击播放或暂停，双击切换全屏，横向拖动调整进度，滚轮调节音量',
              child: _volumeTimer == null
                  ? _fitTimer == null
                        ? null
                        : IgnorePointer(
                            child: Center(
                              child: VideoPlayerFeedback(
                                icon: Icons.aspect_ratio_rounded,
                                title: switch (widget.snapshot.fitMode) {
                                  VideoFitMode.contain => '适应画面',
                                  VideoFitMode.cover => '填充画面',
                                  VideoFitMode.stretch => '拉伸画面',
                                },
                              ),
                            ),
                          )
                  : IgnorePointer(
                      child: Center(
                        child: VideoPlayerFeedback(
                          key: const Key('video-player-volume-feedback'),
                          icon: volume == 0
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          title: '音量 ${volume.round()}%',
                          progress: volume / 100,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _volumeTimer?.cancel();
    _fitTimer?.cancel();
    super.dispose();
  }
}
