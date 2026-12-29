/// Adaptive pointer and touch playback chrome for the video player.
///
/// Responsibilities:
/// - Render accessible playback controls over the engine-owned video surface.
/// - Keep mouse transport below and large touch transport over the picture.
/// - Own only presentation; command, seek-preview and modal lifetimes stay explicit.
///
/// Notes:
/// - This file emits semantic callbacks only and never touches a playback engine.
/// - Fullscreen buttons express host intent; they do not mutate system UI.
library;

// Cross-file UI helpers are intentionally package-private despite Dart's
// library-level public naming rules.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'package:flutter/material.dart';

import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_details_sheet.dart';
import 'video_player_input_guide.dart';
import 'video_player_rate.dart';
import 'video_player_settings_sheet.dart';
import 'video_player_transport.dart';
import 'video_player_visuals.dart' show videoPlayerUsesPointerControls;

/// Package-private overlay for one video session.
final class VideoPlayerChrome extends StatefulWidget {
  const VideoPlayerChrome({
    required this.controller,
    required this.snapshot,
    required this.activeEpisode,
    required this.reduceMotion,
    required this.seekPreviewPosition,
    required this.onExit,
    required this.onSeekPreviewChanged,
    required this.onSeekPreviewEnded,
    required this.onSeekPreviewCanceled,
    required this.onRate,
    required this.onEnhancementMode,
    required this.onFit,
    required this.onEpisodes,
    required this.onFullscreen,
    required this.onPreviousEpisode,
    required this.onNextEpisode,
    required this.onAutoAdvance,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    required this.onControlsHoverChanged,
    this.topRightAction,
    super.key,
  });

  final VideoPlayerController controller;
  final VideoPlayerSnapshot snapshot;
  final VideoEpisode? activeEpisode;
  final bool reduceMotion;
  final Duration? seekPreviewPosition;
  final VoidCallback onExit;
  final void Function(Duration, bool) onSeekPreviewChanged;
  final ValueChanged<Duration> onSeekPreviewEnded;
  final VoidCallback onSeekPreviewCanceled;
  final Future<void> Function(double) onRate;
  final Future<void> Function(VideoEnhancementMode) onEnhancementMode;
  final Future<void> Function() onFit;
  final VoidCallback onEpisodes;
  final ValueChanged<bool> onFullscreen;
  final Future<void> Function() onPreviousEpisode;
  final Future<void> Function() onNextEpisode;
  final Future<void> Function(bool) onAutoAdvance;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;
  final ValueChanged<bool> onControlsHoverChanged;
  final Widget? topRightAction;

  @override
  State<VideoPlayerChrome> createState() => _VideoPlayerChromeState();
}

final class _VideoPlayerChromeState extends State<VideoPlayerChrome> {
  final _pressed = <int>{};
  bool _hovering = false;

  void _hover(bool value) {
    _hovering = value;
    widget.onControlsHoverChanged(value || _pressed.isNotEmpty);
  }

