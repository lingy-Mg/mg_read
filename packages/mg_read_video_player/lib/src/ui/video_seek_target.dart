/// Shared drag sensitivity for the video surface. The timeline stays absolute.
library;

/// A full swipe covers at most the whole clip and ten minutes on long videos.
Duration videoDragTarget({
  required Duration base,
  required Duration duration,
  required double distance,
  required double width,
}) {
  if (width <= 0 || duration <= Duration.zero) return base;
  final length = duration.inMilliseconds;
  final span = (length * .12).clamp(60000, 600000).clamp(0, length);
  final delta = (span * distance / width).round();
  return Duration(milliseconds: (base.inMilliseconds + delta).clamp(0, length));
}
