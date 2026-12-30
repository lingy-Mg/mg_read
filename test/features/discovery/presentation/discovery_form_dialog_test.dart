import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/presentation/widgets/discovery_form_dialog.dart';

Widget _app(InvokeSourceDialog invoke, VoidCallback onDone, {double scale = 1}) => ProviderScope(
  overrides: [sourceDialogInvokeProvider.overrideWithValue(invoke)],
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: DiscoveryFormDialog(
        pluginId: 'org.example.login',
        onDone: onDone,
        component: PluginDiscoveryFormDialogComponent(
          id: 'login',
          label: '会员登录',
          title: '短信登录',
          description: '测试用例',
          submitLabel: '提交',
          requestLabel: '获取验证码',
          fields: const [
            PluginDialogField(id: 'phone', label: '手机号', kind: PluginDialogFieldKind.phone, maxLength: 16),
            PluginDialogField(id: 'otp', label: '验证码', kind: PluginDialogFieldKind.code, maxLength: 8),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('短信登录的下一项跳过发码按钮，键盘弹起时仍可看到错误和重试入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 570);
    addTearDown(tester.view.reset);
    final submitted = <PluginDialogAction>[];
    await tester.pumpWidget(
      _app(
        (request, _) async {
          submitted.add(request.action);
          return const PluginDialogReply(PluginDialogState.error, '验证码已过期，请重新获取。', 0);
        },
        () => fail('不应刷新'),
        scale: 1.85,
      ),
    );
    await tester.tap(find.text('会员登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();
    expect(find.text('请输入手机号'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('phone')), '123456');
    tester.view.viewInsets = const FakeViewPadding(bottom: 244);
    await tester.pumpAndSettle();
    expect(find.text('请输入手机号'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    final otp = find.byKey(const ValueKey('otp'));
    expect(tester.widget<TextField>(otp).focusNode!.hasFocus, isTrue);
    expect(submitted, isEmpty);
    await tester.enterText(otp, '1234');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(submitted, [PluginDialogAction.submit]);
    expect(find.textContaining('验证码已过期').hitTestable(), findsOneWidget);
    expect(find.text('提交').hitTestable(), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('只发送首字段，倒计时保留输入，错误后重试成功刷新一次', (tester) async {
    final sent = <SourceDialogInvocation>[];
    var refreshed = 0;
    await tester.pumpWidget(
      _app((request, _) async {
        sent.add(request);
        return switch (sent.length) {
          1 => const PluginDialogReply(PluginDialogState.stay, '请查收', 3),
          2 => const PluginDialogReply(PluginDialogState.error, '验证码错误', 0),
          _ => const PluginDialogReply(PluginDialogState.done, '登录完成', 0),
        };
      }, () => refreshed++),
    );
    await tester.tap(find.text('会员登录'));
    await tester.pumpAndSettle();
    expect(find.textContaining('org.example.login'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('phone')), '123456');
    await tester.enterText(find.byKey(const ValueKey('otp')), '9999');
    await tester.tap(find.text('获取验证码'));
    await tester.pumpAndSettle();
    expect(sent.single.values, {'phone': '123456'});
    expect(sent.single.action, PluginDialogAction.request);
    expect(find.text('9999'), findsNothing);
    expect(find.textContaining('秒后重试'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('otp')), '0123');
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();
    expect(find.text('验证码错误'), findsOneWidget);
    expect(sent.last.values, {'phone': '123456', 'otp': '0123'});
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('获取验证码'), findsOneWidget);
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    expect(find.byType(TextField), findsNothing);
    expect(sent.length, 3);
  });
  testWidgets('验证期间取消撤销请求，关闭后迟到的响应不会提交或刷新', (tester) async {
    final pending = Completer<PluginDialogReply>();
    final calls = <SourceDialogInvocation>[];
    PluginInvocationCancellation? live;
    await tester.pumpWidget(
      _app((request, token) async {
        calls.add(request);
        if (request.action == PluginDialogAction.cancel) return const PluginDialogReply(PluginDialogState.done, '已取消', 0);
        live = token;
        return pending.future;
      }, () => fail('不应刷新')),
    );
    await tester.tap(find.text('会员登录'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('phone')), '123456');
    await tester.tap(find.text('获取验证码'));
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(live!.isCancelled, isTrue);
    expect(calls.last.action, PluginDialogAction.cancel);
    expect(calls.last.values, isEmpty);
    pending.complete(const PluginDialogReply(PluginDialogState.done, '登录完成', 0));
    await tester.pumpAndSettle();
    expect(find.text('登录完成'), findsNothing);
  });
}
