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

class VideoPlayerTransport extends StatelessWidget {
  const VideoPlayerTransport({
    required this.controller,
    required this.snapshot,
    required this.position,
    required this.onPreview,
    required this.onCommit,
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
  final ValueChanged<Duration> onPreview, onCommit;
  final VoidCallback onInteractionStart, onInteractionEnd;
  final VoidCallback onEpisodes, onRate, onSettings, onFullscreen;

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    final canSeek = snapshot.duration.inMilliseconds > 0;
    final max = canSeek ? snapshot.duration.inMilliseconds.toDouble() : 1.0;
    final value = canSeek
        ? position.inMilliseconds.clamp(0, max.toInt()).toDouble()
        : 0.0;
    return Container(
      key: const Key('video-player-bottom-band'),
      padding: const EdgeInsets.fromLTRB(12, 28, 12, 4),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Color(0xD9000000)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textSize = MediaQuery.textScalerOf(context).scale(14);
            final roomy =
                pointer &&
                constraints.maxWidth >= 464 + textSize * 12 &&
                textSize <= 22;
            // Keep a full-size speed target above the five compact desktop
            // controls when the row is too narrow to fit the current rate.
            final rateAbove =
                pointer && constraints.maxWidth < 258 + textSize * 4;
            final rateLabel = videoPlayerRateLabel(snapshot.rate);
            final rateButton = Tooltip(
              message: '播放速度',
              child: TextButton(
                key: const Key('video-player-rate-quick'),
                onPressed: onRate,
                style: TextButton.styleFrom(
                  foregroundColor: videoPlayerForeground,
                  minimumSize: const Size(48, 44),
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
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            );
            final time = Text(
              '${videoPlayerTime(position)} / ${canSeek ? videoPlayerTime(snapshot.duration) : '--:--'}',
              key: const Key('video-player-time'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: videoPlayerAccent,
                    secondaryActiveTrackColor: Colors.white54,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: videoPlayerAccent,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                    trackShape: const RectangularSliderTrackShape(),
                  ),
                  child: SizedBox(
                    height: 28,
                    child: MotionSlider(
                      key: const Key('video-player-slider'),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      value: value,
                      max: max,
                      semanticFormatterCallback: (v) =>
                          videoPlayerTime(Duration(milliseconds: v.round())),
                      secondaryTrackValue: canSeek
                          ? snapshot.bufferedPosition.inMilliseconds
                                .clamp(value.toInt(), max.toInt())
                                .toDouble()
                          : null,
                      onChangeStart: (_) => onInteractionStart(),
                      onChanged: canSeek
                          ? (v) => onPreview(Duration(milliseconds: v.round()))
                          : null,
                      onChangeEnd: (v) {
                        onCommit(Duration(milliseconds: v.round()));
                        onInteractionEnd();
                      },
                    ),
                  ),
                ),
                if (!roomy)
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
                      if (roomy)
                        videoPlayerControl(
                          'video-player-next',
                          '下一集 (N)',
                          Icons.skip_next_rounded,
                          snapshot.hasNextEpisode
                              ? () => unawaited(controller.playNextEpisode())
                              : null,
                        ),
                    ],
                    videoPlayerControl(
                      'video-player-mute',
                      snapshot.volume == 0 ? '取消静音 (M)' : '静音 (M)',
                      snapshot.volume == 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      () => unawaited(controller.toggleMute()),
                    ),
                    if (roomy) ...[
                      SizedBox(
                        width: 76,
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
                      const SizedBox(width: 12),
                      Expanded(child: time),
                    ] else
                      const Spacer(),
                    if (!rateAbove) rateButton,
                    if (roomy)
                      videoPlayerControl(
                        'video-player-fit-quick',
                        '画面比例',
                        Icons.aspect_ratio_rounded,
                        () => unawaited(controller.cycleFitMode()),
                      ),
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
                      snapshot.fullscreenRequested ? '退出全屏 (F)' : '进入全屏 (F)',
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
  double size = 28,
}) => Builder(
  builder: (context) => MotionIconButtonSurface(
    child: IconButton(
      key: Key(key),
      tooltip: label,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white30,
        minimumSize: const Size.square(44),
        padding: const EdgeInsets.all(8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        hoverColor: motionDisabled(context)
            ? Colors.transparent
            : Colors.white12,
        focusColor: motionDisabled(context)
            ? Colors.transparent
            : Colors.white24,
      ),
      icon: Icon(icon, size: size),
    ),
  ),
);
