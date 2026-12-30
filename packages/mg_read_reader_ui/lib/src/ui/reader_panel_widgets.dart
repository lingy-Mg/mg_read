/// 小说与漫画共用的目录与空态细节，仅消费阅读器当前配色。
part of 'reader_theme.dart';

/// 保留宽滚动条原有的命中区域，绘制时只显示中间的细滑块。
class ReaderCatalogThumb extends StadiumBorder {
  const ReaderCatalogThumb();

  @override
  void paintInterior(
    Canvas canvas,
    Rect rect,
    Paint paint, {
    TextDirection? textDirection,
  }) {
    final thumb = Rect.fromCenter(
      center: rect.center,
      width: 5,
      height: rect.height,
    );
    super.paintInterior(canvas, thumb, paint, textDirection: textDirection);
  }
}

class ReaderChapterIndex extends StatelessWidget {
  const ReaderChapterIndex({
    required this.number,
    required this.current,
    required this.palette,
    super.key,
  });

  final int number;
  final bool current;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    final accent = Color.lerp(palette.accent, palette.text, .32)!;
    return Container(
      alignment: Alignment.center,
      width: 32,
      height: 28,
      decoration: current
          ? BoxDecoration(color: accent, borderRadius: BorderRadius.circular(9))
          : null,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '$number',
          style: TextStyle(
            color: current ? palette.panel : palette.secondaryText,
            fontSize: 12,
            fontWeight: current ? FontWeight.w600 : FontWeight.w400,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// The same action layout follows the active paper in novels and the dark
/// controls in comics. Flexible labels can wrap with the user's text scale.
class ReaderMenuEntry extends StatelessWidget {
  const ReaderMenuEntry({
    required this.icon,
    required this.label,
    required this.palette,
    super.key,
  });

  final Widget icon;
  final String label;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: palette.accent.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Center(
          child: IconTheme.merge(
            data: IconThemeData(
              size: 19,
              color: Color.lerp(palette.accent, palette.text, .25),
            ),
            child: icon,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
    ],
  );
}

class ReaderPanelMessage extends StatelessWidget {
  const ReaderPanelMessage({
    required this.palette,
    required this.icon,
    required this.title,
    this.detail,
    super.key,
  });

  final ReaderPalette palette;
  final IconData icon;
  final String title;
  final String? detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Transform.rotate(
              angle: -.18,
              child: Container(
                width: 50,
                height: 58,
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            Container(
              margin: const EdgeInsets.only(top: 6, left: 10),
              width: 50,
              height: 58,
              decoration: BoxDecoration(
                color: palette.panel,
                border: Border.all(color: palette.divider),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 28, color: palette.accent),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: palette.text,
            fontSize: 16,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (detail != null) ...[
          const SizedBox(height: 6),
          Text(
            detail!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.secondaryText,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ],
      ],
    ),
  );
}
