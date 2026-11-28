/// Comic fling limits and scroll position correction during layout.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMaxFlingVelocity;
import 'package:flutter/widgets.dart';

class ComicScrollPhysics extends ScrollPhysics {
  const ComicScrollPhysics({super.parent});

  @override
  double get maxFlingVelocity =>
      math.max(super.maxFlingVelocity, 2 * kMaxFlingVelocity);

  @override
  ComicScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      ComicScrollPhysics(parent: buildParent(ancestor));
}

class ComicScrollController extends ScrollController {
  ComicScrollController({required this.takeLayoutOffset});

  final double? Function() takeLayoutOffset;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _ComicScrollPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    takeLayoutOffset: takeLayoutOffset,
  );
}

class _ComicScrollPosition extends ScrollPositionWithSingleContext {
  _ComicScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
    required this.takeLayoutOffset,
  });

  final double? Function() takeLayoutOffset;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final offset = takeLayoutOffset();
    if (offset != null) {
      final target = offset.clamp(minScrollExtent, maxScrollExtent);
      if (target != pixels) {
        // Individual page heights can change while the total extent stays the
        // same. Correct during layout and let the current gesture continue.
        correctBy(target - pixels);
        return false;
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}
