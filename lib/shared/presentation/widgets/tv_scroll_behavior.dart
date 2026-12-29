/// TV mouse input for scrolling surfaces. Keep the host's physics, scrollbars
/// and motion settings. Text fields own their drag gestures for selection.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TvScrollBehavior extends MaterialScrollBehavior {
  const TvScrollBehavior._(this._host);
  final ScrollBehavior _host;

  static TvScrollBehavior of(BuildContext context) {
    final host = ScrollConfiguration.of(context);
    return host is TvScrollBehavior ? host : TvScrollBehavior._(host);
  }

  @override
  bool shouldNotify(TvScrollBehavior oldDelegate) => oldDelegate._host != _host;

  @override
  Set<PointerDeviceKind> get dragDevices => _host.dragDevices;

  @override
  Set<LogicalKeyboardKey> get pointerAxisModifiers => _host.pointerAxisModifiers;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => _host.getScrollPhysics(context);

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) =>
      _host.buildOverscrollIndicator(context, child, details);

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    final controller = details.controller;
    if (controller != null && controller is! PageController && context.findAncestorWidgetOfExactType<EditableText>() == null) {
      child = _TvMouseScroll(
        controller: controller,
        direction: details.direction,
        nativeDrag: ScrollConfiguration.of(context).dragDevices.contains(PointerDeviceKind.mouse),
        child: child,
      );
    }
    return _host.buildScrollbar(context, child, details);
  }
}

class _TvMouseScroll extends StatefulWidget {
  const _TvMouseScroll({required this.controller, required this.direction, required this.nativeDrag, required this.child});
  final ScrollController controller;
  final AxisDirection direction;
  final bool nativeDrag;
  final Widget child;

  @override
  State<_TvMouseScroll> createState() => _TvMouseScrollState();
}

class _TvMouseScrollState extends State<_TvMouseScroll> {
  Drag? _drag;

  ScrollPosition? get _position {
    final position = widget.controller.positions.singleOrNull;
    if (position == null || !position.hasContentDimensions || !position.physics.shouldAcceptUserOffset(position)) return null;
    return position;
  }

  // Ignore non-scrollable children before the arena resolves, so a short
  // embedded list does not steal a drag from its scrollable parent.
  bool _accepts(int buttons) => buttons == kPrimaryMouseButton && _position != null;

  void _configure(DragGestureRecognizer gesture) {
    gesture.onStart = (details) => _drag = _position?.drag(details, () => _drag = null);
    gesture.onUpdate = (details) => _drag?.update(details);
    gesture.onEnd = (details) => _drag?.end(details);
    gesture.onCancel = () => _drag?.cancel();
  }

  // Use the gesture arena for drags and the signal resolver for wheel ticks.
  // At either edge, leave the wheel for a vertical parent instead.
  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.kind != PointerDeviceKind.mouse || event.scrollDelta.dx != 0) return;
    final position = _position;
    if (position == null) return;
    final delta = axisDirectionIsReversed(widget.direction) ? -event.scrollDelta.dy : event.scrollDelta.dy;
    if (delta == 0 || (delta > 0 ? position.extentAfter : position.extentBefore) == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      position.pointerScroll(delta);
      event.respond(allowPlatformDefault: false);
    });
  }

  @override
  void dispose() {
    _drag?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final horizontal = axisDirectionToAxis(widget.direction) == Axis.horizontal;
    Widget child = widget.child;
    if (!widget.nativeDrag) {
      const mouse = {PointerDeviceKind.mouse};
      child = RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          if (horizontal)
            HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
              () => HorizontalDragGestureRecognizer(supportedDevices: mouse, allowedButtonsFilter: _accepts),
              _configure,
            )
          else
            VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
              () => VerticalDragGestureRecognizer(supportedDevices: mouse, allowedButtonsFilter: _accepts),
              _configure,
            ),
        },
        child: child,
      );
    }
    return horizontal ? Listener(onPointerSignal: _wheel, child: child) : child;
  }
}
