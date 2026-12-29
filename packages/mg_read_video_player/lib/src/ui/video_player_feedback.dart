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
    super.key,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Key? detailKey;
  final double? progress;

  @override
  Widget build(BuildContext context) => VideoPlayerTransientFeedbackPanel(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 96, maxWidth: 156),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: videoPlayerForeground),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: videoPlayerForeground,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          if (detail case final text?) ...[
            const SizedBox(height: 3),
            Text(
              text,
              key: detailKey,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFE0E0E0),
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
          if (progress case final value?) ...[
            const SizedBox(height: 6),
            MotionLinearProgressIndicator(
              minHeight: 3,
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
