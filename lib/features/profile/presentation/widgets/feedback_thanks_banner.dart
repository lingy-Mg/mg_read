/// 反馈页的渠道说明与插画。仅展示公开反馈渠道，不收集用户信息。
library;

import 'package:flutter/material.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class FeedbackThanksBanner extends StatelessWidget {
  const FeedbackThanksBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return Row(
      key: const Key('feedback-thanks-banner'),
      children: [
        const ExcludeSemantics(child: SizedBox(width: 56, height: 54, child: _FeedbackIllustration())),
        const SizedBox(width: AppSpacing.regular),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(header: true, child: Text('在 GitHub 上反馈', style: theme.textTheme.titleLarge)),
              const SizedBox(height: AppSpacing.unit),
              Text(
                '问题、功能建议和插件反馈均在 GitHub 提交，应用内不收集反馈内容。',
                style: theme.textTheme.bodyMedium?.copyWith(color: tokens.mutedText, height: 1.5),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FeedbackIllustration extends StatelessWidget {
  const _FeedbackIllustration();

  @override
  Widget build(BuildContext context) {
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    return CustomPaint(painter: _FeedbackIllustrationPainter(tokens));
  }
}

class _FeedbackIllustrationPainter extends CustomPainter {
  const _FeedbackIllustrationPainter(this.tokens);

  final AppThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint shadow = Paint()..color = tokens.accent.withValues(alpha: 0.09);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(size.width * 0.49, size.height * 0.84), width: size.width * 0.9, height: size.height * 0.16),
      shadow,
    );

    final RRect rearBubble = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width * 0.42, size.height * 0.31, size.width * 0.44, size.height * 0.42),
      const Radius.circular(8),
    );
    canvas.drawRRect(rearBubble, Paint()..color = tokens.accent.withValues(alpha: 0.28));
    final Path rearTail = Path()
      ..moveTo(size.width * 0.68, size.height * 0.7)
      ..lineTo(size.width * 0.79, size.height * 0.82)
      ..lineTo(size.width * 0.76, size.height * 0.67)
      ..close();
    canvas.drawPath(rearTail, Paint()..color = tokens.accent.withValues(alpha: 0.28));

    final RRect frontBubble = RRect.fromRectAndRadius(
      Rect.fromLTWH(size.width * 0.16, size.height * 0.2, size.width * 0.57, size.height * 0.49),
      const Radius.circular(9),
    );
    canvas.drawRRect(frontBubble, Paint()..color = tokens.accent);
    final Path frontTail = Path()
      ..moveTo(size.width * 0.28, size.height * 0.65)
      ..lineTo(size.width * 0.3, size.height * 0.82)
      ..lineTo(size.width * 0.43, size.height * 0.67)
      ..close();
    canvas.drawPath(frontTail, Paint()..color = tokens.accent);

    final Path heart = Path()
      ..moveTo(size.width * 0.44, size.height * 0.56)
      ..cubicTo(size.width * 0.2, size.height * 0.38, size.width * 0.37, size.height * 0.28, size.width * 0.44, size.height * 0.39)
      ..cubicTo(size.width * 0.51, size.height * 0.28, size.width * 0.68, size.height * 0.38, size.width * 0.44, size.height * 0.56)
      ..close();
    canvas.drawPath(heart, Paint()..color = tokens.surface);

    final Paint sparkle = Paint()..color = tokens.accent.withValues(alpha: 0.42);
    _drawSparkle(canvas, Offset(size.width * 0.07, size.height * 0.16), 5, sparkle);
    _drawSparkle(canvas, Offset(size.width * 0.88, size.height * 0.12), 5, sparkle);
    _drawSparkle(canvas, Offset(size.width * 0.07, size.height * 0.63), 3, sparkle);
  }

  void _drawSparkle(Canvas canvas, Offset center, double radius, Paint paint) {
    final Path path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - radius)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _FeedbackIllustrationPainter oldDelegate) {
    return oldDelegate.tokens != tokens;
  }
}
