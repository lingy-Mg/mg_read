/// Remote-operable TV action with a persistent focus node and visible ring.
/// Owns focus, keep-alive and feedback; traversal owns scrolling.
/// Commands and data remain caller-owned.
/// Callers choose focus activation for navigation; content commands require OK.
/// Navigation may provide a separate confirmation callback for refreshing itself.
/// Focused lazy children stay alive until focus moves to another control.
/// Caller-supplied focus nodes remain caller-owned.
/// Actions with a menu defer OK until release; holding OK opens the menu once.
/// Losing focus, disabling or disposing cancels a pending remote hold.
/// Hover never requests focus: moving the pointer over TV navigation must not
/// activate a destination. Secondary clicks share the remote menu action.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'tv_focus_traversal.dart';

class TvFocusable extends StatefulWidget {
  const TvFocusable({
    required this.child,
    required this.onPressed,
    this.onMore,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.activateOnFocus = false,
    this.onConfirmed,
    this.label,
    this._padding,
    this.backgroundColor,
    super.key,
  });
  final Widget child;
  final VoidCallback? onPressed;
  final VoidCallback? onMore;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final bool activateOnFocus;
  final VoidCallback? onConfirmed;
  final String? label;
  // Poster grids provide exact insets as part of their aspect-ratio math.
  // Only the default control padding follows the logical window density.
  final EdgeInsetsGeometry? _padding;
  EdgeInsetsGeometry get padding => _padding ?? const EdgeInsets.all(12);
  final Color? backgroundColor;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> with AutomaticKeepAliveClientMixin {
  late FocusNode _node = widget.focusNode ?? FocusNode();
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;
  Timer? _holdTimer;
  LogicalKeyboardKey? _heldKey;

  @override
  bool get wantKeepAlive => _focused;

  @override
  void didUpdateWidget(covariant TvFocusable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onPressed == null) _pressed = false;
    if (widget.onPressed == null || widget.onMore == null || oldWidget.focusNode != widget.focusNode) _cancelHold();
    if (oldWidget.focusNode == widget.focusNode) return;
    if (oldWidget.focusNode == null) _node.dispose();
    _node = widget.focusNode ?? FocusNode();
    _focused = _node.hasFocus;
    updateKeepAlive();
  }

  @override
  void dispose() {
    _cancelHold();
    if (widget.focusNode == null) _node.dispose();
    super.dispose();
  }

  void _activate() {
    if (widget.onPressed != null) widget.onPressed!();
  }

  void _confirm() {
    if (widget.onPressed == null) return;
    if (widget.activateOnFocus) {
      widget.onConfirmed?.call();
    } else {
      _activate();
    }
  }

  void _release() {
    if (_pressed) setState(() => _pressed = false);
  }

  void _openMenu() {
    _cancelHold();
    _release();
    if (!widget.activateOnFocus) _node.requestFocus();
    widget.onMore?.call();
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _heldKey = null;
  }

