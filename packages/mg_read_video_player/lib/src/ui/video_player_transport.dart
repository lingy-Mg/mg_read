/// Adaptive video transport: pointer controls share a bottom row; touch controls
/// keep large central playback targets. Emits existing controller commands only.
/// Seek drags preview locally and commit once on release; volume is backend volume.
library;

// Internal composition, not exported from the package.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../api/controller.dart';
import '../api/models.dart';
import 'video_player_rate.dart';
import 'video_player_visuals.dart';
import 'video_player_timeline.dart';

class VideoPlayerTransport extends StatelessWidget {
  const VideoPlayerTransport({
    required this.controller,
    required this.snapshot,
    required this.position,
    required this.onPreview,
    required this.onCommit,
    required this.onCancel,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    required this.onEpisodes,
    required this.onRate,
    required this.onSettings,
    required this.onFullscreen,
    super.key,
  });

  final VideoPlayerController controller;
  final VideoPlayerSnapshot snapshot;
  final Duration position;
  final void Function(Duration, bool) onPreview;
  final ValueChanged<Duration> onCommit;
  final VoidCallback onCancel;
  final VoidCallback onInteractionStart, onInteractionEnd;
  final VoidCallback onEpisodes, onRate, onSettings, onFullscreen;

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    return Container(
      key: const Key('video-player-bottom-band'),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0x99000000), Color(0xCC000000)],
          stops: [0, .36, 1],
        ),
      ),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textSize = MediaQuery.textScalerOf(context).scale(14);
            final width = constraints.maxWidth;
            final roomy =
                pointer && width >= 500 + textSize * 12 && textSize <= 22;
            final wide = width >= 730 + textSize * 11 && textSize <= 22;
            final separateTime = pointer
                ? !roomy
                : width <
                      194 + textSize * (snapshot.duration.inHours > 0 ? 12 : 8);
            final rateAbove = (pointer
                ? width < 270 + textSize * 4
                : width < 168 + textSize * 4);
            final showNext =
                roomy ||
                (!pointer &&
                    snapshot.hasNextEpisode &&
                    width >= 295 + textSize * 12 &&
                    textSize <= 22);
            final labelEpisodes =
                width >= (pointer ? 780 : 370) && textSize <= 19;
            final rateLabel = videoPlayerRateLabel(snapshot.rate);
            final rateButton = Tooltip(
              message: '播放速度',
              child: TextButton(
                key: const Key('video-player-rate-quick'),
                onPressed: onRate,
                style: TextButton.styleFrom(
                  foregroundColor: videoPlayerForeground,
                  minimumSize: const Size(50, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                child: Text(
                  rateLabel,
                  semanticsLabel: '播放速度 $rateLabel',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: videoPlayerMedium,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            );
            final time = _TimeReadout(
              position: position,
              duration: snapshot.duration,
            );
            final next = videoPlayerControl(
              'video-player-next',
              pointer ? '下一集 (N)' : '下一集',
              Icons.skip_next_rounded,
              snapshot.hasNextEpisode
                  ? () => unawaited(controller.playNextEpisode())
                  : null,
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                VideoPlayerTimeline(
                  position: position,
                  duration: snapshot.duration,
                  buffered: snapshot.bufferedPosition,
                  onPreview: onPreview,
                  onCommit: onCommit,
                  onCancel: onCancel,
                  onInteractionStart: onInteractionStart,
                  onInteractionEnd: onInteractionEnd,
                ),
                if (separateTime)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        Expanded(child: time),
                        if (rateAbove) rateButton,
                      ],
                    ),
                  ),
                Row(
                  children: [
                    if (pointer) ...[
                      videoPlayerControl(
                        'video-player-play-pause',
                        snapshot.playing ? '暂停 (K)' : '播放 (K)',
                        snapshot.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        () => unawaited(controller.playOrPause()),
                      ),
                      if (wide && snapshot.hasPreviousEpisode)
                        videoPlayerControl(
                          'video-player-previous',
                          '上一集 (P)',
                          Icons.skip_previous_rounded,
                          () => unawaited(controller.playPreviousEpisode()),
                        ),
                      if (showNext) next,
                    ],
                    videoPlayerControl(
                      'video-player-mute',
                      (snapshot.volume == 0 ? '取消静音' : '静音') +
                          (pointer ? ' (M)' : ''),
                      snapshot.volume == 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      () => unawaited(controller.toggleMute()),
                    ),
                    if (roomy) ...[
                      SizedBox(
                        width: wide ? 108 : 76,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            activeTrackColor: Colors.white,
                            thumbColor: Colors.white,
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 10,
                            ),
                          ),
                          child: MotionSlider(
                            key: const Key('video-player-volume'),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            value: snapshot.volume.clamp(0, 100),
                            max: 100,
                            semanticFormatterCallback: (v) =>
                                '音量 ${v.round()}%',
                            onChangeStart: (_) => onInteractionStart(),
                            onChangeEnd: (_) => onInteractionEnd(),
                            onChanged: (v) =>
                                unawaited(controller.setVolume(v)),
                          ),
                        ),
                      ),
                      if (wide)
                        SizedBox(
                          width: 52,
                          child: Text(
                            '${snapshot.volume.round()}%',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      const SizedBox(width: 12),
                    ],
                    if (!separateTime)
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: time,
                        ),
                      )
                    else
                      const Spacer(),
                    if (!pointer && showNext) next,
                    if (!rateAbove) rateButton,
                    if (roomy)
                      videoPlayerControl(
                        'video-player-fit-quick',
                        '画面比例',
                        Icons.aspect_ratio_rounded,
                        () => unawaited(controller.cycleFitMode()),
                      ),
                    if (labelEpisodes)
                      TextButton.icon(
                        key: const Key('video-player-episodes'),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(72, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: onEpisodes,
                        icon: const Icon(Icons.playlist_play_rounded, size: 24),
                        label: const Text(
                          '选集',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: videoPlayerRegular,
                          ),
                        ),
                      )
                    else
                      videoPlayerControl(
                        'video-player-episodes',
                        '选集 / 线路',
                        Icons.playlist_play_rounded,
                        onEpisodes,
                      ),
                    if (pointer)
                      videoPlayerControl(
                        'video-player-settings',
                        '播放设置',
                        Icons.settings_outlined,
                        onSettings,
                      ),
                    videoPlayerControl(
                      'video-player-fullscreen',
                      (snapshot.fullscreenRequested ? '退出全屏' : '进入全屏') +
                          (pointer ? ' (F)' : ''),
                      snapshot.fullscreenRequested
                          ? Icons.fullscreen_exit_rounded
                          : Icons.fullscreen_rounded,
                      onFullscreen,
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Widget videoPlayerControl(
  String key,
  String label,
  IconData icon,
  VoidCallback? onPressed, {
  double size = 26,
  bool circular = false,
}) => Builder(
  builder: (context) => MotionIconButtonSurface(
    child: IconButton(
      key: Key(key),
      tooltip: label,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white30,
        minimumSize: const Size.square(48),
        backgroundColor: circular ? const Color(0x78000000) : null,
        padding: const EdgeInsets.all(8),
        shape: circular
            ? const CircleBorder()
            : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        hoverColor: Colors.white12,
        focusColor: Colors.white24,
      ),
      icon: Icon(icon, size: size),
    ),
  ),
);

class _TimeReadout extends StatefulWidget {
  const _TimeReadout({required this.position, required this.duration});
  final Duration position, duration;
  @override
  State<_TimeReadout> createState() => _TimeReadoutState();
}

class _TimeReadoutState extends State<_TimeReadout> {
  bool _remaining = false;

  @override
  Widget build(BuildContext context) {
    final known = widget.duration.inMilliseconds > 0;
    final end = !known
        ? '--:--'
        : _remaining
        ? '-${videoPlayerTime(widget.duration - widget.position)}'
        : videoPlayerTime(widget.duration);
    return Tooltip(
      message: !known
          ? '时长未知'
          : _remaining
          ? '显示总时长'
          : '显示剩余时间',
      child: InkWell(
        onTap: known ? () => setState(() => _remaining = !_remaining) : null,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 2),
          child: Text(
            '${videoPlayerTime(widget.position)} / $end',
            key: const Key('video-player-time'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
