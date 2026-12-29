/// Touch-only gestures on the picture. The session owns playback, temporary
/// rate restoration and invalidation when switching episodes or locking input.
library;

// Internal UI, not exported by the package.
// ignore_for_file: public_member_api_docs

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/models.dart';
import 'video_player_feedback.dart';
import 'video_player_rate.dart';
import 'video_player_visuals.dart';
import 'video_seek_target.dart';

final class VideoPlayerGestureLayer extends StatefulWidget {
  const VideoPlayerGestureLayer({
    required this.snapshot,
    required this.onToggleControls,
    required this.onPlayOrPause,
    required this.onQuickSeek,
    required this.onSetFit,
    required this.onSeekPreviewChanged,
    required this.onSeekPreviewEnded,
    required this.onSeekPreviewCanceled,
    required this.onHoldRate,
    required this.onReadSystemVolume,
    required this.onSystemVolume,
    required this.onReadBrightness,
    required this.onBrightness,
    required this.locked,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    super.key,
  });

  final VideoPlayerSnapshot snapshot;
  final VoidCallback onToggleControls;
  final VoidCallback onPlayOrPause;
  final Future<void> Function(Duration) onQuickSeek;
  final ValueChanged<VideoFitMode> onSetFit;
  final ValueChanged<Duration> onSeekPreviewChanged;
  final ValueChanged<Duration> onSeekPreviewEnded;
  final VoidCallback onSeekPreviewCanceled;
  final ValueChanged<double?> onHoldRate;
  final Future<double?> Function() onReadSystemVolume;
  final Future<void> Function(double) onSystemVolume;
  final Future<double?> Function() onReadBrightness;
  final ValueChanged<double> onBrightness;
  final bool locked;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;

  @override
  State<VideoPlayerGestureLayer> createState() =>
      _VideoPlayerGestureLayerState();
}

