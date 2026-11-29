/// Comic fling limits, image decode timing, and layout offset correction.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMaxFlingVelocity;
import 'package:flutter/widgets.dart';

import 'comic_image_tile.dart' show ComicProgressiveImageTile;

class ComicScrollPhysics extends ScrollPhysics {
  const ComicScrollPhysics({super.parent});

  @override
  double get maxFlingVelocity =>
      math.max(super.maxFlingVelocity, 2 * kMaxFlingVelocity);

  @override
  bool recommendDeferredLoading(
    double velocity,
    ScrollMetrics metrics,
    BuildContext context,
  ) {
    if (!super.recommendDeferredLoading(velocity, metrics, context)) {
      return false;
    }
    // Flutter's image provider checks again each frame. Let a comic page
    // resolve as soon as it overlaps the viewport, even mid-fling.
    final tile = context
        .findAncestorWidgetOfExactType<ComicProgressiveImageTile>();
    return !(tile?.overlapsViewport(metrics) ?? false);
  }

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
