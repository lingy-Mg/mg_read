/// Transport timeline. The slider still owns rendering, keyboard and semantics.
/// Pointer input is tracked separately so leaving the track can reduce speed
/// without a jump, and only the pointer that began the preview can commit it.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'video_player_visuals.dart';

/// A seek bar with a preview on hover and a fine scrub zone above the track.
final class VideoPlayerTimeline extends StatefulWidget {
  /// Builds a time-based slider. A zero duration disables preview and seeking.
  const VideoPlayerTimeline({
    required this.position,
    required this.duration,
    required this.buffered,
    required this.onPreview,
    required this.onCommit,
    required this.onCancel,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    super.key,
  });

  /// Current playback time or the target under the pointer.
  final Duration position;

  /// Total media duration.
  final Duration duration;

  /// The backend's buffered endpoint.
  final Duration buffered;

  /// Updates the local preview without seeking the backend.
  final void Function(Duration target, bool fine) onPreview;

  /// Submits the target once, on release.
  final ValueChanged<Duration> onCommit;

  /// Restores the previous time without issuing a command.
  final VoidCallback onCancel;

  /// Holds the chrome during pointer or accessibility input.
  final VoidCallback onInteractionStart;

  /// Restarts auto-hide after an interaction.
  final VoidCallback onInteractionEnd;

  @override
  State<VideoPlayerTimeline> createState() => _VideoPlayerTimelineState();
}

final class _VideoPlayerTimelineState extends State<VideoPlayerTimeline> {
  static const _inset = 8.0;
  double? _hover;
  int? _pointer;
  final _pressed = <int>{};
  double _target = 0;
  Offset _last = Offset.zero;
  bool _fine = false;
  bool get _enabled => widget.duration.inMilliseconds > 0;

  @override
  void didUpdateWidget(VideoPlayerTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _hover = null;
      _pointer = null;
    }
  }

  double _fraction(double x, double width) =>
      ((x - _inset) / (width - _inset * 2)).clamp(0.0, 1.0);
  Duration _time(double fraction) => widget.duration * fraction;

  void _start(PointerDownEvent event, double width) {
    _pressed.add(event.pointer);
    if (_pointer != null || event.buttons != kPrimaryButton) return;
    _pointer = event.pointer;
    _last = event.localPosition;
    _target = _fraction(_last.dx, width);
    _fine = false;
    widget.onInteractionStart();
    setState(() => _hover = null);
    widget.onPreview(_time(_target), false);
  }

  void _move(PointerMoveEvent event, double width) {
    if (!mounted || _pointer != event.pointer) return;
    final offset = event.localPosition;
    // Hysteresis avoids switching speeds repeatedly around the boundary.
    _fine = offset.dy < (_fine ? -20 : -40);
    final delta = (offset.dx - _last.dx) / (width - _inset * 2);
    _last = offset;
    _target = (_target + delta * (_fine ? .1 : 1)).clamp(0.0, 1.0);
    widget.onPreview(_time(_target), _fine);
  }

  void _end(PointerEvent event) {
    // A rotation or episode change may have unmounted the original hit path.
    if (!mounted) return;
    // A nested Slider can report an end even after cancellation. Ignore its
    // recognizer for this dispatch only. Keyboard and semantics still work.
    scheduleMicrotask(() => _pressed.remove(event.pointer));
    if (_pointer != event.pointer) return;
    setState(() => _pointer = null);
    if (event is PointerUpEvent) {
      widget.onCommit(_time(_target));
    } else {
      widget.onCancel();
    }
    widget.onInteractionEnd();
  }

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    final active = _hover != null || _pointer != null;
    final max = _enabled ? widget.duration.inMilliseconds.toDouble() : 1.0;
    final value = _enabled
        ? widget.position.inMilliseconds.clamp(0, max.toInt()).toDouble()
        : 0.0;
    return SizedBox(
      height: pointer ? 32 : 44,
      // Playback always runs left-to-right, including in an RTL host.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final hover = _hover;
            final interactive = _enabled && width > _inset * 2;
            return Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                MouseRegion(
                  cursor: interactive
                      ? SystemMouseCursors.click
                      : MouseCursor.defer,
                  onHover: pointer && interactive
                      ? (event) {
                          if (_pointer == null) {
                            setState(() => _hover = event.localPosition.dx);
                          }
                        }
                      : null,
                  onExit: (_) {
                    if (_hover != null) setState(() => _hover = null);
                  },
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: interactive
                        ? (event) => _start(event, width)
                        : null,
                    onPointerMove: interactive
                        ? (event) => _move(event, width)
                        : null,
                    onPointerUp: _end,
                    onPointerCancel: _end,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: active ? 6 : 4,
                        activeTrackColor: videoPlayerAccent,
                        secondaryActiveTrackColor: const Color(0xB3FFFFFF),
                        inactiveTrackColor: const Color(0x52FFFFFF),
                        thumbColor: Colors.white,
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: active ? 8 : 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 16,
                        ),
                        trackShape: const RectangularSliderTrackShape(),
                      ),
                      child: MotionSlider(
                        key: const Key('video-player-slider'),
                        padding: const EdgeInsets.symmetric(horizontal: _inset),
                        value: value,
                        max: max,
                        semanticFormatterCallback: (v) =>
                            videoPlayerTime(Duration(milliseconds: v.round())),
                        secondaryTrackValue: _enabled
                            ? widget.buffered.inMilliseconds
                                  .clamp(value.toInt(), max.toInt())
                                  .toDouble()
                            : null,
                        onChangeStart: (_) {
                          if (_pressed.isEmpty) widget.onInteractionStart();
                        },
                        onChanged: interactive
                            ? (v) {
                                if (_pressed.isEmpty) {
                                  widget.onPreview(
                                    Duration(milliseconds: v.round()),
                                    false,
                                  );
                                }
                              }
                            : null,
                        onChangeEnd: (v) {
                          if (_pressed.isNotEmpty) return;
                          widget.onCommit(Duration(milliseconds: v.round()));
                          widget.onInteractionEnd();
                        },
                      ),
                    ),
                  ),
                ),
                if (interactive && hover != null)
                  Positioned(
                    bottom: 9,
                    left: hover.clamp(_inset, width - _inset) - 1,
                    child: const IgnorePointer(
                      child: ColoredBox(
                        color: Colors.white,
                        child: SizedBox(width: 2, height: 14),
                      ),
                    ),
                  ),
                if (interactive && hover != null)
                  Positioned(
                    bottom: 34,
                    left: (hover - 48)
                        .clamp(0, (width - 96).clamp(0, width))
                        .toDouble(),
                    width: 96,
                    child: IgnorePointer(
                      child: Center(
                        child: VideoPlayerTransientFeedbackPanel(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Text(
                            videoPlayerTime(_time(_fraction(hover, width))),
                            key: const Key('video-player-hover-time'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: videoPlayerMedium,
                              fontSize: 14,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
