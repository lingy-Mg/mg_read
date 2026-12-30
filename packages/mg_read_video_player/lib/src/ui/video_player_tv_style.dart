/// Shared high-contrast TV controls, including route-owned selectors.
library;

import 'package:flutter/material.dart';

import 'video_player_visuals.dart';

/// Focus stays visible regardless of platform and the last input device.
ButtonStyle videoPlayerTvButtonStyle(
  BuildContext context, {
  bool compact = false,
  bool selected = false,
}) {
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return ButtonStyle(
    // Focus foreground and background must switch in the same frame. A
    // crossfade can leave white text on white while a route takes focus.
    animationDuration: Duration.zero,
    splashFactory: reduceMotion ? NoSplash.splashFactory : null,
    visualDensity: VisualDensity.standard,
    minimumSize: const WidgetStatePropertyAll(Size.square(48)),
    padding: WidgetStatePropertyAll(
      compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) return Colors.white;
      if (states.contains(WidgetState.hovered)) return const Color(0x36FFFFFF);
      if (selected) return videoPlayerSelectedSurface;
      return const Color(0x14FFFFFF);
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.white38;
      if (states.contains(WidgetState.focused)) return const Color(0xFF121212);
      return Colors.white;
    }),
    overlayColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.pressed)
          ? const Color(0x30E50914)
          : Colors.transparent,
    ),
  );
}
