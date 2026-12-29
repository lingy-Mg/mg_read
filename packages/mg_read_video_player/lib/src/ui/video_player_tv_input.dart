/// Pointer gestures and seek previews local to the TV surface. Only committed
/// commands reach the session. Remote focus stays on the stage or its buttons.
part of 'video_player_tv_chrome.dart';

class _TvStageInput extends StatefulWidget {
  const _TvStageInput({
    required this.controller,
    required this.stageFocus,
    required this.onReveal,
  });
  final VideoPlayerController controller;
  final FocusNode stageFocus;
  final Future<void> Function() onReveal;

  @override
  State<_TvStageInput> createState() => _TvStageInputState();
}

class _TvStageInputState extends State<_TvStageInput> {
  bool _doubleClick = false;
  double? _targetVolume;

  bool _isClick(PointerDeviceKind? kind) =>
      kind == PointerDeviceKind.mouse || kind == PointerDeviceKind.trackpad;

  void _tap(TapUpDetails details) {
    if (_isClick(details.kind)) {
      widget.stageFocus.requestFocus();
      unawaited(widget.controller.playOrPause());
    } else {
      unawaited(widget.onReveal());
    }
  }

  void _doubleTap() {
    widget.stageFocus.requestFocus();
    final controller = widget.controller;
    if (_doubleClick) {
      unawaited(
        controller.requestFullscreen(!controller.snapshot.fullscreenRequested),
      );
    } else {
      unawaited(controller.playOrPause());
    }
  }

  // Precision trackpads can report many deltas before a backend acknowledges
  // its first volume change. Keep at most one newer target in that interval.
  Future<void> _volume(double delta) async {
    final current = _targetVolume ?? widget.controller.snapshot.volume;
    final next = (current + (delta / 20).clamp(-5.0, 5.0)).clamp(0.0, 100.0);
    if (next == current) return;
    final busy = _targetVolume != null;
    _targetVolume = next;
    if (busy) return;
    while (mounted && _targetVolume != null) {
      final value = _targetVolume!;
      await widget.controller.setVolume(value);
      if (_targetVolume == value) _targetVolume = null;
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) {
      if (event is! PointerScrollEvent) return;
      final delta = event.scrollDelta;
      if (delta.dy.abs() <= delta.dx.abs()) return;
      GestureBinding.instance.pointerSignalResolver.register(
        event,
        (_) => unawaited(_volume(-delta.dy)),
      );
    },
    onPointerPanZoomUpdate: (event) {
      final delta = event.panDelta;
      if (event.scale == 1 &&
          event.rotation == 0 &&
          delta.dy.abs() > delta.dx.abs()) {
        unawaited(_volume(delta.dy));
      }
    },
    child: GestureDetector(
      key: const Key('tv-video-stage'),
      behavior: HitTestBehavior.opaque,
      onTapUp: _tap,
      onDoubleTapDown: (details) => _doubleClick = _isClick(details.kind),
      onDoubleTap: _doubleTap,
    ),
  );
}

/// Hold the band while a pointer is down even if a drag leaves its bounds.
class _TvControlsPointerRegion extends StatefulWidget {
  const _TvControlsPointerRegion({
    required this.onChanged,
    required this.child,
  });
  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<_TvControlsPointerRegion> createState() =>
      _TvControlsPointerRegionState();
}

class _TvControlsPointerRegionState extends State<_TvControlsPointerRegion> {
  final _pressed = <int>{};
  bool _hovering = false;

  void _hover(bool value) {
    _hovering = value;
    widget.onChanged(value || _pressed.isNotEmpty);
  }

  void _release(PointerEvent event) {
    _pressed.remove(event.pointer);
    widget.onChanged(_hovering || _pressed.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => _hover(true),
    onHover: (_) => _hover(true),
    onExit: (_) => _hover(false),
    child: Listener(
      onPointerDown: (event) {
        _pressed.add(event.pointer);
        widget.onChanged(true);
      },
      onPointerUp: _release,
      onPointerCancel: _release,
      child: widget.child,
    ),
  );
}

class _TvTimeline extends StatefulWidget {
  const _TvTimeline({required this.snapshot, required this.onSeek});
  final VideoPlayerSnapshot snapshot;
  final Future<void> Function(Duration) onSeek;

  @override
  State<_TvTimeline> createState() => _TvTimelineState();
}

class _TvTimelineState extends State<_TvTimeline> {
  Duration? _preview;
  bool _dragging = false;

  Future<void> _commit(double value) async {
    if (!_dragging) return;
    _dragging = false;
    final target = Duration(milliseconds: value.round());
    setState(() => _preview = target);
    try {
      await widget.onSeek(target);
    } finally {
      if (mounted && !_dragging && _preview == target) {
        setState(() => _preview = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final position = _preview ?? snapshot.position;
    final duration = snapshot.duration.inMilliseconds;
    final max = duration > 0 ? duration.toDouble() : 1.0;
    final value = position.inMilliseconds.clamp(0, max.toInt()).toDouble();
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                snapshot.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${videoPlayerTime(position)} / ${videoPlayerTime(snapshot.duration)}',
                  key: const Key('tv-video-time'),
                  style: TextStyle(
                    fontSize: 16,
                    color: _preview == null ? Colors.white70 : Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
        // A slider in the focus graph would steal D-pad left/right and make
        // the first row of buttons harder to reach. Keep its touch semantics.
        ExcludeFocus(
          child: Listener(
            onPointerCancel: (_) {
              _dragging = false;
              setState(() => _preview = null);
            },
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                secondaryActiveTrackColor: Colors.white54,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
              ),
              child: MotionSlider(
                key: const Key('tv-video-progress'),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                value: value,
                max: max,
                secondaryTrackValue: snapshot.bufferedPosition.inMilliseconds
                    .clamp(value.toInt(), max.toInt())
                    .toDouble(),
                semanticFormatterCallback: (v) =>
                    videoPlayerTime(Duration(milliseconds: v.round())),
                onChangeStart: (_) => _dragging = true,
                onChanged: duration > 0
                    ? (v) => setState(
                        () => _preview = Duration(milliseconds: v.round()),
                      )
                    : null,
                onChangeEnd: (v) => unawaited(_commit(v)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
