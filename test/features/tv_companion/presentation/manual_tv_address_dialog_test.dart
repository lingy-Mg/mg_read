import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/tv_companion/presentation/manual_tv_address_dialog.dart';

void main() {
  testWidgets('manual TV connection advances to the port and keeps validation editable with a keyboard', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 580));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ManualTvAddress? selected;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6), viewInsets: const EdgeInsets.only(bottom: 190)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () async => selected = await showManualTvAddressDialog(context), child: const Text('手动')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('手动'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('companion-manual-address')), '192.168.1.30');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText).last).focusNode.hasFocus, isTrue);
    tester.testTextInput.enterText('70000');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('65535'), findsOneWidget);
    expect(selected, isNull);
    tester.testTextInput.enterText('47233');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(selected, (address: '192.168.1.30', port: 47233));
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid address and port remain editable with inline validation', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => showManualTvAddressDialog(context), child: const Text('连接')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('companion-manual-address')), '8.8.8.8');
    await tester.enterText(find.byKey(const Key('companion-manual-port')), '70000');
    await tester.tap(find.byKey(const Key('companion-manual-connect')));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效的局域网 IPv4 地址'), findsOneWidget);
    expect(find.text('请输入 1–65535 之间的端口'), findsOneWidget);
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps manual input controllers alive through the dialog exit animation', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 520));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ManualTvAddress? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(onPressed: () async => selected = await showManualTvAddressDialog(context), child: const Text('打开手动连接')),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开手动连接'));
    await tester.pumpAndSettle();
    expect(find.text('47232'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('companion-manual-address')), '192.168.50.200:43521');
    await tester.ensureVisible(find.byKey(const Key('companion-manual-connect')));
    await tester.tap(find.byKey(const Key('companion-manual-connect')));

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();

    expect(selected, (address: '192.168.50.200', port: 43521));
    expect(tester.takeException(), isNull);
  });
}
