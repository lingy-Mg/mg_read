/// 阅读正文的按键与返回操作。工具栏按钮、弹层和编辑器保留各自的焦点和确认键。
/// 宿主用方向导航模式标记电视。普通漫画的 Enter 仍按原偏好翻页。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ReaderKeyboardInput extends StatefulWidget {
  const ReaderKeyboardInput({
    required this.focusNode,
    required this.controlsVisible,
    required this.onToggleControls,
    required this.onExit,
    required this.onPage,
    required this.child,
    this.onVerticalStep,
    this.enterTurnsPage = false,
    super.key,
  });

  final FocusNode focusNode;
  final bool controlsVisible;
  final VoidCallback? onToggleControls;
  final VoidCallback onExit;
  final ValueChanged<int>? onPage;
  final ValueChanged<int>? onVerticalStep;
  final bool enterTurnsPage;
  final Widget child;

  @override
  State<ReaderKeyboardInput> createState() => _ReaderKeyboardInputState();
}

class _ReaderKeyboardInputState extends State<ReaderKeyboardInput> {
  // The reading surface covers the whole viewport, so no button is beyond
  // its edge for Flutter's directional traversal. Enter at the requested edge
  // and leave subsequent movement to the focused control.
  KeyEventResult _enterToolbar(FocusNode node, LogicalKeyboardKey key) {
    final edge = switch (key) {
      LogicalKeyboardKey.arrowDown => node.rect.bottomCenter,
      LogicalKeyboardKey.arrowUp => node.rect.topCenter,
      LogicalKeyboardKey.arrowLeft => node.rect.centerLeft,
      LogicalKeyboardKey.arrowRight => node.rect.centerRight,
      _ => null,
    };
    if (edge == null) return KeyEventResult.ignored;
    FocusNode? nearest;
    double distance = double.infinity;
    for (final target in node.traversalDescendants) {
      final delta = (target.rect.center - edge).distanceSquared;
      if (delta < distance) {
        distance = delta;
        nearest = target;
      }
    }
    nearest?.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  void didUpdateWidget(ReaderKeyboardInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Closing a focused toolbar otherwise leaves focus on the route scope.
    if (oldWidget.controlsVisible &&
        !widget.controlsVisible &&
        widget.focusNode.hasFocus) {
      widget.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv =
        MediaQuery.navigationModeOf(context) == NavigationMode.directional;
    void back() {
      if (tv && widget.controlsVisible && widget.onToggleControls != null) {
        widget.onToggleControls!();
      } else {
        widget.onExit();
      }
    }

    return PopScope<void>(
      canPop: !tv,
      onPopInvokedWithResult: (didPop, _) {
        // A successful pop is the result of leaving, never a new request.
        // The host handles normal back. TV can first dismiss the toolbar.
        if (tv && !didPop) back();
      },
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: true,
        skipTraversal: widget.controlsVisible,
        onKeyEvent: (node, event) {
          if (event is KeyUpEvent) return KeyEventResult.ignored;
          if (ModalRoute.isCurrentOf(context) == false) {
            return KeyEventResult.ignored;
          }
          final keyboard = HardwareKeyboard.instance;
          final key = event.logicalKey;
          if (keyboard.isControlPressed ||
              keyboard.isAltPressed ||
              keyboard.isMetaPressed ||
              (keyboard.isShiftPressed && key != LogicalKeyboardKey.space)) {
            return KeyEventResult.ignored;
          }
          if (key == LogicalKeyboardKey.escape) {
            if (event is KeyDownEvent) back();
            return KeyEventResult.handled;
          }
          if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
          if (key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.gameButtonA ||
              key == LogicalKeyboardKey.numpadEnter ||
              (key == LogicalKeyboardKey.enter &&
                  (tv || !widget.enterTurnsPage))) {
            if (event is KeyDownEvent) widget.onToggleControls?.call();
            return KeyEventResult.handled;
          }
          if (widget.controlsVisible) return _enterToolbar(node, key);
          if (widget.onPage == null) return KeyEventResult.ignored;
          final direction = switch (key) {
            LogicalKeyboardKey.arrowDown ||
            LogicalKeyboardKey.arrowRight ||
            LogicalKeyboardKey.pageDown ||
            LogicalKeyboardKey.audioVolumeDown ||
            LogicalKeyboardKey.enter => 1,
            LogicalKeyboardKey.arrowUp ||
            LogicalKeyboardKey.arrowLeft ||
            LogicalKeyboardKey.pageUp ||
            LogicalKeyboardKey.audioVolumeUp => -1,
            LogicalKeyboardKey.space => keyboard.isShiftPressed ? -1 : 1,
            _ => 0,
          };
          if (direction == 0) return KeyEventResult.ignored;
          final vertical =
              key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.arrowUp;
          final turn = vertical
              ? widget.onVerticalStep ?? widget.onPage!
              : widget.onPage!;
          turn(direction);
          return KeyEventResult.handled;
        },
        child: widget.child,
      ),
    );
  }
}
