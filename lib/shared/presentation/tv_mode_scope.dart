/// TV presentation preference and remote activation shared across routes.
/// Persistence belongs to the composition root; this scope performs no IO.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_traversal.dart';
import 'package:mg_read/shared/presentation/widgets/tv_scroll_behavior.dart';

class TvModeScope extends InheritedWidget {
  const TvModeScope({required this.enabled, required this.onChanged, required super.child, super.key});

  final bool enabled;
  final ValueChanged<bool> onChanged;

  static TvModeScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<TvModeScope>();
  static bool isEnabled(BuildContext context) => maybeOf(context)?.enabled ?? false;

  @override
  bool updateShouldNotify(TvModeScope oldWidget) => enabled != oldWidget.enabled || onChanged != oldWidget.onChanged;
}

/// Android remotes can report Select instead of Enter for the centre button.
class TvRemoteShortcuts extends StatelessWidget {
  const TvRemoteShortcuts({required this.child, this.enabled = true, super.key});
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (_, event) =>
        enabled &&
            event is KeyRepeatEvent &&
            const [
              LogicalKeyboardKey.select,
              LogicalKeyboardKey.enter,
              LogicalKeyboardKey.numpadEnter,
              LogicalKeyboardKey.space,
              LogicalKeyboardKey.gameButtonA,
            ].contains(event.logicalKey)
        ? KeyEventResult.handled
        : KeyEventResult.ignored,
    child: Shortcuts(
      shortcuts: !enabled
          ? const <ShortcutActivator, Intent>{}
          : const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): ActivateIntent(),
            },
      child: enabled
          ? FocusTraversalGroup(
              policy: ReadingOrderTraversalPolicy(requestFocusCallback: requestTvFocus),
              child: ScrollConfiguration(behavior: TvScrollBehavior.of(context), child: child),
            )
          : child,
    ),
  );
}
