/// Legible, compact feedback shared by touch, pointer and timeline gestures.
library;

// Internal presentation shared by the player layers.
// ignore_for_file: public_member_api_docs

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'video_player_visuals.dart';

final class VideoPlayerFeedback extends StatelessWidget {
  const VideoPlayerFeedback({
    required this.icon,
    required this.title,
    this.detail,
    this.detailKey,
    this.progress,
    this.delta,
    this.tvMode = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Key? detailKey;
  final double? progress;
  final Duration? delta;
  final bool tvMode;

  @override
  Widget build(BuildContext context) {
    final large = tvMode && MediaQuery.sizeOf(context).width >= 960;
    final time = delta;
    return VideoPlayerTransientFeedbackPanel(
      padding: EdgeInsets.symmetric(
        horizontal: large ? 22 : 12,
        vertical: large ? 14 : 9,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: large ? 196 : 96,
          maxWidth: large
              ? 262
              : tvMode
              ? 210
              : 156,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: large ? 30 : 20, color: videoPlayerForeground),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: videoPlayerForeground,
                      fontWeight: detail == null
                          ? videoPlayerMedium
                          : videoPlayerRegular,
                      fontSize: large
                          ? 20
                          : tvMode
                          ? 17
                          : 14,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (time != null && time.inSeconds != 0) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${time.isNegative ? '−' : '+'}${videoPlayerTime(time.abs())}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white70,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (detail case final text?) ...[
              const SizedBox(height: 3),
              Text(
                text,
                key: detailKey,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: time != null || tvMode
                      ? videoPlayerMedium
                      : videoPlayerRegular,
                  fontSize: large
                      ? 25
                      : tvMode
                      ? 18
                      : time != null
                      ? 16
                      : 13,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
            if (progress case final value?) ...[
              const SizedBox(height: 6),
              MotionLinearProgressIndicator(
                minHeight: large ? 5 : 3,
                value: value.clamp(0, 1),
                backgroundColor: const Color(0x44FFFFFF),
                color: videoPlayerAccent,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
