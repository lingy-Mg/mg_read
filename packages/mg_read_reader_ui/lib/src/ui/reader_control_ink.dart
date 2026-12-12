import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

/// Keeps the full input target while drawing feedback on the visible control.
class ReaderControlInk extends StatelessWidget {
  const ReaderControlInk({
    super.key,
    required this.visualHeight,
    this.visualWidth,
    required this.shape,
    required this.onTap,
    required this.background,
    required this.child,
  });

  final double visualHeight;
  final double? visualWidth;
  final ShapeBorder shape;
  final VoidCallback? onTap;
  final Widget background;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        Positioned.fill(
          child: Center(
            child: SizedBox(
              width: visualWidth ?? double.infinity,
              height: visualHeight,
              child: background,
            ),
          ),
        ),
        // Paint the ink over the background, including opaque paper textures.
        MotionMaterial(
          type: MaterialType.transparency,
          child: _ControlInkWell(
            visualHeight: visualHeight,
            visualWidth: visualWidth,
            customBorder: shape,
            hoverDuration: motionDisabled(context) ? Duration.zero : null,
            onTap: onTap,
            child: child,
          ),
        ),
      ],
    );
  }
}

class _ControlInkWell extends InkWell {
  const _ControlInkWell({
    required this.visualHeight,
    required this.visualWidth,
    required super.customBorder,
    required super.hoverDuration,
    required super.onTap,
    required super.child,
  });

  final double visualHeight;
  final double? visualWidth;

  @override
  RectCallback getRectCallback(RenderBox referenceBox) => () {
    final Size size = referenceBox.size;
    final Size visualSize = BoxConstraints.loose(
      size,
    ).constrain(Size(visualWidth ?? size.width, visualHeight));
    return Alignment.center.inscribe(visualSize, Offset.zero & size);
  };
}
