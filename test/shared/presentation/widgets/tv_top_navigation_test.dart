/// Verifies TV navigation respects safe areas and keeps tab drags local.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/motion/app_motion_scope.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/tv_source_navigation_scope.dart';
import 'package:mg_read/shared/presentation/widgets/app_bottom_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/tv_tab_swipe_navigation.dart';
import 'package:mg_read/shared/presentation/widgets/tv_top_navigation.dart';

void main() {
  const systemPadding = EdgeInsets.fromLTRB(24, 32, 24, 16);

  Widget host(Widget child) => MaterialApp(
    theme: AppTheme.dark(),
    home: MediaQuery(
      data: const MediaQueryData(padding: systemPadding, viewPadding: systemPadding),
      child: TvModeScope(enabled: true, onChanged: (_) {}, child: child),
    ),
  );

  testWidgets('a fully visible tab strip keeps touch and trackpad swipes local', (tester) async {
    final selections = <AppNavigationDestination>[];
    await tester.pumpWidget(
      host(
        TvTabSwipeNavigation(
          selected: AppNavigationDestination.home,
          onSelected: selections.add,
          child: Scaffold(
            appBar: AppBottomNavigation(selected: AppNavigationDestination.home, onSelected: selections.add),
            body: const ColoredBox(key: Key('content'), color: Colors.transparent, child: SizedBox.expand()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tabs = find.byKey(const Key('tv-outer-navigation'));
    await tester.drag(tabs, const Offset(-140, 0));
    await tester.pumpAndSettle();
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    final point = tester.getCenter(tabs);
    await pad.panZoomStart(point);
    await pad.panZoomUpdate(point, pan: const Offset(-48, 0));
    await pad.panZoomUpdate(point, pan: const Offset(-170, 0));
    await pad.up();
    await tester.pumpAndSettle();
    expect(selections, isEmpty);
    await tester.drag(find.byKey(const Key('content')), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(selections, [AppNavigationDestination.discover]);
  });

  for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
    testWidgets('$kind drags scroll the TV tabs without selecting until tapped', (tester) async {
      const selected = AppNavigationDestination.profile;
      final selections = <Object?>[];
      await tester.pumpWidget(
        host(
          TvSourceNavigationScope(
            sourceId: 'audio',
            target: null,
            showContent: false,
            entries: [for (var i = 0; i < 16; i++) TvSourceNavigationEntry(label: '分类 $i', target: 'tab-$i')],
            onSelected: selections.add,
            child: TvTabSwipeNavigation(
              selected: selected,
              onSelected: selections.add,
              child: Scaffold(
                appBar: AppBottomNavigation(selected: selected, onSelected: selections.add),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tab = find.text('分类 13');
      final focus = FocusManager.instance.primaryFocus;
      final start = tester.getCenter(tab);
      await tester.drag(tab, const Offset(220, 0), kind: kind);
      await tester.pumpAndSettle();
      expect(tester.getCenter(tab).dx, greaterThan(start.dx + 100));
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(selections, isEmpty);

      await tester.tap(tab, kind: kind);
      await tester.pumpAndSettle();
      expect(selections, ['tab-13']);
    });
  }

  testWidgets('two-finger browsing leaves the current TV tab alone without arrow controls', (tester) async {
    final selections = <Object?>[];
    await tester.pumpWidget(
      host(
        TvSourceNavigationScope(
          sourceId: 'audio',
          target: null,
          showContent: false,
          entries: [for (var i = 0; i < 16; i++) TvSourceNavigationEntry(label: '分类 $i', target: 'tab-$i')],
          onSelected: selections.add,
          child: TvTabSwipeNavigation(
            selected: AppNavigationDestination.home,
            onSelected: selections.add,
            child: Scaffold(
              appBar: AppBottomNavigation(selected: AppNavigationDestination.home, onSelected: selections.add),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    final tabs = find.byKey(const Key('tv-outer-navigation'));
    final controller = tester.widget<SingleChildScrollView>(tabs).controller!;
    expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    final pointer = tester.getCenter(tabs);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(pointer);
    await pad.panZoomUpdate(pointer, pan: const Offset(-40, 0));
    await pad.panZoomUpdate(pointer, pan: const Offset(-180, 0));
    await pad.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(80));
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(selections, isEmpty);
    await tester.binding.setSurfaceSize(const Size(3200, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
    expect(FocusManager.instance.primaryFocus, same(focus));
  });

  for (final disabled in [false, true]) {
    testWidgets('activating the rightmost visible tab reveals two more, motion disabled=$disabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final selections = <Object?>[];
      final entries = [for (int i = 0; i < 14; i++) TvSourceNavigationEntry(label: i.isEven ? '栏目 $i' : '每周更新 $i', target: 'tab-$i')];
      await tester.pumpWidget(
        host(
          AppMotionScope(
            disabled: disabled,
            child: TvRemoteShortcuts(
              child: TvSourceNavigationScope(
                sourceId: 'video',
                target: null,
                showContent: false,
                entries: entries,
                onSelected: selections.add,
                child: Scaffold(
                  appBar: AppBottomNavigation(selected: AppNavigationDestination.home, onSelected: selections.add),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final strip = find.byKey(const Key('tv-outer-navigation'));
      final viewport = tester.getRect(strip);
      final scroll = tester.widget<SingleChildScrollView>(strip).controller!;
      Finder tab(int index) => find.byKey(ValueKey<Object>(('tv-source-tab', 'video', 'tab-$index')));
      bool fullyVisible(Finder item) {
        final rect = tester.getRect(item);
        return rect.left >= viewport.left - .5 && rect.right <= viewport.right + .5;
      }

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      var edge = 0;
      while (fullyVisible(tab(edge + 1))) {
        await press(LogicalKeyboardKey.arrowRight);
        expect(scroll.offset, 0, reason: 'A complete next tab is still visible.');
        edge++;
      }
      expect(edge, greaterThan(0));
      await press(LogicalKeyboardKey.arrowRight);
      expect(selections, [for (var i = 0; i <= edge; i++) 'tab-$i']);
      for (var i = edge; i <= edge + 2; i++) {
        expect(fullyVisible(tab(i)), isTrue, reason: 'Tab $i at the right edge');
      }
      expect(tester.getRect(tab(edge + 2)).right, closeTo(viewport.right, .5));
      final after = scroll.offset;
      await press(LogicalKeyboardKey.arrowRight);
      expect(scroll.offset, closeTo(after, .5));
      for (var i = edge + 2; i < entries.length; i++) {
        await press(LogicalKeyboardKey.arrowRight);
        expect(selections.last, 'tab-$i');
        expect(fullyVisible(tab(i)), isTrue);
      }
      final discover = find.byKey(const Key('app-nav-discover'));
      final settings = find.byKey(const Key('app-nav-profile'));
      expect(fullyVisible(discover), isTrue);
      await press(LogicalKeyboardKey.arrowRight);
      expect(fullyVisible(settings), isTrue);
      await press(LogicalKeyboardKey.arrowRight);
      final atEnd = scroll.offset;
      expect(atEnd, closeTo(scroll.position.maxScrollExtent, .5));
      await press(LogicalKeyboardKey.arrowRight);
      expect(scroll.offset, closeTo(atEnd, .5));
      expect(selections.last, AppNavigationDestination.profile);
      for (var i = entries.length - 1; i >= 0; i--) {
        if (i == entries.length - 1) await press(LogicalKeyboardKey.arrowLeft);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(fullyVisible(tab(i)), isTrue);
      }
    });
  }

  testWidgets('desktop hover and wheel browse tabs without navigation even with motion disabled', (tester) async {
    final selections = <Object?>[];
    await tester.pumpWidget(
      host(
        AppMotionScope(
          disabled: true,
          child: TvRemoteShortcuts(
            child: TvSourceNavigationScope(
              sourceId: 'audio',
              target: null,
              showContent: false,
              entries: [for (var i = 0; i < 16; i++) TvSourceNavigationEntry(label: '分类 $i', target: 'tab-$i')],
              onSelected: selections.add,
              child: Scaffold(
                appBar: AppBottomNavigation(selected: AppNavigationDestination.home, onSelected: selections.add),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    final tab = find.text('分类 3');
    final before = tester.getCenter(tab);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(30, 350));
    await mouse.moveTo(before);
    await tester.pumpAndSettle();
    await tester.sendEventToBinding(PointerScrollEvent(position: before, scrollDelta: const Offset(0, 120)));
    await tester.pumpAndSettle();
    expect(tester.getCenter(tab).dx, lessThan(before.dx - 100));
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(selections, isEmpty);
    await mouse.down(tester.getCenter(tab));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(selections, ['tab-3']);
    await mouse.removePointer();
  });

  testWidgets('TV app bar clears the status bar and reserves its full content height', (tester) async {
    await tester.pumpWidget(
      host(
        Scaffold(
          appBar: AppBottomNavigation(selected: AppNavigationDestination.profile, onSelected: (_) {}),
          body: const SizedBox.expand(key: Key('body')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final home = tester.getRect(find.byKey(const Key('app-nav-home')));
    final profile = tester.getRect(find.byKey(const Key('app-nav-profile')));
    expect(home.top, greaterThanOrEqualTo(systemPadding.top));
    expect(profile.top, greaterThanOrEqualTo(systemPadding.top));
    expect(find.byKey(const Key('app-nav-search')), findsNothing);
    expect(home.left, greaterThanOrEqualTo(systemPadding.left));
    expect(tester.getRect(find.byKey(const Key('body'))).top, systemPadding.top + AppSpacing.bottomNavigationHeight);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV library navigation consumes an outer safe area only once', (tester) async {
    await tester.pumpWidget(
      host(
        Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                SizedBox(
                  height: AppSpacing.bottomNavigationHeight,
                  child: TvTopNavigation(selected: AppNavigationDestination.home, onSelected: (_) {}),
                ),
                const Expanded(child: SizedBox.expand(key: Key('body'))),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getRect(find.byType(TvTopNavigation)).top, systemPadding.top);
    expect(tester.getRect(find.byKey(const Key('body'))).top, systemPadding.top + AppSpacing.bottomNavigationHeight);
    expect(tester.takeException(), isNull);
  });
}
