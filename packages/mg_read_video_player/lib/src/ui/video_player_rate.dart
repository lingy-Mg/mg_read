/// Shared playback speeds for the settings sheet and the transport shortcut.
/// The quick picker returns a single choice to the current player session.
library;

// Package-private UI helpers.
// ignore_for_file: public_member_api_docs

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'video_player_compact_panel.dart';
import 'video_player_modal.dart';
import 'video_player_visuals.dart';

const videoPlayerRates = <double>[.5, .75, 1, 1.25, 1.5, 2, 2.5, 3];

String _rateNumber(double rate) =>
    rate.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

String videoPlayerRateLabel(double rate) => '${_rateNumber(rate)}×';

Future<double?> showVideoPlayerRatePicker(BuildContext context, double rate) =>
    showVideoPlayerModal<double>(
      context: context,
      maxWidth: 360,
      builder: (context) => VideoPlayerCompactPanel(
        title: '播放速度',
        closeKey: const Key('video-player-rate-close'),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: VideoPlayerRateChoices(
            rate: rate,
            focusCurrentRate: true,
            onSelected: (value) => Navigator.pop(context, value),
          ),
        ),
      ),
    );

final class VideoPlayerRateChoices extends StatelessWidget {
  const VideoPlayerRateChoices({
    required this.rate,
    required this.onSelected,
    this.focusCurrentRate = false,
    super.key,
  });

  final double rate;
  final bool focusCurrentRate;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) {
    final pointer = videoPlayerUsesPointerControls(context);
    final labelSize = pointer ? 13.0 : 14.0;
    final fontSize = MediaQuery.textScalerOf(context).scale(labelSize);
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 6.0;
        final columns = ((constraints.maxWidth + spacing) / (fontSize * 3 + 24))
            .floor()
            .clamp(1, 4);
        final width =
            (constraints.maxWidth - (columns - 1) * spacing) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: pointer ? 6 : 0,
          children: [
            for (final option in videoPlayerRates)
              SizedBox(
                width: width,
                child: MotionChoiceChip(
                  autofocus: pointer && focusCurrentRate && option == rate,
                  key: Key(
                    'video-player-rate-${_rateNumber(option).replaceAll('.', '-')}',
                  ),
                  chipAnimationStyle: motionChipAnimationStyle(context),
                  label: SizedBox(
                    width: width,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Text(
                        videoPlayerRateLabel(option),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  selected: rate == option,
                  showCheckmark: false,
                  selectedColor: videoPlayerAccent.withValues(alpha: .18),
                  backgroundColor: const Color(0x0AFFFFFF),
                  side: BorderSide(
                    color: rate == option
                        ? videoPlayerAccent.withValues(alpha: .65)
                        : const Color(0x14FFFFFF),
                    width: .5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                  visualDensity: pointer
                      ? VisualDensity.compact
                      : VisualDensity.standard,
                  materialTapTargetSize: pointer
                      ? MaterialTapTargetSize.shrinkWrap
                      : MaterialTapTargetSize.padded,
                  padding: EdgeInsets.zero,
                  labelPadding: EdgeInsets.zero,
                  labelStyle: TextStyle(
                    color: rate == option ? Colors.white : videoPlayerSecondary,
                    fontSize: labelSize,
                    fontWeight: rate == option
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                  onSelected: (_) => onSelected(option),
                ),
              ),
          ],
        );
      },
    );
  }
}
