/// TV adjustments to the existing application theme, not a separate palette.
/// Large labels and persistent focus contrast also apply to shared dialogs.
library;

import 'package:flutter/material.dart';
import 'app_theme.dart';

/// Use the logical window, including split windows and high-DPI displays.
/// Keep OS text scaling, safe areas and pointer coordinates in their native units.
class TvLayout {
  const TvLayout._(this.compactness, this.expansion);
  factory TvLayout.forSize(Size size) {
    if (size.isEmpty) return const TvLayout._(0, 0);
    // 360dp phone → 600dp tablet, then keep the familiar 720p/1080p TV
    // layout. Grow controls again only when the logical canvas exceeds HD.
    final side = size.shortestSide;
    return TvLayout._(((600 - side) / 240).clamp(0.0, 1.0), ((side - 1080) / 1080).clamp(0.0, 1.0));
  }
  factory TvLayout.of(BuildContext context) => TvLayout.forSize(MediaQuery.sizeOf(context));

  final double compactness;
  final double expansion;
  double get controlHeight => 52 - 8 * compactness + 8 * expansion;
  double get navigationHeight => AppSpacing.bottomNavigationHeight - 18 * compactness;
  double get insetFactor => 1 - compactness / 3;
}

ThemeData appTvTheme(ThemeData base, {Size? viewport}) {
  final layout = TvLayout.forSize(viewport ?? Size.zero);
  final focus = base.colorScheme.primary;
  final side = WidgetStateProperty.resolveWith<BorderSide?>(
    (states) => states.contains(WidgetState.focused) ? BorderSide(color: focus, width: 3) : null,
  );
  final style = ButtonStyle(side: side, minimumSize: WidgetStatePropertyAll(Size(56, layout.controlHeight)));
  final text = base.textTheme;
  final scale = 1.15 + .21 * (layout.expansion - layout.compactness);
  TextStyle resize(TextStyle? value, double fallback) =>
      (value ?? const TextStyle()).copyWith(fontSize: ((value?.fontSize ?? fallback) * scale).clamp(12.0, double.infinity));
  return base.copyWith(
    splashFactory: NoSplash.splashFactory,
    iconTheme: base.iconTheme.copyWith(size: (base.iconTheme.size ?? 24) + 4 * (layout.expansion - layout.compactness)),
    textTheme: text.copyWith(
      headlineLarge: resize(text.headlineLarge, 32),
      headlineMedium: resize(text.headlineMedium, 28),
      headlineSmall: resize(text.headlineSmall, 24),
      titleLarge: resize(text.titleLarge, 22),
      titleMedium: resize(text.titleMedium, 16),
      titleSmall: resize(text.titleSmall, 14),
      bodyLarge: resize(text.bodyLarge, 16),
      bodyMedium: resize(text.bodyMedium, 14),
      bodySmall: resize(text.bodySmall, 12),
      labelLarge: resize(text.labelLarge, 14),
    ),
    focusColor: focus.withValues(alpha: .4),
    textButtonTheme: TextButtonThemeData(style: base.textButtonTheme.style?.merge(style) ?? style),
    filledButtonTheme: FilledButtonThemeData(style: base.filledButtonTheme.style?.merge(style) ?? style),
    outlinedButtonTheme: OutlinedButtonThemeData(style: base.outlinedButtonTheme.style?.merge(style) ?? style),
    iconButtonTheme: IconButtonThemeData(style: base.iconButtonTheme.style?.merge(style) ?? style),
  );
}
