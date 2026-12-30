/// 通用内容默认封面。
///
/// 职责：
/// - 在来源封面缺失或无法解码时，用本地绘制的山水书封和类型标识占位。
/// - 复用调用方已选定的主题封面配色，不引入图片资产或独立配色系统。
///
/// 注意：
/// - 紧凑封面只显示类型，避免与卡片外的作品标题重复。
/// - 宽度至少 144 且高度至少 180 时，才在封面底部显示最多两行标题。
/// - 文字使用高对比底板。山形、天空和湖面由书名决定，滚动复用时保持稳定。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';

/// The four content families supported by MgRead's local fallback artwork.
enum DefaultCoverKind { novel, manga, audio, video }

extension DefaultCoverKindPresentation on DefaultCoverKind {
  String get label => switch (this) {
    DefaultCoverKind.novel => '小说',
    DefaultCoverKind.manga => '漫画',
    DefaultCoverKind.audio => '音频',
    DefaultCoverKind.video => '视频',
  };

  IconData get icon => switch (this) {
    DefaultCoverKind.novel => Icons.menu_book_rounded,
    DefaultCoverKind.manga => Icons.photo_library_rounded,
    DefaultCoverKind.audio => Icons.headphones_rounded,
    DefaultCoverKind.video => Icons.play_circle_fill_rounded,
  };
}

/// Locally drawn, type-aware artwork used when source cover art is unavailable.
class DefaultContentCoverArtwork extends StatelessWidget {
  const DefaultContentCoverArtwork({
    required this.kind,
    required this.title,
    required this.width,
    required this.height,
    required this.startColor,
    required this.endColor,
    required this.foregroundColor,
    required this.borderRadius,
    this.showLabels = true,
    super.key,
  });

  final DefaultCoverKind kind;
  final String title;
  final double width;
  final double height;
  final Color startColor;
  final Color endColor;
  final Color foregroundColor;
  final BorderRadius borderRadius;

  /// Text is redundant when this artwork is used as a backdrop for an existing heading.
  final bool showLabels;