  void _release(PointerEvent event) {
    if (!mounted) return;
    _pressed.remove(event.pointer);
    _hover(_hovering);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final pointer = videoPlayerUsesPointerControls(context);
    final canSeek = snapshot.duration.inMilliseconds > 0;
    return IgnorePointer(
      ignoring: !snapshot.controlsVisible,
      child: ExcludeFocus(
        excluding: !snapshot.controlsVisible,
        child: Listener(
          // Moving a mouse above the track for fine scrubbing leaves the
          // toolbar. Pin the controls until the original pointer is released.
          onPointerDown: (event) {
            _pressed.add(event.pointer);
            widget.onControlsHoverChanged(true);
          },
          onPointerUp: _release,
          onPointerCancel: _release,
          child: AnimatedOpacity(
            key: const Key('video-player-controls'),
            opacity: snapshot.controlsVisible ? 1 : 0,
            duration: widget.reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 160),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Align(
                  alignment: Alignment.topCenter,
                  child: MouseRegion(
                    onEnter: (_) => _hover(true),
                    onExit: (_) => _hover(false),
                    child: Container(
                      key: const Key('video-player-top-band'),
                      padding: EdgeInsets.fromLTRB(
                        pointer ? 16 : 6,
                        pointer ? 12 : 6,
                        pointer ? 16 : 6,
                        24,
                      ),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0xD9000000),
                            Color(0x80000000),
                            Colors.transparent,
                          ],
                          stops: [0, .5, 1],
                        ),
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: Row(
                          children: [
                            videoPlayerControl(
                              'video-player-back',
                              '返回',
                              Icons.arrow_back_rounded,
                              widget.onExit,
                              size: 24,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    snapshot.title,
                                    key: const Key('video-player-title'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: pointer ? 19 : 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Icon(
                                        snapshot.playing
                                            ? Icons.graphic_eq_rounded
                                            : Icons.pause_rounded,
                                        size: 15,
                                        color: snapshot.playing
                                            ? const Color(0xFFFF464D)
                                            : Colors.white70,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          _episodeLabel(snapshot),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Color(0xFFD0D0D0),
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            ?widget.topRightAction,
                            if (pointer &&
                                MediaQuery.sizeOf(context).width >= 640)
                              videoPlayerControl(
                                'video-player-shortcuts',
                                '鼠标与快捷键 (Shift + /)',
                                Icons.keyboard_outlined,
                                () {
                                  widget.onInteractionStart();
                                  unawaited(
                                    showVideoPlayerInputGuide(
                                      context,
                                    ).whenComplete(widget.onInteractionEnd),
                                  );
                                },
                                size: 24,
                              ),
                            videoPlayerControl(
                              'video-player-details',
                              '视频详情',
                              Icons.info_outline_rounded,
                              () => _showDetails(context),
                              size: 23,
                            ),
                            if (!pointer)
                              videoPlayerControl(
                                'video-player-settings',
                                '播放设置',
                                Icons.settings_outlined,
                                () => _showSettings(context),
                                size: 24,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (!pointer &&
                    widget.seekPreviewPosition == null &&
                    !snapshot.completed)
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        videoPlayerControl(
                          'video-player-rewind',
                          '后退 10 秒',
                          Icons.replay_10_rounded,
                          canSeek
                              ? () => unawaited(
                                  widget.controller.skip(
                                    const Duration(seconds: -10),
                                  ),
                                )
                              : null,
                          size: 30,
                          circular: true,
                        ),
                        SizedBox(
                          width: MediaQuery.sizeOf(context).width < 400
                              ? 20
                              : 36,
                        ),
                        MotionIconButtonSurface(
                          child: IconButton(
                            key: const Key('video-player-play-pause'),
                            tooltip: snapshot.playing ? '暂停' : '播放',
                            onPressed: () =>
                                unawaited(widget.controller.playOrPause()),
                            style: IconButton.styleFrom(
                              foregroundColor: Colors.white,
                              backgroundColor: const Color(0x99000000),
                              side: const BorderSide(color: Color(0x33FFFFFF)),
                              fixedSize: const Size.square(64),
                            ),
                            icon: Icon(
                              snapshot.playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 44,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: MediaQuery.sizeOf(context).width < 400
                              ? 20
                              : 36,
                        ),
                        videoPlayerControl(
                          'video-player-forward',
                          '前进 10 秒',
                          Icons.forward_10_rounded,
                          canSeek
                              ? () => unawaited(
                                  widget.controller.skip(
                                    const Duration(seconds: 10),
                                  ),
                                )
                              : null,
                          size: 30,
                          circular: true,
                        ),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: MouseRegion(
                    onEnter: (_) => _hover(true),
                    onExit: (_) => _hover(false),
                    child: VideoPlayerTransport(
                      controller: widget.controller,
                      snapshot: snapshot,
                      position: widget.seekPreviewPosition ?? snapshot.position,
                      onPreview: widget.onSeekPreviewChanged,
                      onCommit: widget.onSeekPreviewEnded,
                      onCancel: widget.onSeekPreviewCanceled,
                      onInteractionStart: widget.onInteractionStart,
                      onInteractionEnd: widget.onInteractionEnd,
                      onEpisodes: widget.onEpisodes,
                      onRate: _showRatePicker,
                      onSettings: () => _showSettings(context),
                      onFullscreen: () =>
                          widget.onFullscreen(!snapshot.fullscreenRequested),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showRatePicker() async {
    widget.onInteractionStart();
    try {
      final rate = await showVideoPlayerRatePicker(
        context,
        widget.snapshot.rate,
      );
      if (mounted && rate != null && widget.snapshot.rate != rate) {
        await widget.onRate(rate);
      }
    } finally {
      if (mounted) widget.onInteractionEnd();
    }
  }

  void _showDetails(BuildContext context) {
    widget.onInteractionStart();
    showVideoDetailsSheet(
      context,
      controller: widget.controller,
      activeEpisode: widget.activeEpisode,
    ).whenComplete(widget.onInteractionEnd);
  }

  void _showSettings(BuildContext context) {
    widget.onInteractionStart();
    showVideoPlayerSettingsSheet(
      context: context,
      controller: widget.controller,
      onRate: widget.onRate,
      onEnhancementMode: widget.onEnhancementMode,
      onFit: widget.onFit,
      onPreviousEpisode: widget.onPreviousEpisode,
      onNextEpisode: widget.onNextEpisode,
      onAutoAdvance: widget.onAutoAdvance,
    ).whenComplete(widget.onInteractionEnd);
  }
}

String _episodeLabel(VideoPlayerSnapshot snapshot) {
  for (final group in snapshot.groups) {
    if (group.id != snapshot.activeGroupId) continue;
    for (final episode in group.episodes) {
      if (episode.id == snapshot.activeEpisodeId) {
        return '${group.title} · ${episode.title}';
      }
    }
  }
  return '选集';
}
