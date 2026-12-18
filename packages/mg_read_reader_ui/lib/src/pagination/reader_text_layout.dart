import 'package:flutter/widgets.dart';

/// Body measurements use the same inline boxes as ReaderBodyText. All sizes
/// here are in logical pixels after text scaling, including the comment box.
class ReaderTextLayout {
  const ReaderTextLayout({
    required this.width,
    required this.style,
    required this.direction,
    required this.scaler,
  });

  final double width;
  final TextStyle style;
  final TextDirection direction;
  final TextScaler scaler;

  static double indentWidth(TextStyle style, TextScaler scaler, int count) =>
      count * (scaler.scale(style.fontSize ?? 14) + (style.letterSpacing ?? 0));

  static const _placeholder = WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: SizedBox.shrink(),
  );

  /// The caller owns the painter. Use natural advances when detecting sparse
  /// lines. Horizontal justification doesn't affect the wrapping or height.
  TextPainter layout(
    String text, {
    int firstLineIndent = 0,
    double trailingWidth = 0,
    double trailingHeight = 0,
  }) {
    final indent = text.isEmpty
        ? 0.0
        : indentWidth(style, scaler, firstLineIndent);
    final trailing = trailingWidth > 0 && trailingHeight > 0;
    final painter = TextPainter(
      text: TextSpan(
        style: style,
        children: [
          if (indent > 0) _placeholder,
          TextSpan(text: text),
          if (trailing) _placeholder,
        ],
      ),
      textDirection: direction,
      textScaler: scaler,
      locale: style.locale,
    );
    if (indent > 0 || trailing) {
      painter.setPlaceholderDimensions([
        if (indent > 0)
          PlaceholderDimensions(
            size: Size(indent.clamp(0, width), 0),
            alignment: PlaceholderAlignment.middle,
          ),
        if (trailing)
          PlaceholderDimensions(
            size: Size(trailingWidth.clamp(0, width), trailingHeight),
            alignment: PlaceholderAlignment.middle,
          ),
      ]);
    }
    return painter..layout(minWidth: width, maxWidth: width);
  }

  double height(
    String text, {
    int firstLineIndent = 0,
    double trailingWidth = 0,
    double trailingHeight = 0,
  }) {
    final painter = layout(
      text,
      firstLineIndent: firstLineIndent,
      trailingWidth: trailingWidth,
      trailingHeight: trailingHeight,
    );
    final height = painter.height;
    painter.dispose();
    return height;
  }
}
