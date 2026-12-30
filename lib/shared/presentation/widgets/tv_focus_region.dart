/// Page-owned TV traversal and recovery after asynchronous content replacement.
/// Focus stays within the active page; dialogs retain their own focus scope.
/// Directional scrolling animates only enough to reveal the next control.
/// Recovery prefers an already selected control, so restoring a page cannot
/// activate an unrelated destination whose navigation happens on focus.
/// Root back can reset mounted vertical viewports and restore the active tab;
/// nested routes and dialogs are handled by Navigator before this fallback.
library;

import 'package:flutter/material.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';

import 'tv_destination_action.dart';
import 'tv_focus_traversal.dart';
import 'tv_focusable.dart';
export 'tv_focus_traversal.dart';

class TvFocusRegion extends StatefulWidget {
  const TvFocusRegion({required this.child, super.key});
  final Widget child;

  static bool returnToNavigation() =>
      FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<_TvFocusRegionState>()?._returnToNavigation() ?? false;

  @override
  State<TvFocusRegion> createState() => _TvFocusRegionState();
}

class _TvFocusRegionState extends State<TvFocusRegion> {
  final _scope = FocusScopeNode(debugLabel: 'TV page');
  final _policy = TvPageTraversalPolicy();
  bool _scheduled = false;
  bool _active = false;

  BoxConstraints? _lastBounds;

  void _resize(BoxConstraints bounds) {
    // The usable pane can resize independently of the window and MediaQuery.
    if (_lastBounds != null && bounds != _lastBounds && _scope.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_active || !_scope.hasFocus || _scope.hasPrimaryFocus) return;
        final node = FocusManager.instance.primaryFocus;
        if (node != null) revealClippedTvFocus(node);
      });
    }
    _lastBounds = bounds;
  }

  bool _returnToNavigation() {
    if (!_active) return false;
    final selected = selectedTvNavigationNode(_scope);
    if (selected == null) return false;
    final positions = <ScrollPosition>[];
    void visit(Element element) {
      // Outgoing animations and covered pages retain their own saved offsets.
      if (element.widget case Offstage(offstage: true) || ExcludeFocus(excluding: true)) return;
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (position.axis == Axis.vertical && position.hasPixels && position.pixels > position.minScrollExtent) positions.add(position);
      }
      element.visitChildren(visit);
    }

    context.visitChildElements(visit);
    if (selected.hasFocus && positions.isEmpty) return revealClippedTvFocus(selected, fullyHiddenOnly: true);
    for (final position in positions) {
      position.jumpTo(position.minScrollExtent);
    }
    requestTvFocus(selected, navigationTab: true);
    return true;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_repairFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_repairFocus);
    _scope.dispose();
    super.dispose();
  }

  void _repairFocus() {
    if (!_active || _scheduled || !_scope.hasPrimaryFocus) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !_active || !_scope.hasPrimaryFocus) return;
      final nodes = _scope.traversalDescendants.where(
        (node) =>
            node is! FocusScopeNode &&
            node.context != null &&
            node.context?.findAncestorWidgetOfExactType<EditableText>()?.readOnly != true,
      );
      if (nodes.isNotEmpty) {
        final ordered = _policy.sortDescendants(nodes, _scope);
        final selected = ordered.where((node) => node.context?.findAncestorWidgetOfExactType<TvFocusable>()?.selected ?? false);
        final target = selected.firstOrNull ?? ordered.first;
        requestTvFocus(target, navigationTab: _destination(target) != null);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    if (!TvModeScope.isEnabled(context)) {
      _active = false;
      return widget.child;
    }
    final active = ModalRoute.of(context)?.isCurrent ?? true;
    if (active && !_active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_active) return;
        _scope.requestFocus();
        _repairFocus();
      });
    }
    _active = active;
    _repairFocus();
    final page = FocusScope(
      node: _scope,
      autofocus: active,
      canRequestFocus: active,
      descendantsAreFocusable: active,
      descendantsAreTraversable: active,
      child: TvRemoteShortcuts(
        child: FocusTraversalGroup(policy: _policy, child: widget.child),
      ),
    );
    return LayoutBuilder(
      builder: (_, bounds) {
        _resize(bounds);
        return page;
      },
    );
  }
}

