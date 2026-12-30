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
    if (!mounted) return;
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
  const _TvTimeline({
    required this.snapshot,
    required this.onSeek,
    required this.compact,
  });
  final VideoPlayerSnapshot snapshot;
  final Future<void> Function(Duration) onSeek;
  final bool compact;

  @override
  State<_TvTimeline> createState() => _TvTimelineState();
}

class _TvTimelineState extends State<_TvTimeline> {
  Duration? _preview;
  bool _dragging = false;
  int _revision = 0;

  @override
  void didUpdateWidget(_TvTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snapshot.duration <= Duration.zero ||
        oldWidget.snapshot.activeGroupId != widget.snapshot.activeGroupId ||
        oldWidget.snapshot.activeEpisodeId != widget.snapshot.activeEpisodeId) {
      _cancelPreview();
    }
  }

  void _cancelPreview() {
    _revision++;
    _dragging = false;
    _preview = null;
  }

  Future<void> _commit(double value) async {
    if (!mounted || !_dragging || widget.snapshot.duration <= Duration.zero) {
      return;
    }
    final revision = ++_revision;
    _dragging = false;
    final target = Duration(milliseconds: value.round());
    setState(() => _preview = target);
    try {
      await widget.onSeek(target);
    } finally {
      if (mounted && _revision == revision) {
        setState(() => _preview = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final compact = widget.compact;
    final position = _preview ?? snapshot.position;
    final duration = snapshot.duration.inMilliseconds;
    final max = duration > 0 ? duration.toDouble() : 1.0;
    final value = position.inMilliseconds.clamp(0, max.toInt()).toDouble();
    final selection = videoSelectionById(
      snapshot.groups,
      snapshot.activeGroupId ?? '',
      snapshot.activeEpisodeId ?? '',
    );
    final subtitle = <String>{
      if (selection != null && snapshot.groups.length > 1)
        selection.group.title,
      if (selection != null) selection.episode.title,
    }..remove(snapshot.title);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      snapshot.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 19 : 28,
                        fontWeight: videoPlayerMedium,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    SizedBox(width: compact ? 10 : 16),
                    Flexible(
                      child: Text(
                        subtitle.join(' · '),
                        key: const Key('tv-video-selection'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 15 : 21,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .4,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${_preview == null ? "" : "定位  "}${videoPlayerTime(position)} / ${duration > 0 ? videoPlayerTime(snapshot.duration) : "--:--"}',
                  key: const Key('tv-video-time'),
                  style: TextStyle(
                    fontSize: compact ? 16 : 23,
                    fontWeight: _preview == null
                        ? videoPlayerRegular
                        : videoPlayerMedium,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
        // A slider in the focus graph would steal D-pad left/right and make
        // the first row of buttons harder to reach. Keep its touch semantics.
        ExcludeFocus(
          child: SizedBox(
            height: compact ? 36 : 46,
            child: Listener(
              // Remote Back can remove the band before this touch ends.
              onPointerCancel: (_) {
                if (mounted) setState(_cancelPreview);
              },
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: compact ? 4 : 6,
                  secondaryActiveTrackColor: Colors.white60,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  thumbShape: RoundSliderThumbShape(
                    enabledThumbRadius: compact ? 7 : 9,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 22,
                  ),
                ),
                child: MotionSlider(
                  key: const Key('tv-video-progress'),
                  padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
                  value: value,
                  max: max,
                  secondaryTrackValue: snapshot.bufferedPosition.inMilliseconds
                      .clamp(value.toInt(), max.toInt())
                      .toDouble(),
                  semanticFormatterCallback: (v) =>
                      videoPlayerTime(Duration(milliseconds: v.round())),
                  onChangeStart: (_) {
                    _revision++;
                    _dragging = true;
                  },
                  onChanged: duration > 0
                      ? (v) {
                          if (mounted && _dragging) {
                            setState(
                              () =>
                                  _preview = Duration(milliseconds: v.round()),
                            );
                          }
                        }
                      : null,
                  onChangeEnd: (v) => unawaited(_commit(v)),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
