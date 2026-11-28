/// Supports very fast comic flings and applies one-shot geometry corrections
/// during layout while preserving drag and ballistic activity.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMaxFlingVelocity;
import 'package:flutter/widgets.dart';

class ComicScrollPhysics extends ScrollPhysics {
  const ComicScrollPhysics({required this.takeCorrection, super.parent});

  final double Function() takeCorrection;

  @override
  double get maxFlingVelocity =>
      math.max(super.maxFlingVelocity, 2 * kMaxFlingVelocity);

  @override
  ComicScrollPhysics applyTo(ScrollPhysics? ancestor) => ComicScrollPhysics(
    takeCorrection: takeCorrection,
    parent: buildParent(ancestor),
  );

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final correction = takeCorrection();
    if (correction != 0) {
      return (newPosition.pixels + correction).clamp(
        newPosition.minScrollExtent,
        newPosition.maxScrollExtent,
      );
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}
