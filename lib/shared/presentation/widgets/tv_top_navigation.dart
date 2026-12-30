/// One outer TV bar for library, source content, discovery and settings.
/// Source tabs come from the root scope, never from hard-coded movie/series
/// categories. Pointer drags scroll the bar without changing remote focus.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';

import '../app_navigation_destination.dart';
import '../tv_source_navigation_scope.dart';
import 'tv_destination_action.dart';
import 'tv_focus_traversal.dart';
import 'tv_focusable.dart';

class TvTopNavigation extends StatelessWidget {
  const TvTopNavigation({
    required this.selected,
    required this.onSelected,
    this.homeFocusNode,
    this.onHomeSelected,
    this.onHomeReselected,
    this.homeSelected,
    this.autofocus = true,
    super.key,
  });
  final AppNavigationDestination selected;
  final ValueChanged<AppNavigationDestination> onSelected;
  final FocusNode? homeFocusNode;
  final bool autofocus;
  final VoidCallback? onHomeSelected;
  final VoidCallback? onHomeReselected;
  final bool? homeSelected;

  @override
  Widget build(BuildContext context) {
    final source = TvSourceNavigationScope.maybeOf(context);
    final layout = TvLayout.of(context);
    final gap = 12 - 6 * layout.compactness;
    Widget destination(AppNavigationDestination value, String label) {
      final active = value == AppNavigationDestination.home && homeSelected != null
          ? homeSelected!
          : value == selected && (value != AppNavigationDestination.discover || source?.showContent != true);
      final tab = TvDestinationAction(
        key: Key('app-nav-${value.name}'),
        destination: value,
        current: selected,
        selected: active,
        autofocus: autofocus && active,
        focusNode: value == AppNavigationDestination.home ? homeFocusNode : null,
        onReselected: value == AppNavigationDestination.home ? onHomeReselected : null,
        onPressed: () {
          if (value == AppNavigationDestination.home && onHomeSelected != null) {
            onHomeSelected!();
          } else if (!active) {
            onSelected(value);
          }
        },
        child: Text(label, style: Theme.of(context).textTheme.titleLarge),
      );
      // At either end, page-wide traversal can pick a control diagonally below the strip.
      final rtl = Directionality.of(context) == TextDirection.rtl;
      final outward = switch (value) {
        AppNavigationDestination.home => rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
        AppNavigationDestination.profile => rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight,
        AppNavigationDestination.discover => null,
      };
      if (outward == null) return tab;
      return Shortcuts(shortcuts: {SingleActivator(outward): Intent.doNothing}, child: tab);
    }

    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < 600 ? 8 : 2 * gap),
        child: Row(
          children: [
            if (MediaQuery.sizeOf(context).width >= 900 && MediaQuery.sizeOf(context).height >= 600) ...[
              Text('MgRead TV', style: Theme.of(context).textTheme.headlineSmall),
              SizedBox(width: 2 * gap),
            ],
            Expanded(
              child: _TabStrip(
                child: Row(
                  // Keep one direct child per entry so focus can measure the
                  // next two tabs, including their actual inter-item spacing.
                  spacing: gap,
                  children: [
                    destination(AppNavigationDestination.home, '首页'),
                    if (source?.entries.isEmpty == true && (source!.loading || source.onRetry != null)) ...[
                      if (source.loading)
                        const Text('正在加载分类…', key: Key('tv-navigation-loading'))
                      else
                        TvFocusable(onPressed: source.onRetry, child: const Text('分类加载失败，重试')),
                    ],
                    for (final entry in source?.entries ?? const <TvSourceNavigationEntry>[]) ...[
                      TvDestinationAction(
                        key: ValueKey<Object>(('tv-source-tab', source!.sourceId, entry.target)),
                        navigationId: (source.sourceId, entry.target),
                        destination: AppNavigationDestination.discover,
                        current: selected,
                        selected: selected == AppNavigationDestination.discover && source.showContent && source.target == entry.target,
                        autofocus:
                            autofocus &&
                            selected == AppNavigationDestination.discover &&
                            source.showContent &&
                            source.target == entry.target,
                        onPressed: () => source.onSelected(entry.target),
                        onReselected: source.onRefresh,
                        child: Text(entry.label, style: Theme.of(context).textTheme.titleLarge),
                      ),
                    ],
                    destination(AppNavigationDestination.discover, '发现'),
                    destination(AppNavigationDestination.profile, '设置'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabStrip extends StatefulWidget {
  const _TabStrip({required this.child});
  final Widget child;

  @override
  State<_TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<_TabStrip> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _resize(ScrollMetricsNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.horizontal) return false;
    // Only geometry changes should restore a clipped tab. Manual scrolling
    // must not snap back to the remote's previous focus.
    final focused = FocusManager.instance.primaryFocus;
    if (focused != null && focused.context?.findAncestorStateOfType<_TabStripState>() == this) {
      revealClippedTvFocus(focused);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: _resize,
      child: ScrollConfiguration(
        behavior: behavior.copyWith(dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse, PointerDeviceKind.trackpad}),
        child: SingleChildScrollView(
          key: const Key('tv-outer-navigation'),
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          // A pan over a fully visible strip must not switch the page below.
          physics: const AlwaysScrollableScrollPhysics(),
          child: widget.child,
        ),
      ),
    );
  }
}