TvDestinationAction? _destination(FocusNode node) => node.context?.findAncestorWidgetOfExactType<TvDestinationAction>();

FocusNode? selectedTvNavigationNode(FocusScopeNode scope) =>
    scope.traversalDescendants.where((node) => _destination(node)?.selected == true).firstOrNull;

/// Left and Right stay in the row within a pane. Up and Down keep the column
/// within a grid. Up from content returns to the active outer tab.
class TvPageTraversalPolicy extends ReadingOrderTraversalPolicy {
  TvPageTraversalPolicy() : this._(_TvTraversalRequest());
  TvPageTraversalPolicy._(this._request) : super(requestFocusCallback: _request.call);
  final _TvTraversalRequest _request;

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    _request.move = (currentNode, direction);
    try {
      final moved = super.inDirection(currentNode, direction);
      if (!_request.blocked) return moved;
      // Flutter records the move before requesting focus. A rejected diagonal
      // must not consume the first press in the opposite direction.
      invalidateScopeData(currentNode.nearestScope!);
      return false;
    } finally {
      _request.move = null;
      _request.blocked = false;
    }
  }
}

class _TvTraversalRequest {
  (FocusNode, TraversalDirection)? move;
  bool blocked = false;

  bool _allowsHorizontalMove(FocusNode origin, FocusNode target) {
    final sourcePane = Scrollable.maybeOf(origin.context!, axis: Axis.vertical);
    final targetPane = Scrollable.maybeOf(target.context!, axis: Axis.vertical);
    if (sourcePane != targetPane) {
      // A card can scroll behind a header or another grid. Only independent
      // side-by-side panes (e.g. filters and results) may cross at different heights.
      if (sourcePane == null || targetPane == null) return false;
      Rect bounds(ScrollableState pane) {
        final box = pane.context.findRenderObject()!;
        return MatrixUtils.transformRect(box.getTransformTo(null), box.paintBounds);
      }

      final a = bounds(sourcePane);
      final b = bounds(targetPane);
      return a.right <= b.left || b.right <= a.left;
    }
    final from = origin.rect;
    final to = target.rect;
    return !from.isEmpty && !to.isEmpty && from.top < to.bottom && to.top < from.bottom;
  }

  bool _allowsVerticalMove(FocusNode origin, FocusNode target) {
    final from = origin.rect;
    final to = target.rect;
    if (!from.isEmpty && !to.isEmpty && from.left < to.right && to.left < from.right) return true;
    // SliverGrid also backs GridView. Poster grids that size each tile to its
    // content use Wrap. Keep exits to filters, navigation and retry actions.
    Widget? grid(FocusNode node) =>
        node.context?.findAncestorWidgetOfExactType<SliverGrid>() ?? node.context?.findAncestorWidgetOfExactType<Wrap>();
    final source = grid(origin);
    return source == null || source != grid(target);
  }

  void call(FocusNode node, {ScrollPositionAlignmentPolicy? alignmentPolicy, double? alignment, Duration? duration, Curve? curve}) {
    final navigationTab = _destination(node) != null;
    if (move case (final origin, final direction)) {
      if (origin.context?.findAncestorWidgetOfExactType<TvFocusable>() != null) {
        blocked = switch (direction) {
          TraversalDirection.left || TraversalDirection.right => !_allowsHorizontalMove(origin, node),
          TraversalDirection.up || TraversalDirection.down => !_allowsVerticalMove(origin, node),
        };
        if (blocked) return;
      }
      final scope = node.nearestScope;
      if (direction == TraversalDirection.up && navigationTab && scope != null && _destination(origin) == null) {
        node = selectedTvNavigationNode(scope) ?? node;
      }
    }
    requestTvFocus(node, alignmentPolicy: alignmentPolicy, alignment: alignment, navigationTab: navigationTab);
  }
}
