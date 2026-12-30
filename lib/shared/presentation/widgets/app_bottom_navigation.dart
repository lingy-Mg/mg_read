/// MgRead 手机底部导航与 TV 顶部导航。
///
/// 手机选中项只改变图标和标签颜色，图形、字重和位置保持不变。
/// 页面提供当前目的地、图标覆盖和长按回调，组件不保存独立选中状态。
/// TV 顶级目的地焦点到达即切换，顶栏在固定内容高度外预留系统安全区。
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:mg_read_motion/mg_read_motion.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/theme/app_tv_theme.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_navigation_extras.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_top_navigation.dart';

/// The app can place an action beside each visible mobile bar without the
/// shared navigation widget depending on the feature that supplies it.
class AppBottomNavigationScope extends InheritedWidget {
  const AppBottomNavigationScope({required this.trailing, required super.child, super.key});

  final Widget? trailing;

  static Widget? trailingOf(BuildContext context) {
    final trailing = context.dependOnInheritedWidgetOfExactType<AppBottomNavigationScope>()?.trailing;
    // Navigator retains covered routes with their tickers disabled.
    return trailing != null && TickerMode.valuesOf(context).enabled ? trailing : null;
  }

  @override
  bool updateShouldNotify(AppBottomNavigationScope oldWidget) => trailing != oldWidget.trailing;
}

/// Shared destinations: floating mobile bar or remote-operable TV app bar.
class AppBottomNavigation extends StatelessWidget implements PreferredSizeWidget {
  /// Creates a navigation bar with one selected destination.
  const AppBottomNavigation({
    required this.selected,
    required this.onSelected,
    this.onLongPressed,
    this.iconOverrides = const <AppNavigationDestination, IconData>{},
    this.height = AppSpacing.bottomNavigationHeight,
    super.key,
  });

  final AppNavigationDestination selected;
  final ValueChanged<AppNavigationDestination> onSelected;
  final ValueChanged<AppNavigationDestination>? onLongPressed;
  final Map<AppNavigationDestination, IconData> iconOverrides;

  final double height;

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    if (TvModeScope.isEnabled(context)) {
      return SafeArea(
        bottom: false,
        child: SizedBox(
          height: height == AppSpacing.bottomNavigationHeight ? TvLayout.of(context).navigationHeight : height,
          child: TvTopNavigation(selected: selected, onSelected: onSelected),
        ),
      );
    }

    final extras = AppNavigationExtras.of(context);
    final hasSelectedExtra = extras.any((entry) => entry.selected);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final trailing = AppBottomNavigationScope.trailingOf(context);
    final bar = SizedBox(
      key: const Key('app-bottom-navigation'),
      width: double.infinity,
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.regular, vertical: AppSpacing.compact),
        child: ClipRRect(
          borderRadius: AppRadii.card,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: DecoratedBox(
              key: const Key('app-bottom-navigation-backdrop'),
              decoration: BoxDecoration(
                color: tokens.surface.withValues(alpha: 0.86),
                border: Border.all(color: tokens.divider, width: .65),
                borderRadius: AppRadii.card,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final destination in AppNavigationDestination.values) ...[
                    for (final item in extras.where((entry) => entry.before == destination))
                      Expanded(
                        key: ValueKey(item.id),
                        child: _AppNavigationItem(
                          destination: destination,
                          extra: item,
                          selected: item.selected,
                          onSelected: (_) => item.onTap(),
                          onLongPressed: null,
                          iconOverride: null,
                        ),
                      ),
                    Expanded(
                      child: _AppNavigationItem(
                        destination: destination,
                        selected: !hasSelectedExtra && destination == selected,
                        onSelected: onSelected,
                        onLongPressed: onLongPressed,
                        iconOverride: iconOverrides[destination],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return SizedBox(
      width: double.infinity,
      height: height,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpacing.bottomNavigationMaxWidth),
          child: Row(
            children: [
              Expanded(child: bar),
              if (trailing != null)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.regular),
                  child: SizedBox.square(dimension: height - AppSpacing.compact * 2, child: trailing),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppNavigationItem extends StatelessWidget {
  final AppNavigationExtra? extra;
  const _AppNavigationItem({
    this.extra,
    required this.destination,
    required this.selected,
    required this.onSelected,
    required this.onLongPressed,
    required this.iconOverride,
  });

  final AppNavigationDestination destination;
  final bool selected;
  final ValueChanged<AppNavigationDestination> onSelected;
  final ValueChanged<AppNavigationDestination>? onLongPressed;
  final IconData? iconOverride;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AppThemeTokens tokens = AppThemeTokens.of(context);
    final data = extra == null
        ? _dataFor(destination)
        : _AppNavigationItemData(label: extra!.label, icon: extra!.icon, opticalOffset: Offset.zero);
    final Color foreground = selected ? tokens.accent : theme.colorScheme.onSurface.withValues(alpha: 0.82);
    final TextStyle labelStyle = (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(height: 1.1);

    return Semantics(
      button: true,
      selected: selected,
      label: data.label,
      child: MotionMaterial(
        color: Colors.transparent,
        child: InkResponse(
          key: ValueKey<String>('app-nav-${extra?.id ?? destination.name}'),
          onTap: () => onSelected(destination),
          onLongPress: onLongPressed == null ? null : () => onLongPressed!(destination),
          radius: AppSpacing.minimumTouchTarget / 2,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          focusColor: tokens.focusRing.withValues(alpha: 0.16),
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: foreground),
            duration: AppMotion.effectiveDuration(context, AppMotion.navigationSelection),
            curve: AppMotion.navigationCurve,
            builder: (context, color, _) {
              final icon = Transform.translate(
                offset: data.opticalOffset,
                child: Icon(iconOverride ?? data.icon, size: AppSpacing.bottomNavigationIconSize, color: color),
              );
              final label = ExcludeSemantics(
                child: Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle.copyWith(color: color),
                ),
              );
              // 常规字号按原图形的视觉中心对齐。放大时先给文字留足一行，只有图标随剩余空间收缩。
              final fontSize = labelStyle.fontSize ?? AppSpacing.bottomNavigationLabelSize;
              if (MediaQuery.textScalerOf(context).scale(fontSize) > AppSpacing.bottomNavigationLabelSize) {
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: FittedBox(fit: BoxFit.scaleDown, child: icon),
                    ),
                    const SizedBox(height: AppSpacing.unit / 2),
                    label,
                  ],
                );
              }
              return Stack(
                children: [
                  Align(alignment: const Alignment(0, AppMotion.bottomNavigationIconAlignmentY), child: icon),
                  Align(alignment: const Alignment(0, AppMotion.bottomNavigationLabelAlignmentY), child: label),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  _AppNavigationItemData _dataFor(AppNavigationDestination value) {
    return switch (value) {
      AppNavigationDestination.home => const _AppNavigationItemData(label: '首页', icon: Icons.home_outlined, opticalOffset: Offset(0, 0.25)),
      AppNavigationDestination.discover => const _AppNavigationItemData(
        label: '发现',
        icon: Icons.explore_outlined,
        opticalOffset: Offset(0, -0.25),
      ),
      AppNavigationDestination.profile => const _AppNavigationItemData(
        label: '我的',
        icon: Icons.person_outline_rounded,
        opticalOffset: Offset(0, -0.75),
      ),
    };
  }
}

class _AppNavigationItemData {
  const _AppNavigationItemData({required this.label, required this.icon, required this.opticalOffset});

  final String label;
  final IconData icon;
  final Offset opticalOffset;
}