  KeyEventResult _onKeyEvent(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final more =
        key == LogicalKeyboardKey.contextMenu || const SingleActivator(LogicalKeyboardKey.f10, shift: true).accepts(event, keyboard);
    // Only a plain OK starts a hold. A pending key-up still belongs to us
    // when a modifier is pressed between the down and up events.
    if (!more &&
        key != _heldKey &&
        (keyboard.isAltPressed || keyboard.isControlPressed || keyboard.isMetaPressed || keyboard.isShiftPressed)) {
      return KeyEventResult.ignored;
    }
    final activate = const [
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.gameButtonA,
    ].contains(key);
    if (!activate && !more) return KeyEventResult.ignored;
    if (more && widget.onMore == null) return KeyEventResult.ignored;
    if (widget.onPressed == null) return KeyEventResult.handled;
    // After browsing with the wheel or touch, the first remote confirmation
    // exposes an off-screen item. Only a new press can activate that item.
    if (event is KeyDownEvent && revealClippedTvFocus(_node, fullyHiddenOnly: true)) {
      _cancelHold();
      return KeyEventResult.handled;
    }
    if (more) {
      if (event is KeyDownEvent) {
        _cancelHold();
        widget.onMore?.call();
      }
    } else if (widget.onMore != null) {
      if (event is KeyDownEvent && _heldKey == null) {
        _heldKey = key;
        _holdTimer = Timer(const Duration(milliseconds: 600), () {
          _cancelHold();
          if (mounted && _node.hasFocus && widget.onPressed != null && !revealClippedTvFocus(_node, fullyHiddenOnly: true)) {
            widget.onMore?.call();
          }
        });
      } else if (event is KeyUpEvent && _heldKey == key) {
        _cancelHold();
        if (!revealClippedTvFocus(_node, fullyHiddenOnly: true)) _confirm();
      }
    } else if (event is KeyDownEvent) {
      _confirm();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final tokens = AppThemeTokens.of(context);
    final layout = TvLayout.of(context);
    // Move part of a short label's padding outside its painted surface, still
    // inside the opaque gesture target. Explicit card insets stay untouched.
    final inset = 12 * layout.insetFactor;
    final margin = widget._padding == null && widget.child is Text ? 4 * layout.compactness : 0.0;
    final duration = AppMotion.effectiveDuration(context, AppMotion.short);
    final enabled = widget.onPressed != null;
    final hover = enabled && _hovered;
    final hasMenu = enabled && widget.onMore != null;
    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (!revealClippedTvFocus(_node, fullyHiddenOnly: true)) _confirm();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        label: widget.label,
        selected: widget.selected,
        enabled: widget.onPressed != null,
        child: Focus(
          focusNode: _node,
          autofocus: widget.autofocus,
          // Explicitly reset the local flag: a caller-owned node's computed
          // skipTraversal is temporarily true under an inactive route scope.
          skipTraversal: false,
          canRequestFocus: widget.onPressed != null,
          onFocusChange: (value) {
            if (!value) _cancelHold();
            setState(() => _focused = value);
            updateKeepAlive();
            if (value) {
              if (widget.activateOnFocus) _activate();
              // Direct focus requests (for instance restoring a setting) can
              // bypass the traversal policy. Let any scheduled scroll run first.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_node.hasPrimaryFocus || (Scrollable.maybeOf(context)?.position.isScrollingNotifier.value ?? false)) {
                  return;
                }
                revealClippedTvFocus(_node, fullyHiddenOnly: true);
              });
            }
          },
          onKeyEvent: _onKeyEvent,
          child: MouseRegion(
            cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
              onTapCancel: enabled ? _release : null,
              onTap: enabled
                  ? () {
                      _release();
                      _node.requestFocus();
                      _confirm();
                    }
                  : null,
              onLongPress: hasMenu ? _openMenu : null,
              onSecondaryTap: hasMenu ? _openMenu : null,
              child: AnimatedScale(
                scale: _pressed
                    ? .96
                    : _focused || hover
                    ? 1
                    : .98,
                duration: duration,
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  margin: EdgeInsets.symmetric(vertical: margin),
                  padding: widget._padding ?? EdgeInsets.symmetric(horizontal: inset, vertical: inset - margin),
                  constraints: BoxConstraints(minHeight: layout.controlHeight - 2 * margin, minWidth: layout.compactness > 0 ? 44 : 0),
                  decoration: BoxDecoration(
                    color: widget.backgroundColor ?? (widget.selected ? tokens.accentSoft : tokens.surface),
                    borderRadius: AppRadii.detailControl,
                    boxShadow: _focused ? [BoxShadow(color: tokens.accent.withValues(alpha: .25), blurRadius: 12)] : null,
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: AppRadii.detailControl,
                    color: tokens.accent.withValues(
                      alpha: _pressed
                          ? .18
                          : hover
                          ? .09
                          : 0,
                    ),
                    border: Border.all(
                      color: _focused
                          ? tokens.accent
                          : hover
                          ? tokens.accent.withValues(alpha: .8)
                          : Colors.transparent,
                      width: _focused ? 3 : 2,
                    ),
                  ),
                  // A Text forced to the minimum button height paints its line
                  // at the top. Centre the natural line box, leaving the width
                  // and the layout constraints of cards and rows untouched.
                  child: widget.child is Text
                      ? Align(alignment: AlignmentDirectional.centerStart, widthFactor: 1, heightFactor: 1, child: widget.child)
                      : widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
