/// Unifies TV discovery actions without adding a second nested focus target.
/// The existing pointer surface and ordinary layout remain caller-owned.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

/// Size TV posters by logical screen height, then fit whole columns to the
/// actual space left by safe areas, page padding and any parent groups.
({int columns, double gap})? discoveryTvGridLayout(BuildContext context, double availableWidth, {bool landscape = false}) {
  if (!TvModeScope.isEnabled(context)) return null;
  final height = MediaQuery.sizeOf(context).height;
  final gap = math.max(AppSpacing.discoveryComponentGap, height / 60);
  final pitch = _tvPosterPitch(height);
  final target = math.max(gap + 2 * DiscoveryRemoteAction.coverInset, pitch * (landscape ? 2 : 1));
  return (columns: ((availableWidth + gap) / target).ceil(), gap: gap);
}

// Keep the heading visible on short screens and add columns gradually on tall TVs.
double _tvPosterPitch(double height) => math.min(height * 112 / 360, 80 + height * .15);

/// Shelves follow the grid's growth above 720p. Limit tall windows by their
/// width so a portrait window keeps several covers in view.
double discoveryTvShelfScale(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final height = math.min(size.height, size.width * 9 / 16);
  return math.max(1.0, _tvPosterPitch(height) / _tvPosterPitch(720));
}

double discoveryRemoteMetadataExtent(BuildContext context) {
  final text = Theme.of(context).textTheme;
  final scaler = MediaQuery.textScalerOf(context);
  double height(TextStyle? style) => scaler.scale(style?.fontSize ?? 14) * (style?.height ?? 1.5);
  return height(text.titleSmall) + height(text.bodySmall) + 16;
}

class DiscoveryRemoteAction extends StatelessWidget {
  const DiscoveryRemoteAction({required this.onPressed, required this.child, this.label, this.padding = EdgeInsets.zero, super.key});

  final VoidCallback onPressed;
  final Widget child;
  final String? label;
  final EdgeInsetsGeometry padding;
  static const double coverInset = 6;

  @override
  Widget build(BuildContext context) => TvModeScope.isEnabled(context)
      ? TvFocusable(
          onPressed: onPressed,
          label: label,
          padding: padding,
          child: ExcludeFocus(child: IgnorePointer(child: child)),
        )
      : child;
}
