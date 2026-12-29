/// TV traversal scrolls the newly focused control into view after layout.
/// Superseded focus requests never scroll a stale or detached render object.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../motion/app_motion.dart';

/// A pointer can scroll a focused card out of any enclosing viewport without
/// moving keyboard focus. Reveal it before acting, without selecting a new tab.
bool revealClippedTvFocus(FocusNode node, {bool fullyHiddenOnly = false}) {
  final context = node.context;
  if (context == null || !context.mounted || !node.hasFocus) return false;
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return false;
  var viewport = RenderAbstractViewport.maybeOf(box);
  while (viewport != null) {
    final bounds = MatrixUtils.transformRect(box.getTransformTo(viewport), box.paintBounds);
    final visible = viewport.paintBounds.intersect(bounds);
    // A kept-alive lazy item has a zero paint transform until visible again.
    if (!bounds.isFinite ||
        visible.isEmpty ||
        (!fullyHiddenOnly && (visible.width < bounds.width - 1 || visible.height < bounds.height - 1))) {
      Scrollable.ensureVisible(context, alignment: .5);
      return true;
    }
    viewport = RenderAbstractViewport.maybeOf(viewport.parent);
  }
  return false;
}

void requestTvFocus(
  FocusNode node, {
  ScrollPositionAlignmentPolicy? alignmentPolicy,
  double? alignment,
  Duration? duration,
  Curve? curve,
  bool navigationTab = false,
}) {
  if (node.context == null || !node.context!.mounted) return;
  node.requestFocus();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final target = node.context;
    if (target == null || !target.mounted || !node.hasFocus) return;
    final box = target.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    if (navigationTab && _revealTab(target, box)) return;
    Scrollable.ensureVisible(
      target,
      alignmentPolicy: alignmentPolicy ?? ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      alignment: alignment ?? 1,
      duration: AppMotion.effectiveDuration(target, AppMotion.contentChange),
      curve: Curves.easeOutCubic,
    );
  });
  WidgetsBinding.instance.ensureVisualUpdate();
}

/// The top row uses real, variably sized tabs. When the following tab is
/// clipped, reveal it and one more without moving focus or selecting either.
/// This also runs on the incoming route after a navigation handoff.
bool _revealTab(BuildContext context, RenderBox box) {
  final position = Scrollable.maybeOf(context, axis: Axis.horizontal)?.position;
  final viewport = RenderAbstractViewport.maybeOf(box);
  if (position == null || !position.hasContentDimensions || viewport == null) return false;
  RenderObject tab = box;
  while (tab.parent is RenderBox && tab.parent is! RenderFlex && tab.parent != viewport) {
    tab = tab.parent!;
  }
  final row = tab.parent;
  if (row is! RenderFlex || row.direction != Axis.horizontal || tab is! RenderBox) return false;

  final start = viewport.getOffsetToReveal(tab, 0).offset;
  final next = row.childAfter(tab);
  final current = position.pixels;
  double endOffset(RenderBox item) => viewport.getOffsetToReveal(item, 1).offset;
  // Keep the row still until the last fully visible tab is reached. A
  // backwards move to a hidden tab only needs to reveal its leading edge.
  double target = start;
  if (start >= current - .5) {
    if (endOffset(next ?? tab) <= current + .5) return true;
    final last = next == null ? tab : row.childAfter(next) ?? next;
    // When three labels cannot fit together, keep the active one visible.
    final needed = endOffset(last);
    if (needed < start) target = needed;
  }
  target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
  if ((current - target).abs() <= .5) return true;
  final duration = AppMotion.effectiveDuration(context, AppMotion.short);
  if (duration == Duration.zero) {
    position.jumpTo(target);
  } else {
    position.animateTo(target, duration: duration, curve: AppMotion.navigationCurve);
  }
  return true;
}
