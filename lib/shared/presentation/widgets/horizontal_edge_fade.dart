/// Fades the trailing edge of a horizontally scrollable row. The inset keeps
/// the final item fully visible when the row reaches its end.
library;

import 'package:flutter/material.dart';

class HorizontalEdgeFade extends StatelessWidget {
  const HorizontalEdgeFade({required this.child, super.key});
  final Widget child;
  static const double inset = 16;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (rect) => LinearGradient(
      begin: AlignmentDirectional.centerStart,
      end: AlignmentDirectional.centerEnd,
      colors: const [Colors.white, Colors.white, Colors.transparent],
      stops: [0, rect.width <= inset ? 0 : 1 - inset / rect.width, 1],
    ).createShader(rect, textDirection: Directionality.of(context)),
    child: child,
  );
}
