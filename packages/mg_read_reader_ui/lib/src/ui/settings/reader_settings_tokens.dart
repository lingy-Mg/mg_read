import 'package:flutter/material.dart';

import '../reader_theme.dart';

abstract final class ReaderSettingsTokens {
  static const double maxContentWidth = 440;
  static const double contentHorizontalPadding = 16;
  static const double labelWidth = 38;
  static const double sectionLabelFontSize = 14;
  static const double controlTextSize = 13;
  static const double rowMinHeight = 48;
  static const double controlHeight = 38;
  static const double touchTarget = 48;
  static const double swatchSize = 32;
  static const double backgroundPreviewHeight = 32;
  static const double fontCatalogPreviewSize = 52;
  static const double fontCatalogCardRadius = 11;
  static const double smallRadius = 8;
  static const double controlRadius = 12;
  static const double sheetRadius = 22;
  static const double selectedBorderWidth = 1.5;

  // Named instances on the bundled MiSans VF weight axis. The menu stays
  // in MiSans even when the book and its live samples use another family.
  static const regular = ReaderUiTypography.regular;
  static const medium = ReaderUiTypography.medium;
  static const titleStyle = TextStyle(
    fontSize: 17,
    fontWeight: ReaderUiTypography.heading,
    height: 1.35,
  );
  static const TextStyle labelStyle = TextStyle(
    fontSize: sectionLabelFontSize,
    fontWeight: regular,
    height: 1.35,
  );
  static const Duration transitionDuration = Duration(milliseconds: 160);

  /// Host and platform reduced-motion preferences share the MediaQuery contract.
  static Duration effectiveDuration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : transitionDuration;

  static Color mutedControl(ReaderPalette palette) => Color.lerp(
    palette.panel,
    palette.text,
    palette.systemBrightness == Brightness.dark ? .065 : .035,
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
      palette.systemBrightness == Brightness.dark
      ? Colors.black.withValues(alpha: .22)
      : Color.lerp(palette.panel, palette.text, .6)!.withValues(alpha: .23);
}
