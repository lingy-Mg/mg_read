/// Unifies TV discovery actions without adding a second nested focus target.
/// The existing pointer surface and ordinary layout remain caller-owned.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:mg_read/app/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

/// Size TV posters by logical screen height, then fit whole columns to the
/// actual space left by safe areas, page padding and any parent groups.
({int columns, double gap})? discoveryTvGridLayout(BuildContext context, double availableWidth, {bool landscape = false}) {
  if (!TvModeScope.isEnabled(context)) return null;
  final height = MediaQuery.sizeOf(context).height;
  final gap = math.max(AppSpacing.discoveryComponentGap, height / 60);
  // At 360 dp a 112 dp column (including its gap) leaves the section title
  // visible during focus changes. Grow more slowly on tall TVs to add columns.
  final pitch = math.min(height * 112 / 360, 80 + height * 0.15);
  final target = math.max(gap + 2 * DiscoveryRemoteAction.coverInset, pitch * (landscape ? 2 : 1));
  return (columns: ((availableWidth + gap) / target).ceil(), gap: gap);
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
