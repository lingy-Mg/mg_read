/// Pointer feedback, menu actions and remote hold cancellation.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/shared/presentation/tv_mode_scope.dart';
import 'package:mg_read/shared/presentation/widgets/tv_focusable.dart';

void main() {
  testWidgets('short labels stay vertically centered at rest, on focus, hover and press', (tester) async {
    await _mount(tester, onPressed: () {}, onMore: null);
    void check(String label) {
      final text = find.text(label);
      final control = find.ancestor(of: text, matching: find.byType(TvFocusable));
      final paragraph = tester.renderObject<RenderParagraph>(text);
      // A paragraph constrained to the button height can report the correct
      // box centre even when the line itself is painted against its top.
      final center = paragraph.localToGlobal(Offset(0, paragraph.getMaxIntrinsicHeight(paragraph.size.width) / 2));
      expect(center.dy, closeTo(tester.getCenter(control).dy, .5), reason: label);
    }

    check('影片');
    check('下一项');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 400));
    final point = tester.getCenter(find.text('下一项'));
    await mouse.moveTo(point);
    await tester.pumpAndSettle();
    check('下一项');
    await mouse.down(point);
    await tester.pumpAndSettle();
    check('下一项');
    await mouse.up();
    await tester.pumpAndSettle();
    check('下一项');
    await mouse.removePointer();
  });

  testWidgets('hover highlights the target without moving focus, and a cancelled press resets', (tester) async {
    var opened = 0;
    await _mount(tester, onPressed: () => opened++, onMore: null);
    final focus = FocusManager.instance.primaryFocus;
    final next = find.text('下一项');
    final rest = tester.getTopLeft(next);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(500, 400));
    await mouse.moveTo(tester.getCenter(next));
    await tester.pumpAndSettle();
    expect(tester.binding.mouseTracker.debugDeviceActiveCursor(1), SystemMouseCursors.click);
    expect(tester.getTopLeft(next).dx, lessThan(rest.dx));
    expect(FocusManager.instance.primaryFocus, same(focus));
    await mouse.down(tester.getCenter(next));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(next).dx, greaterThan(rest.dx));
    await mouse.cancel();
    await mouse.moveTo(const Offset(500, 400));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(next), rest);
    expect(opened, 0);
    expect(FocusManager.instance.primaryFocus, same(focus));
    await mouse.removePointer();
  });

  testWidgets('right click opens only the menu and disabled actions ignore both buttons', (tester) async {
    var opened = 0;
    var menus = 0;
    await _mount(tester, onPressed: () => opened++, onMore: () => menus++);
    final card = find.text('影片');
    await tester.tap(card, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(menus, 1);
    expect(opened, 0);
    await tester.tap(card, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(opened, 1);
    await _mount(tester, onPressed: null, onMore: () => menus++);
    await tester.tap(card, kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await tester.tap(card, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(tester.binding.mouseTracker.debugDeviceActiveCursor(1), isNot(SystemMouseCursors.click));
    expect(menus, 1);
    expect(opened, 1);
  });

  testWidgets('ActivateIntent Actions invokes the focused control callback', (tester) async {
    var activated = 0;
    await _mount(tester, onPressed: () => activated++, onMore: null);

    Actions.invoke(tester.element(find.text('影片')), const ActivateIntent());

    expect(activated, 1);
  });

  for (final key in [
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.gameButtonA,
  ]) {
    testWidgets('${key.debugName} short press opens content once on release', (tester) async {
      var opened = 0;
      var menus = 0;
      await _mount(tester, onPressed: () => opened++, onMore: () => menus++);
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendKeyRepeatEvent(key);
      expect(opened, 0);
      await tester.sendKeyUpEvent(key);
      await tester.pump(const Duration(seconds: 1));
      expect(opened, 1);
      expect(menus, 0);
    });

    testWidgets('${key.debugName} hold opens only the menu despite repeats', (tester) async {
      var opened = 0;
      var menus = 0;
      await _mount(tester, onPressed: () => opened++, onMore: () => menus++);
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 650));
      expect(menus, 1);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(key);
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(opened, 0);
      expect(menus, 1);
      await tester.sendKeyEvent(key);
      expect(opened, 1);
    });
  }

  testWidgets('moving focus cancels a pending menu and release does not activate the next control', (tester) async {
    var actions = 0;
    await _mount(tester, onPressed: () => actions++, onMore: () => actions++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(actions, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(actions, 1);
  });

  for (final change in ['disable', 'remove menu', 'dispose']) {
    testWidgets('$change cancels an outstanding hold', (tester) async {
      var actions = 0;
      await _mount(tester, onPressed: () => actions++, onMore: () => actions++);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 200));
      if (change == 'dispose') {
        await tester.pumpWidget(const SizedBox());
      } else {
        await _mount(
          tester,
          onPressed: change == 'disable' ? null : () => actions++,
          onMore: change == 'remove menu' ? null : () => actions++,
        );
      }
      await tester.pump(const Duration(seconds: 1));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      expect(actions, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Shift+F10 opens one menu and modified confirmation keys leave the control alone', (tester) async {
    var opened = 0;
    var menus = 0;
    await _mount(tester, onPressed: () => opened++, onMore: () => menus++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(seconds: 1));
    expect(menus, 1);
    expect(opened, 0);
  });

  testWidgets('menu key cancels the hold and opens the menu immediately', (tester) async {
    var opened = 0;
    var menus = 0;
    await _mount(tester, onPressed: () => opened++, onMore: () => menus++);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    expect(menus, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(menus, 1);
    expect(opened, 0);
  });
}

Future<void> _mount(WidgetTester tester, {required VoidCallback? onPressed, required VoidCallback? onMore}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: TvRemoteShortcuts(
        child: Scaffold(
          body: Column(
            children: [
              TvFocusable(autofocus: true, onPressed: onPressed, onMore: onMore, child: const Text('影片')),
              TvFocusable(onPressed: onPressed, child: const Text('下一项')),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
