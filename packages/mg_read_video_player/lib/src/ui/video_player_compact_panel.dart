/// Compact shell for non-TV settings and playback information only.
/// Keeps a fixed small header above scrollable content, preserves text scaling
/// and touch targets, and leaves the shared episode/TV modal geometry unchanged.
library;

// Internal presentation, not exported from the package.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'video_player_visuals.dart';

class VideoPlayerCompactPanel extends StatelessWidget {
  const VideoPlayerCompactPanel({
    required this.title,
    required this.closeKey,
    required this.child,
    super.key,
  });

  final String title;
  final Key closeKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    return Container(
      constraints: BoxConstraints(
        maxHeight: math.min(560, MediaQuery.sizeOf(context).height * .82),
      ),
      decoration: BoxDecoration(
        color: videoPlayerPanel,
        borderRadius: BorderRadius.circular(12),
        border: pointer ? Border.all(color: videoPlayerGlassBorder) : null,
      ),
      child: MotionMaterial(
        type: MaterialType.transparency,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!pointer && !motionDisabled(context))
                Center(
                  child: Container(
                    width: 28,
                    height: 3,
                    margin: const EdgeInsets.only(top: 8),
                    decoration: BoxDecoration(
                      color: Colors.white30,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: videoPlayerForeground,
                          fontSize: pointer ? 15 : 16,
                          fontWeight: videoPlayerMedium,
                        ),
                      ),
                    ),
                    MotionIconButtonSurface(
                      child: IconButton(
                        key: closeKey,
                        tooltip: '关闭$title',
                        onPressed: () {
                          if (ModalRoute.of(context)?.isCurrent == true) {
                            Navigator.pop(context);
                          }
                        },
                        style: IconButton.styleFrom(
                          foregroundColor: videoPlayerSecondary,
                          minimumSize: Size.square(pointer ? 32 : 44),
                          tapTargetSize: pointer
                              ? MaterialTapTargetSize.shrinkWrap
                              : MaterialTapTargetSize.padded,
                          padding: const EdgeInsets.all(6),
                        ),
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keep short captions readable when a two-column guide or details row would
/// leave one character on a line at the user's text scale.
class VideoPlayerInfoRow extends StatelessWidget {
  const VideoPlayerInfoRow({
    required this.label,
    required this.value,
    required this.fontSize,
    required this.labelEm,
    super.key,
  });

  final Widget label;
  final Widget value;
  final double fontSize;
  final double labelEm;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final em = MediaQuery.textScalerOf(context).scale(fontSize);
      final labelWidth = em * labelEm;
      if (constraints.maxWidth < labelWidth + 12 + em * 10) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [label, value],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          SizedBox(width: labelWidth, child: label),
          Expanded(child: value),
        ],
      );
    },
  );
}
