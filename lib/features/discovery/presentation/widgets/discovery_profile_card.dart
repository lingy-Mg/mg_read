/// Host-owned identity card for source discovery documents.
///
/// The source supplies verified display strings and an optional proxied image URL;
/// this widget owns layout, theme, image fallback and accessibility.
/// It performs no account request or persistence.
library;

import 'package:flutter/material.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';

class DiscoveryProfileCard extends StatelessWidget {
  const DiscoveryProfileCard({required this.profile, this.action, super.key});

  final PluginDiscoveryProfileCardComponent profile;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AppThemeTokens.of(context);
    final text = theme.textTheme;
    final summary = Row(
      children: [
        SourceProfileAvatar(
          url: profile.avatarUrl,
          size: AppSpacing.minimumTouchTarget,
          fallbackColor: action != null ? tokens.accentSoft : tokens.surface,
          initial: profile.name.characters.firstOrNull,
        ),
        const SizedBox(width: AppSpacing.regular),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profile.name,
                key: const Key('runtime-discovery-profile-name'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.titleMedium,
              ),
              if (profile.badge != null || profile.subtitle != null) ...[
                const SizedBox(height: AppSpacing.unit),
                Wrap(
                  spacing: AppSpacing.compact,
                  runSpacing: AppSpacing.unit,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (profile.subtitle case final subtitle?) Text(subtitle, style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
                    if (profile.badge case final badge?)
                      DecoratedBox(
                        decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: AppRadii.pill),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.compact, vertical: 2),
                          child: Text(badge, style: text.labelSmall?.copyWith(color: tokens.accent)),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
    if (action != null && profile.details.length == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.unit, vertical: AppSpacing.compact),
            child: summary,
          ),
          const SizedBox(height: AppSpacing.compact),
          _MetricBanner(metric: profile.details.single, action: action!),
        ],
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(color: tokens.mutedSurface, borderRadius: AppRadii.discoveryPanel),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.comfortable),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary,
            if (profile.details.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.comfortable),
              Divider(height: 1, color: tokens.divider),
              for (final detail in profile.details) ...[
                const SizedBox(height: AppSpacing.regular),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: AppSpacing.compact,
                  children: [
                    Text(detail.label, style: text.bodyMedium?.copyWith(color: tokens.mutedText)),
                    Text(detail.value, style: text.labelLarge),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricBanner extends StatelessWidget {
  const _MetricBanner({required this.metric, required this.action});
  final PluginDiscoveryMetric metric;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final accent = AppThemeTokens.of(context).accent;
    final ink = Color.alphaBlend(accent.withValues(alpha: .28), const Color(0xff11111c));
    return ClipRRect(
      borderRadius: AppRadii.detailAppIcon,
      child: CustomPaint(
        painter: _RibbonPainter(ink, accent),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 18, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(metric.label, style: text.bodyLarge?.copyWith(color: Colors.white.withValues(alpha: .8))),
              const SizedBox(height: AppSpacing.section),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpacing.compact,
                runSpacing: AppSpacing.compact,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          for (final part in RegExp(r'\d+|\D+').allMatches(metric.value))
                            TextSpan(
                              text: part[0],
                              style: RegExp(r'^\d').hasMatch(part[0]!)
                                  ? (metric.value.length <= 8 ? text.displayMedium : text.headlineSmall)?.copyWith(
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white,
                                      height: 1.06,
                                    )
                                  : null,
                            ),
                        ],
                      ),
                      style: text.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w500),
                    ),
                  ),
                  action,
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A fixed fan of fine curves. All drawing is local to the clipped card.
class _RibbonPainter extends CustomPainter {
  const _RibbonPainter(this.ink, this.accent);
  final Color ink;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final bounds = Offset.zero & size;
    final highlight = Color.lerp(accent, Colors.white, .42)!;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(.85, -.95),
          radius: 1.7,
          colors: [Color.lerp(accent, highlight, .38)!, Color.lerp(ink, accent, .44)!, ink],
          stops: const [0, .53, 1],
        ).createShader(bounds),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .85
      ..shader = LinearGradient(
        colors: [
          highlight.withValues(alpha: 0),
          highlight.withValues(alpha: .3),
          Color.lerp(highlight, Colors.white, .55)!.withValues(alpha: .6),
        ],
        stops: const [.32, .67, 1],
      ).createShader(bounds);
    for (var i = 0; i < 32; i++) {
      final t = i / 31;
      final path = Path()
        ..moveTo(w * .2, h * (.2 + t * .8))
        ..cubicTo(w * .50, h * (1.48 - t * 1.35), w * .63, h * (-.59 + t * 1.34), w * .81, h * (.18 + t * .19))
        ..cubicTo(w * .90, h * (.56 - t * .44), w * .98, h * (.55 - t * .67), w * 1.08, h * (.14 - t * .45));
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_RibbonPainter oldDelegate) => ink != oldDelegate.ink || accent != oldDelegate.accent;
}

class SourceProfileAvatar extends StatelessWidget {
  const SourceProfileAvatar({required this.url, this.size = 64, this.fallbackColor, this.initial, super.key});

  final Uri? url;
  final double size;
  final Color? fallbackColor;
  final String? initial;

  @override
  Widget build(BuildContext context) {
    final tokens = AppThemeTokens.of(context);
    final fallback = ColoredBox(
      color: fallbackColor ?? tokens.surface,
      child: initial == null
          ? Icon(Icons.person_rounded, size: size * .55, color: tokens.accent)
          : Center(
              child: Text(initial!, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: tokens.accent)),
            ),
    );
    return ClipOval(
      child: SizedBox.square(
        dimension: size,
        child: url == null ? fallback : Image.network(url.toString(), fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
      ),
    );
  }
}
