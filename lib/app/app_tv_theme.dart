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
    // Wide phones are height-limited. On a 4:3 tablet width also matters,
    // but width alone should never shrink a tablet to phone-sized controls.
    final byHeight = ((720 - size.shortestSide) / 320).clamp(0.0, 1.0);
    final byWidth = ((1280 - size.longestSide) / 560).clamp(0.0, .45);
    return TvLayout._(byHeight > byWidth ? byHeight : byWidth, ((size.shortestSide - 1080) / 1080).clamp(0.0, 1.0));
  }
  factory TvLayout.of(BuildContext context) => TvLayout.forSize(MediaQuery.sizeOf(context));

  final double compactness;
  final double expansion;
  double get controlHeight => 52 - 8 * compactness + 8 * expansion;
  double get navigationHeight => AppSpacing.bottomNavigationHeight - 24 * compactness + 8 * expansion;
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
  // Let titles take less of a phone's height without shrinking body copy.
  TextStyle resize(TextStyle? value, double fallback, {bool heading = false}) {
    final factor = heading ? scale - .11 * layout.compactness : scale;
    return (value ?? const TextStyle()).copyWith(fontSize: ((value?.fontSize ?? fallback) * factor).clamp(12.0, double.infinity));
  }

  return base.copyWith(
    splashFactory: NoSplash.splashFactory,
    iconTheme: base.iconTheme.copyWith(size: (base.iconTheme.size ?? 24) + 4 * (layout.expansion - layout.compactness)),
    textTheme: text.copyWith(
      headlineLarge: resize(text.headlineLarge, 32, heading: true),
      headlineMedium: resize(text.headlineMedium, 28, heading: true),
      headlineSmall: resize(text.headlineSmall, 24, heading: true),
      titleLarge: resize(text.titleLarge, 22, heading: true),
      titleMedium: resize(text.titleMedium, 16, heading: true),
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
