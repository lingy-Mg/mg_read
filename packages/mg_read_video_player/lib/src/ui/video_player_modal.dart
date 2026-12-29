/// Consistent video modal routes. Desktop and TV use bounded panels; touch
/// uses a bottom sheet. Both retain system text scale, safe areas and scrolling.
/// Routes return choices only; playback and platform resources remain external.
library;

// Internal package presentation.
// ignore_for_file: public_member_api_docs

import 'package:mg_read_motion/mg_read_motion.dart';
import 'package:flutter/material.dart';
import 'video_player_visuals.dart';

Future<T?> showVideoPlayerModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 620,
  bool tvMode = false,
}) {
  Widget content(BuildContext context) => MotionTheme(
    data: videoPlayerTheme(),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(tvMode ? 16 : 12),
      child: builder(context),
    ),
  );
  if (tvMode || videoPlayerUsesPointerControls(context)) {
    return showDialog<T>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      barrierColor: Color(tvMode ? 0xB3000000 : 0x80000000),
      builder: motionOverlayBuilder(
        context,
        (context) => MotionDialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          insetPadding: EdgeInsets.all(tvMode ? 12 : 24),
          constraints: BoxConstraints(
            maxWidth: maxWidth,
            maxHeight: MediaQuery.sizeOf(context).height * .86,
          ),
          child: content(context),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    enableDrag: !motionDisabled(context),
    context: context,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x80000000),
    elevation: 0,
    useSafeArea: true,
    showDragHandle: false,
    isScrollControlled: true,
    constraints: BoxConstraints(maxWidth: maxWidth),
    builder: motionOverlayBuilder(context, content),
  );
}
