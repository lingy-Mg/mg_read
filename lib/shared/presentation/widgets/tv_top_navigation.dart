/// One outer TV bar for library, source content, discovery and settings.
/// Source tabs come from the root scope, never from hard-coded movie/series
/// categories. Pointer drags scroll the bar without changing remote focus.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../app_navigation_destination.dart';
import '../motion/app_motion.dart';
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
    Widget destination(AppNavigationDestination value, String label) {
      final active = value == AppNavigationDestination.home && homeSelected != null
          ? homeSelected!
          : value == selected && (value != AppNavigationDestination.discover || source?.showContent != true);
      return TvDestinationAction(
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
    }

    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < 600 ? 8 : 24),
        child: Row(
          children: [
            if (MediaQuery.sizeOf(context).width >= 900) ...[
              Text('MgRead TV', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(width: 24),
            ],
            Expanded(
              child: _TabStrip(
                child: Row(
                  children: [
                    destination(AppNavigationDestination.home, '首页'),
                    if (source?.entries.isEmpty == true && (source!.loading || source.onRetry != null)) ...[
                      const SizedBox(width: 12),
                      if (source.loading)
                        const Text('正在加载分类…', key: Key('tv-navigation-loading'))
                      else
                        TvFocusable(onPressed: source.onRetry, child: const Text('分类加载失败，重试')),
                    ],
                    for (final entry in source?.entries ?? const <TvSourceNavigationEntry>[]) ...[
                      const SizedBox(width: 12),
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
                    const SizedBox(width: 12),
                    destination(AppNavigationDestination.discover, '发现'),
                    const SizedBox(width: 12),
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

/// The arrow buttons scroll without taking remote focus or selecting a tab.
/// Keep both slots stable to preserve the scroll position when the row fits.
class _TabStrip extends StatefulWidget {
  const _TabStrip({required this.child});
  final Widget child;

  @override
  State<_TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<_TabStrip> {
  static const double _buttonWidth = 44;
  final _scroll = ScrollController();
  bool _overflow = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetricsNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.horizontal) return false;
    // Compare against the width without buttons, including when resizing.
    final overflow = event.metrics.maxScrollExtent > (_overflow ? 2 * _buttonWidth : 0) + .5;
    if (overflow != _overflow) {
      setState(() => _overflow = overflow);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_overflow) return;
        final focused = FocusManager.instance.primaryFocus;
        if (focused != null && focused.context?.findAncestorStateOfType<_TabStripState>() == this) {
          revealClippedTvFocus(focused);
        }
      });
    }
    return false;
  }

  void _page(bool forward) {
    final p = _scroll.position;
    final target = (p.pixels + (forward ? .8 : -.8) * p.viewportDimension).clamp(p.minScrollExtent, p.maxScrollExtent);
    final duration = AppMotion.effectiveDuration(context, AppMotion.short);
    if (duration == Duration.zero) {
      p.jumpTo(target);
    } else {
      p.animateTo(target, duration: duration, curve: AppMotion.navigationCurve);
    }
  }

  Widget _button(bool forward) => SizedBox(
    width: _overflow ? _buttonWidth : 0,
    child: !_overflow
        ? null
        : ExcludeFocus(
            child: ListenableBuilder(
              listenable: _scroll,
              builder: (context, _) {
                final available =
                    _scroll.hasClients &&
                    _scroll.position.hasContentDimensions &&
                    (forward ? _scroll.position.extentAfter : _scroll.position.extentBefore) > .5;
                return IconButton(
                  key: Key(forward ? 'tv-tabs-next' : 'tv-tabs-previous'),
                  tooltip: forward ? '向后浏览分类' : '向前浏览分类',
                  onPressed: available ? () => _page(forward) : null,
                  icon: Icon(forward ? Icons.chevron_right_rounded : Icons.chevron_left_rounded),
                );
              },
            ),
          ),
  );

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    return Row(
      children: [
        _button(false),
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _measure,
            child: ScrollConfiguration(
              behavior: behavior.copyWith(dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse, PointerDeviceKind.trackpad}),
              child: SingleChildScrollView(
                key: const Key('tv-outer-navigation'),
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                // Even when every tab fits, horizontal gestures belong to the
                // strip. Otherwise a two-finger pan switches the page below.
                physics: const AlwaysScrollableScrollPhysics(),
                child: widget.child,
              ),
            ),
          ),
        ),
        _button(true),
      ],
    );
  }
}
