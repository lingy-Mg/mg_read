/// Route-local touch, trackpad and keyboard navigation for TV destinations.
/// Owns only a pending horizontal drag; selection, source loading and routing
/// remain caller-owned. Uses the same order as TvTopNavigation, without wrapping.
/// Nested horizontal controls and vertical scrollables win their gesture arenas.
/// Covered routes, cancelled drags and dependency changes discard pending input.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../app_navigation_destination.dart';
import '../tv_mode_scope.dart';
import '../tv_source_navigation_scope.dart';
import 'tv_destination_action.dart';

class TvTabSwipeNavigation extends StatefulWidget {
  const TvTabSwipeNavigation({required this.selected, required this.onSelected, required this.child, super.key});

  final AppNavigationDestination selected;
  final ValueChanged<AppNavigationDestination> onSelected;
  final Widget child;

  @override
  State<TvTabSwipeNavigation> createState() => _TvTabSwipeNavigationState();
}

class _TvTabSwipeNavigationState extends State<TvTabSwipeNavigation> {
  Offset _pan = Offset.zero;
  final _contacts = <int>{};
  bool _cancelled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cancelled = true;
  }

  @override
  void didUpdateWidget(TvTabSwipeNavigation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) _cancelled = true;
  }

  void _start() {
    _cancelled = false;
    _pan = Offset.zero;
  }

  void _finish(DragEndDetails details, TvSourceNavigationScope? source) {
    // A slow vertical scroll with some horizontal drift, a pinch and a
    // two-finger touchscreen gesture must never change the selected source.
    final distance = _pan.dx;
    if (_cancelled || distance.abs() < _pan.dy.abs() * 1.5) return;
    final velocity = details.primaryVelocity ?? 0;
    final isFling = distance.abs() >= 24 && velocity.abs() >= 600 && distance.sign == velocity.sign;
    if (distance.abs() < 64 && !isFling) return;
    _move(distance < 0 ? 1 : -1, source);
  }

  void _move(int step, TvSourceNavigationScope? source) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final entries = source?.entries ?? const <TvSourceNavigationEntry>[];
    final destinations = [
      AppNavigationDestination.home,
      for (final _ in entries) AppNavigationDestination.discover,
      AppNavigationDestination.discover,
      AppNavigationDestination.profile,
    ];
    final int current;
    if (widget.selected == AppNavigationDestination.discover && source?.showContent == true) {
      final entry = entries.indexWhere((entry) => entry.target == source!.target);
      if (entry < 0) return;
      current = entry + 1;
    } else {
      current = destinations.lastIndexOf(widget.selected);
    }
    final next = current + step;
    if (next < 0 || next >= destinations.length) return;
    if (next > 0 && next <= entries.length) {
      source!.onSelected(entries[next - 1].target);
    } else {
      final destination = destinations[next];
      TvNavigationHandoff.request(context, destination);
      widget.onSelected(destination);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = TvModeScope.isEnabled(context);
    final source = TvSourceNavigationScope.maybeOf(context);
    return CallbackShortcuts(
      bindings: {
        if (enabled) ...{
          const SingleActivator(LogicalKeyboardKey.tab, control: true, includeRepeats: false): () => _move(1, source),
          const SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true, includeRepeats: false): () => _move(-1, source),
        },
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
          PointerDeviceKind.trackpad,
        },
        onHorizontalDragEnd: enabled ? (details) => _finish(details, source) : null,
        // Only act when the horizontal recognizer wins. Raw events retain
        // both axes and the trackpad scale, which drag callbacks discard.
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (_contacts.isEmpty) _start();
            _contacts.add(event.pointer);
            if (_contacts.length > 1) _cancelled = true;
          },
          onPointerMove: (event) => _pan += event.delta,
          onPointerUp: (event) => _contacts.remove(event.pointer),
          onPointerCancel: (event) {
            _contacts.remove(event.pointer);
            _cancelled = true;
          },
          onPointerPanZoomStart: (_) => _start(),
          onPointerPanZoomUpdate: (event) {
            _pan = event.pan;
            if (event.scale != 1 || event.rotation != 0) _cancelled = true;
          },
          child: widget.child,
        ),
      ),
    );
  }
}