final class _VideoPlayerGestureLayerState
    extends State<VideoPlayerGestureLayer> {
  Timer? _hudTimer;
  VideoPlayerFeedback? _hud;
  Timer? _singleTap;
  bool _secondTap = false;
  final _contacts = <int, Offset>{};
  bool _multiTouch = false;
  double? _initialSpan;
  VideoFitMode? _pinchTarget;
  Offset _lastTap = Offset.zero;
  int _skipSide = 0;
  Duration _skipOrigin = Duration.zero;
  Duration _skipTarget = Duration.zero;
  Future<void>? _pendingSeek;
  Duration _seekBase = Duration.zero;
  Duration? _seekPreview;
  double _horizontalDistance = 0;
  bool _brightnessGesture = false;
  bool _verticalGestureActive = false;
  double _verticalDistance = 0;
  double? _verticalBase;
  int _verticalReadGeneration = 0;
  double? _holdSpeed;
  double _defaultHoldSpeed = 2;

  @override
  void didUpdateWidget(covariant VideoPlayerGestureLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.snapshot.playing) _finishLongPress();
    if (widget.snapshot.duration <= Duration.zero) {
      if (_seekPreview != null) widget.onInteractionEnd();
      _seekPreview = null;
      _pendingSeek = null;
      if (_skipSide != 0) _clearFeedback();
    }
  }

  void _showHud(
    IconData icon,
    String title, {
    String? detail,
    double? progress,
  }) {
    _hudTimer?.cancel();
    setState(() {
      _hud = VideoPlayerFeedback(
        key: const Key('video-player-gesture-hud'),
        icon: icon,
        title: title,
        detail: detail,
        progress: progress,
      );
    });
  }

  void _finishHudSoon() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 750), _clearFeedback);
  }

  void _clearFeedback() {
    _hudTimer?.cancel();
    _skipSide = 0;
    if (_hud != null) setState(() => _hud = null);
  }

  int _side(Offset point) {
    final third = (context.size?.width ?? 0) / 3;
    if (point.dx < third) return -1;
    if (point.dx > third * 2) return 1;
    return 0;
  }

  // Disambiguate the first two taps only. Later taps on the same side take
  // effect on release, including the third tap of an odd-length sequence.
  void _tap(TapUpDetails details) {
    if (_multiTouch) return;
    final point = details.localPosition;
    final side = _side(point);
    if (_skipSide != 0 && side == _skipSide) {
      _singleTap?.cancel();
      _skip(side);
      return;
    }
    final doubleTap =
        _secondTap &&
        _side(_lastTap) == side &&
        (point - _lastTap).distance <= kDoubleTapSlop;
    _singleTap?.cancel();
    if (!doubleTap) {
      _lastTap = point;
      _singleTap = Timer(kDoubleTapTimeout, () {
        _clearFeedback();
        widget.onToggleControls();
      });
      return;
    }
    _verticalReadGeneration++;
    if (side == 0) {
      _clearFeedback();
      widget.onPlayOrPause();
      unawaited(HapticFeedback.selectionClick());
      return;
    }
    // A reverse double tap should undo one step even if MediaKit is still
    // reporting the position before the original forward jump.
    if (_skipSide == 0 && _pendingSeek == null) {
      _skipTarget = widget.snapshot.position;
    }
    _skipOrigin = _skipTarget;
    _skip(side);
  }

  void _skip(int side) {
    final duration = widget.snapshot.duration;
    if (duration <= Duration.zero) {
      _showHud(Icons.timer_off_outlined, '暂时无法跳转');
      _finishHudSoon();
      return;
    }
    _skipSide = side;
    final next = _skipTarget + Duration(seconds: side * 10);
    final target = next < Duration.zero
        ? Duration.zero
        : next > duration
        ? duration
        : next;
    if (target != _skipTarget) {
      _skipTarget = target;
      unawaited(_submitSkip(target));
      unawaited(HapticFeedback.selectionClick());
    }
    final delta = (target - _skipOrigin).abs();
    final title = delta.inSeconds == 0
        ? (side < 0 ? '已到开头' : '已到结尾')
        : '${side < 0 ? '后退' : '快进'} ${delta.inSeconds} 秒';
    _showHud(
      side < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
      title,
      detail: videoPlayerTime(target),
    );
    _finishHudSoon();
    widget.onInteractionEnd();
  }

  Future<void> _submitSkip(Duration target) async {
    final request = _pendingSeek = widget.onQuickSeek(target);
    try {
      await request;
    } finally {
      if (identical(_pendingSeek, request)) _pendingSeek = null;
    }
  }

  void _beginGesture({bool showControls = false}) {
    _singleTap?.cancel();
    _verticalReadGeneration++;
    _clearFeedback();
    if (showControls || widget.snapshot.controlsVisible) {
      widget.onInteractionStart();
    }
  }

  void _startSeek(DragStartDetails details) {
    if (_multiTouch) return;
    _beginGesture(showControls: true);
    _horizontalDistance = 0;
    _seekBase = _pendingSeek == null ? widget.snapshot.position : _skipTarget;
    _seekPreview = _seekBase;
    widget.onSeekPreviewChanged(_seekBase);
  }

  void _updateSeek(DragUpdateDetails details) {
    if (_seekPreview == null) return;
    _horizontalDistance += details.primaryDelta ?? 0;
    final target = videoDragTarget(
      base: _seekBase,
      duration: widget.snapshot.duration,
      distance: _horizontalDistance,
      width: context.size?.width ?? 0,
    );
    _seekPreview = target;
    widget.onSeekPreviewChanged(target);
  }

  void _finishSeek(DragEndDetails details) {
    final target = _seekPreview;
    if (target == null) return;
    _seekPreview = null;
    if (target != _seekBase) {
      widget.onSeekPreviewEnded(target);
    } else {
      widget.onSeekPreviewCanceled();
    }
    widget.onInteractionEnd();
  }

  void _cancelSeek() {
    if (_seekPreview == null) return;
    _seekPreview = null;
    widget.onSeekPreviewCanceled();
    widget.onInteractionEnd();
  }

  Future<void> _startVertical(DragStartDetails details) async {
    if (_multiTouch) return;
    _beginGesture();
    _verticalGestureActive = true;
    _verticalDistance = 0;
    _verticalBase = null;
    _brightnessGesture =
        details.localPosition.dx < (context.size?.width ?? 0) / 2;
    final generation = _verticalReadGeneration;
    final icon = _brightnessGesture
        ? Icons.brightness_6_rounded
        : Icons.volume_up_rounded;
    final label = _brightnessGesture ? '亮度' : '系统音量';
    _showHud(icon, label, detail: '读取中');
    final value = _brightnessGesture
        ? await widget.onReadBrightness()
        : await widget.onReadSystemVolume();
    if (!mounted || generation != _verticalReadGeneration) return;
    if (value == null) {
      _showHud(icon, label, detail: '当前设备不支持');
    } else {
      _verticalBase = _brightnessGesture ? value : value / 100;
      _applyVertical();
    }
    if (!_verticalGestureActive) _finishHudSoon();
  }

  void _updateVertical(DragUpdateDetails details) {
    if (!_verticalGestureActive) return;
    _verticalDistance += details.primaryDelta ?? 0;
    _applyVertical();
  }

  void _applyVertical() {
    final base = _verticalBase;
    if (base == null) return;
    final delta = -_verticalDistance / (context.size?.height ?? 1);
    final value = (base + delta).clamp(_brightnessGesture ? .05 : 0.0, 1.0);
    if (_brightnessGesture) {
      widget.onBrightness(value);
    } else {
      unawaited(widget.onSystemVolume(value * 100));
    }
    _showHud(
      _brightnessGesture
          ? Icons.brightness_6_rounded
          : value == 0
          ? Icons.volume_off_rounded
          : Icons.volume_up_rounded,
      '${_brightnessGesture ? '亮度' : '系统音量'} ${(value * 100).round()}%',
      progress: value,
    );
  }

  void _finishVertical(DragEndDetails details) {
    if (!_verticalGestureActive) return;
    _verticalGestureActive = false;
    _finishHudSoon();
    widget.onInteractionEnd();
  }

  void _cancelVertical() {
    if (!_verticalGestureActive) return;
    _verticalGestureActive = false;
    _verticalReadGeneration++;
    _clearFeedback();
    widget.onInteractionEnd();
  }

  void _startLongPress(LongPressStartDetails details) {
    if (_multiTouch || !widget.snapshot.playing || _holdSpeed != null) return;
    _beginGesture();
    _defaultHoldSpeed = widget.snapshot.rate >= 2 ? 3 : 2;
    _setHoldSpeed(_defaultHoldSpeed);
  }

  void _moveLongPress(LongPressMoveUpdateDetails details) {
    if (_holdSpeed == null) return;
    final dy = details.offsetFromOrigin.dy;
    _setHoldSpeed(
      dy < -48
          ? 3
          : dy > 48
          ? 1.5
          : _defaultHoldSpeed,
    );
  }

  void _setHoldSpeed(double rate) {
    if (_holdSpeed == rate) return;
    _holdSpeed = rate;
    widget.onHoldRate(rate);
    unawaited(HapticFeedback.selectionClick());
    _showHud(
      Icons.fast_forward_rounded,
      '${videoPlayerRateLabel(rate)} 快进播放',
      detail: '上下滑动调速 · 松开恢复',
    );
  }

  void _finishLongPress() {
    if (_holdSpeed == null) return;
    _holdSpeed = null;
    widget.onHoldRate(null);
    unawaited(HapticFeedback.selectionClick());
    _clearFeedback();
    widget.onInteractionEnd();
  }

  void _cancelSingleFingerInput() {
    _singleTap?.cancel();
    _secondTap = false;
    _verticalReadGeneration++;
    _cancelSeek();
    _cancelVertical();
    _finishLongPress();
    _clearFeedback();
  }

  // Track contact span separately so horizontal/vertical drags keep their
  // single-finger recognizers. Once a second finger lands, neither finger
  // can resume a one-finger drag until both are up.
  void _down(PointerDownEvent event) {
    if (widget.locked) return;
    _contacts[event.pointer] = event.localPosition;
    if (_contacts.length == 1) {
      _multiTouch = false;
      _secondTap = _singleTap?.isActive == true;
      _singleTap?.cancel();
      return;
    }
    _cancelSingleFingerInput();
    if (!_multiTouch) {
      _multiTouch = true;
      _initialSpan = _span;
      widget.onInteractionStart();
    } else {
      _initialSpan = null;
      _pinchTarget = null;
    }
  }

  double get _span => (_contacts.values.first - _contacts.values.last).distance;

  void _move(PointerMoveEvent event) {
    if (!mounted || !_contacts.containsKey(event.pointer)) return;
    _contacts[event.pointer] = event.localPosition;
    final initial = _initialSpan;
    if (initial == null || _contacts.length != 2) return;
    final delta = _span - initial;
    final target = delta.abs() < 42
        ? null
        : delta > 0
        ? VideoFitMode.cover
        : VideoFitMode.contain;
    if (target == _pinchTarget) return;
    _pinchTarget = target;
    if (target == null) {
      _clearFeedback();
      return;
    }
    _showHud(
      Icons.aspect_ratio_rounded,
      target == VideoFitMode.cover ? '填充画面' : '适应画面',
      detail: '松手生效',
    );
  }

  void _release(PointerEvent event) {
    if (!mounted) return;
    _contacts.remove(event.pointer);
    // Flutter may end an accepted drag on cancellation. Drop the pending
    // target before the recognizer can turn cancellation into a commit.
    if (event is PointerCancelEvent) _cancelSingleFingerInput();
    if (!_multiTouch || _contacts.length != 1) return;
    final target = _pinchTarget;
    _initialSpan = null;
    _pinchTarget = null;
    _clearFeedback();
    if (event is PointerUpEvent && target != null) widget.onSetFit(target);
    widget.onInteractionEnd();
  }

  @override
  Widget build(BuildContext context) {
    final canSeek = !widget.locked && widget.snapshot.duration > Duration.zero;
    return Stack(
      fit: StackFit.expand,
      children: [
        Semantics(
          label: '视频手势区域',
          onTap: widget.onToggleControls,
          hint: widget.locked
              ? '播放器手势已锁定，点击显示解锁按钮'
              : '单击显示或隐藏控制栏。双击左侧后退十秒，中间播放或暂停，右侧快进十秒。长按加速，横滑调整进度，左侧上下滑调亮度，右侧调系统音量。',
          child: TapRegion(
            onTapOutside: (_) {
              _cancelSingleFingerInput();
              _initialSpan = null;
              _pinchTarget = null;
            },
            child: Listener(
              onPointerDown: _down,
              onPointerUp: _release,
              onPointerMove: _move,
              onPointerCancel: _release,
              child: GestureDetector(
                key: const Key('video-player-gesture-layer'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                onTap: widget.locked ? widget.onToggleControls : null,
                onTapUp: widget.locked ? null : _tap,
                onHorizontalDragStart: canSeek ? _startSeek : null,
                onHorizontalDragUpdate: canSeek ? _updateSeek : null,
                onHorizontalDragEnd: canSeek ? _finishSeek : null,
                onHorizontalDragCancel: canSeek ? _cancelSeek : null,
                onVerticalDragStart: widget.locked ? null : _startVertical,
                onVerticalDragUpdate: widget.locked ? null : _updateVertical,
                onVerticalDragEnd: widget.locked ? null : _finishVertical,
                onVerticalDragCancel: widget.locked ? null : _cancelVertical,
                onLongPressStart: widget.locked ? null : _startLongPress,
                onLongPressMoveUpdate: widget.locked ? null : _moveLongPress,
                onLongPressEnd: widget.locked
                    ? null
                    : (_) => _finishLongPress(),
                onLongPressCancel: widget.locked ? null : _finishLongPress,
              ),
            ),
          ),
        ),
        if (_hud case final hud?)
          IgnorePointer(
            child: Align(
              alignment: Alignment(_skipSide * .72, -.4),
              child: SafeArea(minimum: const EdgeInsets.all(8), child: hud),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _singleTap?.cancel();
    _hudTimer?.cancel();
    super.dispose();
  }
}
