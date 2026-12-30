/// 底部导航选中态、连续切换与无动画模式的行为验证。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';

void main() {
  testWidgets('selection changes only icon and label colors on a shared translucent bar', (tester) async {
    await _mount(tester);
    final bar = find.byKey(const Key('app-bottom-navigation'));
    final backdrop = find.byKey(const Key('app-bottom-navigation-backdrop'));
    final decoration = tester.widget<DecoratedBox>(backdrop).decoration as BoxDecoration;

    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(tester.getRect(bar).width, lessThanOrEqualTo(AppSpacing.bottomNavigationMaxWidth));
    expect(tester.getRect(bar).bottom, closeTo(tester.getRect(find.byType(Scaffold)).bottom, 0.1));
    expect(decoration.gradient, isNull);
    expect(decoration.color!.a, lessThan(1));
    expect(decoration.borderRadius, AppRadii.card);
    _expectSelection(tester, AppNavigationDestination.home);

    final initial = _appearanceWithoutColors(tester);
    for (final destination in AppNavigationDestination.values.skip(1)) {
      await tester.tap(_item(destination));
      await tester.pump();
      await tester.pump(AppMotion.navigationSelection ~/ 2);
      expect(find.byKey(const Key('app-bottom-navigation-moving-indicator')), findsNothing);
      expect(_appearanceWithoutColors(tester), initial);
      await tester.pumpAndSettle();
      _expectSelection(tester, destination);
      expect(_appearanceWithoutColors(tester), initial);
    }
  });

  testWidgets('rapid selection follows the latest destination and releases active feedback', (tester) async {
    await _mount(tester);
    await tester.tap(_item(AppNavigationDestination.profile));
    await tester.pump();
    await tester.pump(AppMotion.navigationSelection ~/ 2);
    await tester.tap(_item(AppNavigationDestination.discover));
    await tester.pumpAndSettle();
    _expectSelection(tester, AppNavigationDestination.discover);

    await tester.tap(_item(AppNavigationDestination.home));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('reduced motion applies both colors immediately', (tester) async {
    await _mount(tester, disableAnimations: true);
    await tester.tap(_item(AppNavigationDestination.discover));
    await tester.pump();
    _expectSelection(tester, AppNavigationDestination.discover);
  });

  testWidgets('enlarged destination labels stay below icons and keep the whole tab tappable', (tester) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _mount(tester, scale: 2);
    for (final destination in AppNavigationDestination.values) {
      final icon = tester.getRect(_icon(destination));
      final label = tester.getRect(_label(destination));
      expect(label.top, greaterThan(icon.bottom));
      expect(label.bottom, lessThanOrEqualTo(tester.getRect(_item(destination)).bottom));
      await tester.tapAt(label.center);
      await tester.pumpAndSettle();
      _expectSelection(tester, destination);
    }
  });
}

Future<void> _mount(WidgetTester tester, {bool disableAnimations = false, double scale = 1}) async {
  var selected = AppNavigationDestination.home;
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations, textScaler: TextScaler.linear(scale)),
        child: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            bottomNavigationBar: AppBottomNavigation(
              selected: selected,
              onSelected: (destination) => setState(() => selected = destination),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _item(AppNavigationDestination destination) => find.byKey(Key('app-nav-${destination.name}'));
Finder _icon(AppNavigationDestination destination) => find.descendant(of: _item(destination), matching: find.byType(Icon));
Finder _label(AppNavigationDestination destination) => find.descendant(of: _item(destination), matching: find.byType(Text));

void _expectSelection(WidgetTester tester, AppNavigationDestination selected) {
  final context = tester.element(_item(selected));
  final active = AppThemeTokens.of(context).accent;
  final inactive = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.82);
  expect(find.byKey(const Key('app-bottom-navigation-moving-indicator')), findsNothing);
  for (final destination in AppNavigationDestination.values) {
    final color = destination == selected ? active : inactive;
    expect(tester.widget<Icon>(_icon(destination)).color, color);
    expect(tester.widget<Text>(_label(destination)).style?.color, color);
  }
}

List<Record> _appearanceWithoutColors(WidgetTester tester) {
  return [
    for (final destination in AppNavigationDestination.values)
      (
        tester.widget<Icon>(_icon(destination)).icon,
        tester.getRect(_icon(destination)),
        tester.widget<Text>(_label(destination)).data,
        tester.getRect(_label(destination)),
        tester.widget<Text>(_label(destination)).style?.copyWith(color: Colors.transparent),
      ),
  ];
}
