import 'package:flutter/material.dart';

import '../reader_theme.dart';

abstract final class ReaderSettingsTokens {
  static const double sheetHeightFactor = .82;
  static const double maxSheetWidth = 720;
  static const double maxDesktopSheetHeight = 500;
  static const double maxContentWidth = 560;
  static const double contentHorizontalPadding = 16;
  static const double labelWidth = 48;
  static const double sectionLabelFontSize = 14;
  static const double controlTextSize = 13;
  static const double subpageLabelFontSize = 14;
  static const double subpageTitleFontSize = 18;
  static const double rowMinHeight = 48;
  static const double controlHeight = 38;
  static const double touchTarget = 48;
  static const double swatchSize = 32;
  static const double backgroundPreviewHeight = 38;
  static const double navHeight = 64;
  static const double brightnessModeControlWidth = 112;
  static const double fontCatalogPreviewSize = 52;
  static const double fontCatalogCardRadius = 11;
  static const double smallRadius = 8;
  static const double controlRadius = 12;
  static const double sheetRadius = 22;
  static const double selectedBorderWidth = 2;
  static const TextStyle labelStyle = TextStyle(
    fontSize: sectionLabelFontSize,
    fontWeight: FontWeight.w600,
    height: 1.35,
  );
  static const Duration transitionDuration = Duration(milliseconds: 160);
  static const Duration sheetDuration = Duration(milliseconds: 220);

  /// Host and platform reduced-motion preferences share the MediaQuery contract.
  static Duration effectiveDuration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : transitionDuration;

  static Color mutedControl(ReaderPalette palette) => Color.lerp(
    palette.panel,
    palette.text,
    palette.systemBrightness == Brightness.dark ? .08 : .045,
  )!;

  static Color selectedControl(ReaderPalette palette) => Color.lerp(
    palette.panel,
    palette.systemBrightness == Brightness.dark ? Colors.white : Colors.black,
    palette.systemBrightness == Brightness.dark ? .12 : .02,
  )!;

  // The day accent is intentionally brighter on large controls than on text.
  static Color accentText(ReaderPalette palette) =>
      palette.systemBrightness == Brightness.dark
      ? palette.accent
      : Color.lerp(palette.accent, palette.text, .32)!;

  static Color sheetBarrier(ReaderPalette palette) =>
      Colors.black.withValues(alpha: .34);
}
