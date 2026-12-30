import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mg_read/shared/presentation/theme/app_theme.dart';
import 'package:mg_read/core/errors/app_error.dart';
import 'package:mg_read/shared/presentation/widgets/app_operation_error_dialog.dart';

void main() {
  testWidgets('clipboard failure leaves a long original reason selectable and the dialog dismissible', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final reason = '目录解析失败，返回的章节列表为空。' * 20;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAppOperationErrorDialog(
                context,
                operation: '刷新书籍',
                error: AppError.fromCode(AppErrorCode.pluginExecutionFailed, detail: reason),
                copyError: (_) async => throw StateError('clipboard unavailable'),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('app-operation-error-copy')).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('重新复制'), findsOneWidget);
    expect(tester.widget<SelectableText>(find.byKey(const Key('app-operation-error-reason'))).data, reason);
    await tester.tap(find.byKey(const Key('app-operation-error-close')).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('打开').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('copies stable context and the original app error reason', (WidgetTester tester) async {
    String? copiedPayload;
    final details = AppOperationErrorDetails.fromError(
      operation: '刷新书籍',
      error: AppError.fromCode(AppErrorCode.pluginExecutionFailed, detail: 'source returned an invalid catalog response'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: AppOperationErrorDialog(details: details, onCopy: () async => copiedPayload = details.copyPayload),
        ),
      ),
    );

    expect(find.text('刷新书籍失败'), findsOneWidget);
    expect(find.text('source returned an invalid catalog response'), findsOneWidget);

    await tester.tap(find.byKey(const Key('app-operation-error-copy')));
    await tester.pump();

    expect(copiedPayload, '操作：刷新书籍\n错误码：plugin_execution_failed\n错误原因：source returned an invalid catalog response');
  });
}
