import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/tv_companion/presentation/companion_connection_notice.dart';

void main() {
  testWidgets('TV connection notice preserves focus, dismisses itself and ignores rapid reconnects', (tester) async {
    final connections = StreamController<String>.broadcast();
    final focus = FocusNode();
    addTearDown(connections.close);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Focus(autofocus: true, focusNode: focus, child: const Text('当前页面')),
            CompanionConnectionNotice(connections: connections.stream),
          ],
        ),
      ),
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    connections.add('phone');
    await tester.pumpAndSettle();
    expect(find.text('手机已连接'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('手机已连接'), findsNothing);
    connections.add('phone');
    await tester.pumpAndSettle();
    expect(find.text('手机已连接'), findsNothing);
  });
}
