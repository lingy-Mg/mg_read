/// 书架快捷操作的双色图标。书本按 40×40 画布绘制，叠加的操作符号随主题保持对比度。
part of 'library_home_top_bar.dart';

class _ShelfToolIcon extends StatelessWidget {
  const _ShelfToolIcon({required this.tool, required this.ink});

  final _ShelfTool tool;
  final Color ink;

  @override
  Widget build(BuildContext context) {
    final symbol = switch (tool) {
      _ShelfTool.importLocal => Icons.add_rounded,
      _ShelfTool.refresh => Icons.refresh_rounded,
      _ShelfTool.history => Icons.access_time_rounded,
    };
    final paper = AppThemeTokens.of(context).surface;
    return SizedBox.square(
      dimension: 40,
      child: CustomPaint(
        painter: _ShelfArtwork(tool, ink, paper),
        child: Align(
          alignment: Alignment.bottomRight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: ink,
              border: Border.all(color: paper, width: 1.5),
            ),
            child: SizedBox.square(dimension: 21, child: Icon(symbol, size: 15, color: paper)),
          ),
        ),
      ),
    );
  }
}

class _ShelfArtwork extends CustomPainter {
  const _ShelfArtwork(this.tool, this.ink, this.paper);

  final _ShelfTool tool;
  final Color ink;
  final Color paper;

  @override
  void paint(Canvas canvas, Size size) {
    final solid = Paint()..color = ink;
    final tint = Paint()..color = Color.lerp(paper, ink, .42)!;
    final line = Paint()
      ..color = ink
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    void rect(double x, double y, double w, double h, double radius, Paint paint) =>
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(radius)), paint);

    switch (tool) {
      case _ShelfTool.importLocal:
        canvas.save();
        canvas.translate(3, 5);
        canvas.rotate(-.13);
        rect(0, 0, 25, 31, 4, solid);
        rect(2, 25, 23, 4, 2, Paint()..color = paper);
        rect(5, 0, 20, 23, 2, tint);
        canvas.drawPath(
          Path()
            ..moveTo(15, 0)
            ..relativeLineTo(0, 11)
            ..relativeLineTo(3, -2)
            ..relativeLineTo(3, 2)
            ..lineTo(21, 0)
            ..close(),
          solid,
        );
        canvas.restore();
      case _ShelfTool.refresh:
        rect(2, 8, 7, 24, 1.5, tint);
        rect(11, 3, 8, 29, 1.5, solid);
        rect(3, 12, 5, 2, .5, solid);
        rect(12, 7, 6, 2, .5, tint);
        rect(12, 26, 6, 2, .5, tint);
        canvas.save();
        canvas.translate(20, 9);
        canvas.rotate(-.28);
        rect(0, 0, 8, 23, 1.5, tint);
        rect(1, 4, 6, 2, .5, solid);
        canvas.restore();
        rect(0, 33, 32, 2, 1, solid);
      case _ShelfTool.history:
        for (final side in [-1, 1]) {
          canvas.save();
          canvas.translate(18, 0);
          canvas.scale(side.toDouble(), 1);
          final page = Path()
            ..moveTo(0, 9)
            ..quadraticBezierTo(6, 4, 15, 5)
            ..lineTo(15, 26)
            ..quadraticBezierTo(6, 25, 0, 30)
            ..close();
          canvas.translate(2, 4);
          canvas.drawPath(page, solid);
          canvas.translate(-2, -4);
          canvas.drawPath(page, tint);
          canvas.drawLine(const Offset(0, 10), const Offset(0, 31), line);
          for (final y in [13.0, 17.0]) {
            canvas.drawPath(
              Path()
                ..moveTo(4, y)
                ..quadraticBezierTo(7, y - 2, 11, y - 2),
              line,
            );
          }
          canvas.restore();
        }
    }
  }

  @override
  bool shouldRepaint(_ShelfArtwork oldDelegate) => tool != oldDelegate.tool || ink != oldDelegate.ink || paper != oldDelegate.paper;
}