  bool get _showsKindLabel => showLabels && width >= 52 && height >= 52;
  bool get _showsTitle => showLabels && width >= 144 && height >= 180 && title.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final double shortestSide = math.min(width, height);
    final double inset = (shortestSide * .08).clamp(4.0, 18.0);
    final double labelSize = (shortestSide * .09).clamp(9.0, 13.0);
    final icon = Icon(
      kind.icon,
      key: ValueKey<String>('default-cover-kind-${kind.name}'),
      size: _showsKindLabel ? labelSize + 2 : (shortestSide * .28).clamp(10.0, 32.0),
      color: Colors.white,
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [startColor, Color.lerp(endColor, Colors.white, .38)!, endColor],
          stops: const [0, .56, 1],
        ),
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            CustomPaint(painter: _Landscape(_coverSeed(title), startColor, endColor, foregroundColor)),
            if (_showsKindLabel)
              Positioned(
                left: inset,
                right: inset,
                top: inset,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _CoverTextPlate(
                      key: ValueKey<String>('default-cover-label-plate-${kind.name}'),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 3,
                        children: [
                          icon,
                          Text(
                            kind.label,
                            key: ValueKey<String>('default-cover-label-${kind.name}'),
                            maxLines: 1,
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Colors.white,
                              fontSize: labelSize,
                              fontWeight: AppTypography.medium,
                              letterSpacing: .4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else
              Align(alignment: const Alignment(0, .62), child: icon),
            if (_showsTitle)
              Positioned(
                left: inset,
                right: inset,
                bottom: inset,
                child: _CoverTextPlate(
                  key: const Key('default-cover-title-plate'),
                  child: Text(
                    title.trim(),
                    key: const Key('default-cover-title'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.left,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontSize: (width * 0.105).clamp(15.0, 24.0).toDouble(),
                      fontWeight: AppTypography.heading,
                      height: 1.12,
                      letterSpacing: 0.1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// 不依赖运行时的 hashCode，跨启动、跨平台保留同一本书的构图。
int _coverSeed(String title) {
  var value = 0;
  for (final code in title.trim().codeUnits) {
    value = (31 * value + code) & 0x3fffffff;
  }
  return value;
}

enum _Scene { mist, moon, lake, sunset }

/// 只在无图时绘制。复用调用方的底色，远近山脊用不同的明度区分。
class _Landscape extends CustomPainter {
  const _Landscape(this.seed, this.start, this.end, this.foreground);

  final int seed;
  final Color start;
  final Color end;
  final Color foreground;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, unit = size.shortestSide;
    final scene = _Scene.values[seed % _Scene.values.length];
    final ink = Color.lerp(Color.lerp(start, end, .58), Colors.black, .43)!;
    final light = Color.lerp(foreground, Colors.white, .86)!;
    final paint = Paint()..color = light;
    final left = seed & 8 == 0;
    final center = Offset(
      w * ((left ? .19 : .60) + (seed >> 4) % 17 * .01),
      h *
          switch (scene) {
            _Scene.mist => .31,
            _Scene.moon => left ? .34 : .24,
            _Scene.lake => .39,
            _Scene.sunset => .44,
          },
    );
    final radius =
        unit *
        switch (scene) {
          _Scene.mist => 0,
          _Scene.moon => .09,
          _Scene.lake => .077,
          _Scene.sunset => .154,
        };
    switch (scene) {
      case _Scene.moon:
        final moon = Path()
          ..fillType = PathFillType.evenOdd
          ..addOval(Rect.fromCircle(center: center, radius: radius));
        canvas.save();
        canvas.clipPath(moon);
        moon.addOval(Rect.fromCircle(center: center + Offset(radius * .54, -radius * .48), radius: radius * .96));
        canvas.drawPath(moon, paint);
        canvas.restore();
        if (unit >= 52) {
          for (var i = 0; i < 14; i++) {
            final x = ((seed >> i) + 37 * i) % 96 + 2;
            final y = ((seed >> (i + 3)) + 17 * i) % 34 + 4;
            final point = Offset(w * x / 100, h * y / 100);
            if ((center - point).distance > radius * 1.3) {
              canvas.drawCircle(point, unit * (i % 3 == 0 ? .008 : .004), paint);
            }
          }
        }
      case _Scene.mist:
        for (var i = 0; i < 3; i++) {
          final cloud = Offset(w * (i == 1 ? .24 : .72), h * (.26 + i * .13));
          canvas.drawOval(
            Rect.fromCenter(center: cloud, width: w * (.26 + i * .12), height: h * .018),
            paint..color = Colors.white.withValues(alpha: .42),
          );
        }
      case _Scene.lake:
      case _Scene.sunset:
        canvas.drawCircle(center, radius, paint);
        canvas.drawCircle(center, radius * 1.36, paint..color = Colors.white.withValues(alpha: .13));
    }

    final lake = scene == _Scene.lake;
    final count = scene == _Scene.mist ? 21 : 12;
    for (var layer = 0; layer < 3; layer++) {
      final y = (lake ? .42 : .40) + layer * (lake ? .083 : .14);
      final path = Path()..moveTo(0, h);
      final flip = left != layer.isEven;
      final peak = .12 + ((seed >> (layer * 5 + 3)) % 31) / 100;
      for (var i = 0; i <= count; i++) {
        final t = i / count;
        final x = flip ? 1 - t : t;
        final noise = ((seed >> ((i + 4 * layer) % 20)) + 17 * i + i * i * 3) % 29 / 29;
        final slope = switch (scene) {
          _Scene.mist => (x - peak).abs() * .34 + noise * .15 - .10,
          _Scene.moon => math.sin((x + peak) * math.pi * 2) * .08 + noise * .056 + .07,
          _Scene.lake => math.min(x, 1 - x) * .26 + noise * .05,
          _Scene.sunset => (x - peak).abs() * .30 + noise * .09 - .06,
        };
        path.lineTo(w * t, h * (y + slope));
      }
      path
        ..lineTo(w, h)
        ..close();
      canvas.drawPath(path, paint..color = ink.withValues(alpha: .32 + layer * .25));
    }
    if (lake) {
      final surface = Rect.fromLTRB(0, h * .68, w, h);
      final water = Color.lerp(end, light, .49)!;
      canvas.drawRect(
        surface,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [water, ink]).createShader(surface),
      );
      for (var i = 0; i < 7; i++) {
        final line = Offset(center.dx + w * (i.isEven ? -.02 : .02), surface.top + i * h * .036);
        canvas.drawOval(
          Rect.fromCenter(center: line, width: radius * (2.5 - i * .24), height: h * .012),
          paint..color = light.withValues(alpha: .75 - i * .09),
        );
      }
    }
    if (unit < 52 || scene == _Scene.moon || lake) return;
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = (unit * .009).clamp(.7, 2)
      ..strokeCap = StrokeCap.round
      ..color = ink.withValues(alpha: .82);
    for (var i = 0; i < (scene == _Scene.mist ? 4 : 2); i++) {
      final x = w * (left ? .66 + i * .08 : .33 - i * .08);
      final y = h * (.28 + (i.isEven ? .04 : -.016) + i * .019);
      final span = (i == 1 ? .043 : .027) * unit;
      canvas.drawPath(
        Path()
          ..moveTo(x - span, y - span * .38)
          ..quadraticBezierTo(x, y - span * .26, x, y + span * .38)
          ..quadraticBezierTo(x, y - span * .35, x + span, y - span * .62),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Landscape old) => seed != old.seed || start != old.start || end != old.end || foreground != old.foreground;
}

class _CoverTextPlate extends StatelessWidget {
  const _CoverTextPlate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(color: Color(0xA8000000), borderRadius: BorderRadius.all(Radius.circular(4))),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2), child: child),
  );
}
