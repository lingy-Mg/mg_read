/// Regression for content aligned under an inactive source tab and root reset.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/tv_source_navigation_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focus_region.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';
import 'package:mg_read/shared/presentation/widgets/tv_top_navigation.dart';

void main() {
  testWidgets('back after browsing the tab strip returns to the current tab before offering exit', (tester) async {
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: TvModeScope(
          enabled: true,
          onChanged: (_) {},
          child: TvSourceNavigationScope(
            sourceId: 'show',
            target: null,
            showContent: false,
            entries: [for (var i = 0; i < 20; i++) TvSourceNavigationEntry(label: '分类 $i', target: 'tab-$i')],
            onSelected: (_) => changed++,
            child: TvFocusRegion(
              child: Scaffold(
                body: TvTopNavigation(selected: AppNavigationDestination.home, onSelected: (_) => changed++),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    await tester.drag(find.byKey(const Key('tv-outer-navigation')), const Offset(-360, 0));
    await tester.pumpAndSettle();
    expect(find.text('首页').hitTestable(), findsNothing);
    expect(TvFocusRegion.returnToNavigation(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('首页').hitTestable(), findsOneWidget);
    expect(FocusManager.instance.primaryFocus, same(focus));
    expect(changed, 0);
    expect(TvFocusRegion.returnToNavigation(), isFalse);
  });

  testWidgets('rotating or resizing the page reveals a clipped control without activating another', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final target = FocusNode();
    addTearDown(target.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: TvModeScope(
          enabled: true,
          onChanged: (_) {},
          child: TvFocusRegion(
            child: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const SizedBox(height: 650),
                    TvFocusable(autofocus: true, focusNode: target, onPressed: () => opened++, child: const Text('当前节目')),
                    const SizedBox(height: 160),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(target.hasFocus, isTrue);
    await tester.binding.setSurfaceSize(const Size(900, 360));
    await tester.pumpAndSettle();
    expect(target.hasFocus, isTrue);
    expect(find.text('当前节目').hitTestable(), findsOneWidget);
    expect(opened, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(opened, 1);
  });

  testWidgets('Left stays on a single right-aligned item, Up returns to Home and back resets the scroll', (tester) async {
    final scroll = ScrollController();
    final home = FocusNode();
    final content = FocusNode();
    addTearDown(scroll.dispose);
    addTearDown(home.dispose);
    addTearDown(content.dispose);
    var sourceSelections = 0;
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: TvModeScope(
          onChanged: (_) async {},
          enabled: true,
          child: TvSourceNavigationScope(
            sourceId: 'sakura',
            target: null,
            showContent: false,
            entries: const [TvSourceNavigationEntry(label: '樱花动漫', target: null)],
            onSelected: (_) => sourceSelections++,
            child: TvFocusRegion(
              child: Scaffold(
                body: Column(
                  children: [
                    TvTopNavigation(
                      selected: AppNavigationDestination.home,
                      homeFocusNode: home,
                      onHomeReselected: () => refreshes++,
                      onSelected: (_) {},
                    ),
                    Expanded(
                      child: ListView(
                        controller: scroll,
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: TvFocusable(focusNode: content, onPressed: () {}, child: const Text('内容')),
                          ),
                          for (var i = 0; i < 25; i++)
                            SizedBox(
                              height: 100,
                              child: TvFocusable(onPressed: () {}, child: Text('内容 $i')),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    content.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(content.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(home.hasFocus, isTrue);
    expect(sourceSelections, 0);
    expect(refreshes, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    content.requestFocus();
    await tester.pumpAndSettle();
    scroll.jumpTo(900);
    await tester.pumpAndSettle();
    expect(TvFocusRegion.returnToNavigation(), isTrue);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(home.hasFocus, isTrue);
    expect(TvFocusRegion.returnToNavigation(), isFalse);
    expect(sourceSelections, 0);
    expect(refreshes, 1);
  });
}
