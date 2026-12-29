/// TV pointer input for nested shelves, pages and text editing.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/motion/app_motion_scope.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

void main() {
  for (final lazy in [false, true]) {
    testWidgets('a remote reveals the scrolled-away focus before opening it, lazy=$lazy', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var opened = 0;
      var menus = 0;
      Widget card(int index) => SizedBox(
        height: 72,
        child: TvFocusable(autofocus: index == 0, onPressed: () => opened++, onMore: () => menus++, child: Text('节目 $index')),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          builder: (_, child) => TvRemoteShortcuts(child: child!),
          home: Scaffold(
            body: lazy
                ? ListView.builder(controller: controller, itemCount: 50, itemBuilder: (_, i) => card(i))
                : SingleChildScrollView(
                    controller: controller,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: List.generate(50, card)),
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = FocusManager.instance.primaryFocus;
      await tester.sendEventToBinding(const PointerScrollEvent(position: Offset(200, 250), scrollDelta: Offset(0, 1200)));
      await tester.pumpAndSettle();
      expect(controller.offset, greaterThan(800));
      expect(FocusManager.instance.primaryFocus, same(first));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(opened, 0);
      expect(menus, 0);
      expect(find.text('节目 0').hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(opened, 1);
    });
  }

  testWidgets('mouse drags inside a scrollable search field still select text', (tester) async {
    final controller = TextEditingController(text: 'search for a long programme title in the library');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark().copyWith(platform: TargetPlatform.windows),
        builder: (_, child) => TvRemoteShortcuts(child: child!),
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 240, child: TextField(controller: controller)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    final point = tester.getCenter(field) - const Offset(84, 0);
    await tester.dragFrom(point, const Offset(132, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(controller.selection.isCollapsed, isFalse);
    expect(controller.selection.isValid, isTrue);
  });

  testWidgets('a TV shelf takes the mouse wheel until its edge, then the page scrolls', (tester) async {
    final page = ScrollController();
    final shelf = ScrollController();
    addTearDown(page.dispose);
    addTearDown(shelf.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (_, child) => TvRemoteShortcuts(child: child!),
        home: Scaffold(
          body: ListView(
            controller: page,
            children: [
              SingleChildScrollView(
                controller: shelf,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < 12; i++)
                      SizedBox(
                        width: 150,
                        child: TvFocusable(autofocus: i == 0, onPressed: () => opened++, child: Text('节目 $i')),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final focus = FocusManager.instance.primaryFocus;
    final point = tester.getCenter(find.text('节目 2'));
    Future<void> scroll(Offset delta) async {
      await tester.sendEventToBinding(PointerScrollEvent(position: point, scrollDelta: delta, kind: PointerDeviceKind.mouse));
      await tester.pumpAndSettle();
    }

    await scroll(const Offset(0, 120));
    expect(shelf.offset, 120);
    expect(page.offset, 0);
    await scroll(const Offset(40, 0));
    expect(shelf.offset, 160);
    await tester.dragFrom(point, const Offset(-200, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(shelf.offset, greaterThan(250));
    expect(page.offset, 0);
    await scroll(const Offset(0, 2000));
    expect(shelf.offset, shelf.position.maxScrollExtent);
    expect(page.offset, 0);
    await scroll(const Offset(0, 80));
    expect(page.offset, 80);
    expect(opened, 0);
    expect(FocusManager.instance.primaryFocus, same(focus));
  });

  testWidgets('mouse drag scrolls a TV list without opening a card', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        builder: (_, child) => AppMotionScope(disabled: true, child: TvRemoteShortcuts(child: child!)),
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              SingleChildScrollView(
                child: TvFocusable(onPressed: () => opened++, child: const Text('短列表')),
              ),
              for (var i = 0; i < 40; i++) TvFocusable(onPressed: () => opened++, child: Text('选集 $i')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.text('短列表'), const Offset(0, -100), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(50));
    final before = scroll.offset;
    await tester.drag(find.text('选集 7'), const Offset(0, -180), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(before + 100));
    expect(opened, 0);
    await tester.tap(find.text('选集 7'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(opened, 1);
  });
}
